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
    static func parse(_ transcript: String, knownExercises: [String]) -> [VoiceWorkoutSet] {
        let expression = try! NSRegularExpression(
            pattern: #"(\d+(?:\.\d+)?)\s*(?:lb|lbs|pounds?)?\s*(?:for|x|by)\s*(\d+)\s*(?:reps?)?"#,
            options: [.caseInsensitive]
        )
        let source = transcript as NSString
        let matches = expression.matches(in: transcript, range: NSRange(location: 0, length: source.length))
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

    private let engine = AVAudioEngine()
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en_US"))
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var tapInstalled = false

    func toggle() {
        if isRecording { stop(); return }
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
                        self.start()
                        #endif
                    }
                }
            }
        }
    }

    private func start() {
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
            self.request = request
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
                request.append(buffer)
            }
            tapInstalled = true
            engine.prepare()
            try engine.start()
            task = recognizer.recognitionTask(with: request) { [weak self] result, error in
                DispatchQueue.main.async {
                    if let result {
                        self?.transcript = result.bestTranscription.formattedString
                        if result.isFinal {
                            self?.task = nil
                            if self?.isRecording == false { self?.status = "Transcript ready. Review your sets." }
                        }
                    }
                    if let error {
                        self?.status = error.localizedDescription
                        self?.stop()
                        self?.task = nil
                    }
                }
            }
            isRecording = true
            status = "Listening…"
        } catch {
            stop()
            status = "Microphone could not start: \(error.localizedDescription)"
        }
    }

    func stop() {
        let wasRecording = isRecording
        if engine.isRunning { engine.stop() }
        if tapInstalled {
            engine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        request?.endAudio()
        request = nil
        if wasRecording {
            task?.finish()
            status = "Recording stopped. Check the transcript, then review your sets."
        }
        isRecording = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    func cancel() {
        stop()
        task?.cancel()
        task = nil
    }
}

struct VoiceWorkoutLoggingSheet: View {
    let knownExercises: [String]
    let onApply: ([VoiceWorkoutSet]) -> String?
    @Environment(\.dismiss) private var dismiss
    @StateObject private var recorder = VoiceWorkoutRecorder()
    @State private var entries: [VoiceWorkoutSet] = []
    @State private var message = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Say the exercise and several sets in one recording. Review everything before adding it.")
                        .font(.subheadline)
                    Text("Example: Bench press, 135 for 10, 145 for 8. Shoulder press, 50 for 10.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button {
                        recorder.toggle()
                    } label: {
                        Label(recorder.isRecording ? "Stop recording" : "Start recording", systemImage: recorder.isRecording ? "stop.circle.fill" : "mic.fill")
                            .frame(maxWidth: .infinity).padding(12)
                    }
                    .buttonStyle(.borderedProminent)
                    TextField("Transcript", text: $recorder.transcript, axis: .vertical)
                        .lineLimit(3...6).textFieldStyle(.roundedBorder)
                    if !recorder.status.isEmpty { Text(recorder.status).font(.footnote).foregroundStyle(.secondary) }
                    Button("Review sets") {
                        recorder.stop()
                        entries = VoiceWorkoutParser.parse(recorder.transcript, knownExercises: knownExercises)
                        message = entries.isEmpty ? "No sets found. Try the example format above." : "Check each exercise, weight, and rep count."
                    }
                    .buttonStyle(.bordered)
                    if !message.isEmpty { Text(message).font(.footnote) }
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
                    if !entries.isEmpty {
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
        .onDisappear { recorder.cancel() }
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
