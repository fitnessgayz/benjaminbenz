import AVFoundation
import Speech
import SwiftUI

struct VoiceWorkoutSet: Identifiable {
    let id = UUID()
    var exerciseName: String
    var weight: String
    var reps: String

    var isValid: Bool {
        !exerciseName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !weight.isEmpty && (Double(weight) ?? -1) >= 0 &&
        (Int(reps) ?? 0) > 0
    }
}

enum VoiceWorkoutParser {
    private static let setExpression = try! NSRegularExpression(
        pattern: #"(\d+(?:\.\d+)?)\s*(?:lb|lbs|pounds?)?\s*(?:for|x|by)\s*(\d+)\s*(?:reps?)?"#,
        options: [.caseInsensitive]
    )

    static func parse(_ transcript: String, knownExercises: [String]) -> [VoiceWorkoutSet] {
        let source = transcript as NSString
        let matches = setExpression.matches(in: transcript, range: NSRange(location: 0, length: source.length))
        var previousEnd = 0
        var currentExercise = ""
        var entries: [VoiceWorkoutSet] = []
        for match in matches {
            let prefix = source.substring(with: NSRange(location: previousEnd, length: match.range.location - previousEnd))
            let cleaned = cleanName(prefix)
            if !cleaned.isEmpty {
                currentExercise = knownExercises.first { key($0) == key(cleaned) } ?? cleaned
            }
            if !currentExercise.isEmpty {
                entries.append(VoiceWorkoutSet(
                    exerciseName: currentExercise,
                    weight: source.substring(with: match.range(at: 1)),
                    reps: source.substring(with: match.range(at: 2))
                ))
            }
            previousEnd = NSMaxRange(match.range)
        }
        return entries
    }

    static func hasUnparsedNumbers(_ transcript: String) -> Bool {
        let range = NSRange(transcript.startIndex..<transcript.endIndex, in: transcript)
        let remainder = setExpression.stringByReplacingMatches(in: transcript, range: range, withTemplate: " ")
        return remainder.rangeOfCharacter(from: .decimalDigits) != nil
    }

    static func key(_ value: String) -> String {
        value.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .lowercased().filter { $0.isLetter || $0.isNumber || $0.isWhitespace }
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func cleanName(_ value: String) -> String {
        var result = value.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        for pattern in [
            #"^(?:(?:and|then|next|after that|followed by)(?:\s+|$))+"#,
            #"^(?:i did|i logged|log|record)\s+"#,
            #"\b(?:set|sets)\s*(?:number\s*)?\d+\b"#,
            #"\b\d+\s+sets?\s+(?:of\s+)?"#
        ] {
            result = result.replacingOccurrences(of: pattern, with: "", options: [.regularExpression, .caseInsensitive])
            result = result.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        }
        return result
    }
}

@MainActor
final class VoiceWorkoutRecorder: ObservableObject {
    @Published var transcript = ""
    @Published var status = ""
    @Published var isRecording = false
    @Published var isFinalizing = false

    private let engine = AVAudioEngine()
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en_US"))
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var tapInstalled = false
    private var recognitionID = UUID()

    func toggle(knownExercises: [String]) {
        if isRecording { stop(); return }
        guard !isFinalizing else { return }
        SFSpeechRecognizer.requestAuthorization { [weak self] authorization in
            DispatchQueue.main.async {
                guard let self else { return }
                guard authorization == .authorized else {
                    self.status = "Speech recognition permission is needed. You can type a transcript instead."
                    return
                }
                AVAudioApplication.requestRecordPermission { allowed in
                    DispatchQueue.main.async {
                        guard allowed else {
                            self.status = "Microphone permission is needed. You can type a transcript instead."
                            return
                        }
                        #if targetEnvironment(simulator)
                        self.status = "Live recording needs a physical iPhone. You can type a transcript in Simulator."
                        #else
                        self.start(knownExercises: knownExercises)
                        #endif
                    }
                }
            }
        }
    }

    private func start(knownExercises: [String]) {
        task?.cancel()
        task = nil
        guard let recognizer, recognizer.isAvailable else {
            status = "Speech recognition is unavailable. You can type a transcript instead."
            return
        }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement, options: .duckOthers)
            try session.setActive(true, options: .notifyOthersOnDeactivation)
            let request = SFSpeechAudioBufferRecognitionRequest()
            request.shouldReportPartialResults = true
            request.taskHint = .dictation
            request.addsPunctuation = true
            var seenPhrases = Set<String>()
            request.contextualStrings = (knownExercises + ["bench press", "shoulder press", "squat", "deadlift", "reps", "pounds"])
                .filter { seenPhrases.insert($0.lowercased()).inserted }
                .prefix(100)
                .map { $0 }
            self.request = request
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
                request.append(buffer)
            }
            tapInstalled = true
            engine.prepare()
            try engine.start()
            let currentID = UUID()
            recognitionID = currentID
            transcript = ""
            task = recognizer.recognitionTask(with: request) { [weak self] result, error in
                DispatchQueue.main.async {
                    guard let self, self.recognitionID == currentID else { return }
                    if let result {
                        self.transcript = result.bestTranscription.formattedString
                        if result.isFinal {
                            self.completeRecognition(status: self.transcript.isEmpty ? "No speech was detected. You can type a transcript instead." : "Transcript ready. Review your sets.")
                            return
                        }
                    }
                    if let error {
                        self.completeRecognition(status: "Speech recognition stopped: \(error.localizedDescription). Check or edit the transcript.")
                    }
                }
            }
            isRecording = true
            status = "Listening…"
        } catch {
            cancel()
            status = "Microphone could not start: \(error.localizedDescription)"
        }
    }

    func stop() {
        guard isRecording else { return }
        stopAudioCapture()
        request?.endAudio()
        task?.finish()
        isRecording = false
        isFinalizing = true
        status = "Finishing transcription…"
        let currentID = recognitionID
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in
            guard let self, self.recognitionID == currentID, self.isFinalizing else { return }
            self.task?.cancel()
            self.completeRecognition(status: "Final transcription timed out. Check or edit the text before reviewing sets.")
        }
    }

    func cancel() {
        recognitionID = UUID()
        stopAudioCapture()
        request?.endAudio()
        task?.cancel()
        task = nil
        request = nil
        isRecording = false
        isFinalizing = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func stopAudioCapture() {
        if engine.isRunning { engine.stop() }
        if tapInstalled {
            engine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
    }

    private func completeRecognition(status message: String) {
        stopAudioCapture()
        request?.endAudio()
        request = nil
        task = nil
        isRecording = false
        isFinalizing = false
        status = message
        recognitionID = UUID()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

struct VoiceWorkoutLoggingSheet: View {
    let knownExercises: [String]
    let onApply: ([VoiceWorkoutSet]) -> String?
    @Environment(\.dismiss) private var dismiss
    @StateObject private var recorder = VoiceWorkoutRecorder()
    @State private var entries: [VoiceWorkoutSet] = []
    @State private var message = ""
    @State private var reviewRequested = false
    @State private var hasUnparsedNumbers = false
    @State private var reviewedTranscript = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Say the exercise and several sets in one recording. Review everything before adding it.")
                        .font(.subheadline)
                    Text("Example: Bench press, 135 for 10, 145 for 8. Shoulder press, 50 for 10.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button {
                        if !recorder.isRecording {
                            entries = []
                            reviewedTranscript = ""
                        }
                        recorder.toggle(knownExercises: knownExercises)
                    } label: {
                        Label(recorder.isFinalizing ? "Finishing transcription…" : recorder.isRecording ? "Stop recording" : "Start recording", systemImage: recorder.isRecording ? "stop.circle.fill" : "mic.fill")
                            .frame(maxWidth: .infinity).padding(12)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(recorder.isFinalizing)
                    TextField("Transcript", text: $recorder.transcript, axis: .vertical)
                        .lineLimit(3...6).textFieldStyle(.roundedBorder)
                        .disabled(recorder.isRecording || recorder.isFinalizing)
                    if !recorder.status.isEmpty { Text(recorder.status).font(.footnote).foregroundStyle(.secondary) }
                    Button("Review sets") {
                        if recorder.isRecording {
                            reviewRequested = true
                            recorder.stop()
                        } else {
                            reviewSets()
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(recorder.isFinalizing)
                    if !entries.isEmpty && reviewedTranscript != recorder.transcript {
                        Text("Transcript changed. Tap Review sets again before adding anything.").font(.footnote)
                    } else if !message.isEmpty {
                        Text(message).font(.footnote)
                    }
                    ForEach($entries) { $entry in
                        VStack(alignment: .leading, spacing: 8) {
                            TextField("Exercise", text: $entry.exerciseName).textFieldStyle(.roundedBorder)
                            HStack {
                                TextField("Weight (lb)", text: $entry.weight)
                                    .keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                                TextField("Reps", text: $entry.reps)
                                    .keyboardType(.numberPad).textFieldStyle(.roundedBorder)
                            }
                        }
                        .padding().background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
                    }
                    if !entries.isEmpty && !hasUnparsedNumbers && reviewedTranscript == recorder.transcript && !recorder.isRecording && !recorder.isFinalizing {
                        Button("Add \(entries.count) sets to workout") {
                            guard entries.allSatisfy(\.isValid) else {
                                message = "Enter an exercise, weight, and rep count for every set."
                                return
                            }
                            if let error = onApply(entries) { message = error }
                            else { dismiss() }
                        }
                        .buttonStyle(.borderedProminent).frame(maxWidth: .infinity)
                    }
                }.padding()
            }
            .navigationTitle("Voice log")
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
        }
        .onChange(of: recorder.isFinalizing) { _, finalizing in
            guard !finalizing, reviewRequested else { return }
            reviewRequested = false
            reviewSets()
        }
        .onDisappear { recorder.cancel() }
    }

    private func reviewSets() {
        entries = VoiceWorkoutParser.parse(recorder.transcript, knownExercises: knownExercises)
        reviewedTranscript = recorder.transcript
        hasUnparsedNumbers = VoiceWorkoutParser.hasUnparsedNumbers(recorder.transcript)
        if hasUnparsedNumbers {
            message = "Some numbers could not be read as sets. Correct the transcript (for example, change ‘5410’ to ‘50 for 10’), then tap Review sets again."
        } else {
            message = entries.isEmpty ? "No sets found. Check the transcript or try the example format above." : "Check each exercise, weight, and rep count."
        }
    }
}

struct VoiceWorkoutTipSheet: View {
    let onDismiss: (Bool, Bool) -> Void
    @State private var neverShowAgain = false

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Image(systemName: "mic.fill").font(.largeTitle)
            Text("Log workouts by voice").font(.title2.bold())
            Text("Speak several sets in one recording, then review the weights and reps before they’re added.")
            Toggle("Don’t show this again", isOn: $neverShowAgain)
            HStack {
                Button("Maybe later") { onDismiss(neverShowAgain, false) }
                Spacer()
                Button("Try voice log") { onDismiss(neverShowAgain, true) }
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(24)
        .presentationDetents([.medium])
    }
}
