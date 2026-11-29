import Supabase
import SwiftUI
import UniformTypeIdentifiers

enum CSVWeightUnit: String, CaseIterable, Identifiable, Sendable {
    case kilograms = "Kilograms (kg)"
    case pounds = "Pounds (lb)"

    var id: String { rawValue }
}

struct ImportedWorkoutSet: Encodable, Sendable {
    let client_email: String
    let entry_date: String
    let workout_title: String
    let exercise_code: String
    let exercise_name: String
    let exercise_order: Int
    let set_number: Int
    let weight_used: Double
    let reps: Double?
    let notes: String?
    let source: String
    let set_type: String
    let duration_seconds: Double?
    let effort_scale: String?
    let effort_value: Double?
    let gym_name: String?
    let session_id: UUID
    let set_id: UUID
}

struct CSVWorkoutSet: Sendable {
    let source: String
    let date: String
    let title: String
    let exerciseCode: String
    let exerciseName: String
    let exerciseOrder: Int
    let setNumber: Int
    let weight: Double
    let reps: Double?
    let notes: String?
    let setType: String
    let duration: Double?
    let rpe: Double?

    var identity: String { [date, title, exerciseCode, String(setNumber)].joined(separator: "|") }
    var sessionIdentity: String { [date, title].joined(separator: "|") }

    func payload(email: String, gym: String?, session: UUID) -> ImportedWorkoutSet {
        ImportedWorkoutSet(client_email: email, entry_date: date, workout_title: title,
            exercise_code: exerciseCode, exercise_name: exerciseName, exercise_order: exerciseOrder,
            set_number: setNumber, weight_used: weight, reps: reps, notes: notes,
            source: source, set_type: setType,
            duration_seconds: duration, effort_scale: rpe == nil ? nil : "rpe", effort_value: rpe,
            gym_name: gym, session_id: session, set_id: UUID())
    }
}

struct WorkoutCSVPreview: Sendable {
    let source: String
    let sets: [CSVWorkoutSet]
    let skipped: Int
    let workoutCount: Int
    let usesSelectedWeightUnit: Bool
}

private enum WorkoutCSVImportError: LocalizedError {
    case invalidFile, tooLarge, empty, unsupported, noSets

    var errorDescription: String? {
        switch self {
        case .invalidFile: "The CSV file could not be read."
        case .tooLarge: "Choose a CSV smaller than 5 MB."
        case .empty: "The CSV file is empty."
        case .unsupported: "Choose a workout CSV with date, exercise, and set results columns."
        case .noSets: "No supported workout sets were found."
        }
    }
}

enum WorkoutCSVParser {
    static func readText(_ url: URL) throws -> String {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard data.count <= 5 * 1024 * 1024 else { throw WorkoutCSVImportError.tooLarge }
        guard let text = String(data: data, encoding: .utf8) else { throw WorkoutCSVImportError.invalidFile }
        return text
    }

    static func read(_ url: URL, weightUnit: CSVWeightUnit = .kilograms) throws -> WorkoutCSVPreview {
        try parse(readText(url), weightUnit: weightUnit)
    }

    static func parse(_ text: String, weightUnit: CSVWeightUnit = .kilograms) throws -> WorkoutCSVPreview {
        var rows = try csvRows(text)
        guard !rows.isEmpty else { throw WorkoutCSVImportError.empty }
        let header = rows.removeFirst().map(canonicalHeader)
        let columns = Set(header)
        let hevy = columns.isSuperset(of: ["starttime", "exercisetitle", "setindex"])
        let fitbod = columns.isSuperset(of: ["date", "exercise", "iswarmup"])
        let generic = !hevy && !fitbod
            && !columns.isDisjoint(with: ["date", "workoutdate", "startdate", "starttime"])
            && !columns.isDisjoint(with: ["exercise", "exercisename", "exercisetitle"])
            && !columns.isDisjoint(with: ["reps", "repetitions", "weight", "weightkg", "weightlbs", "weightlb", "seconds", "durationseconds"])
        guard hevy || fitbod || generic else { throw WorkoutCSVImportError.unsupported }
        guard rows.count <= 20_000 else { throw WorkoutCSVImportError.tooLarge }
        let source = hevy ? "Hevy" : fitbod ? "Fitbod" : "CSV"
        let usesSelectedWeightUnit = generic && columns.contains("weight")
        var groups: [String: [String: Int]] = [:]
        var usedNumbers: [String: Set<Int>] = [:]
        var sets: [CSVWorkoutSet] = []
        var skipped = 0

        for values in rows {
            var row: [String: String] = [:]
            for (index, name) in header.enumerated() where !name.isEmpty {
                if row[name] == nil {
                    row[name] = index < values.count ? values[index].trimmingCharacters(in: .whitespacesAndNewlines) : ""
                }
            }
            let rawDate = firstValue(row, hevy ? ["starttime"] : fitbod ? ["date"] : ["date", "workoutdate", "startdate", "starttime"]) ?? ""
            guard let date = workoutDate(rawDate) else { skipped += 1; continue }
            let name = String((firstValue(row, hevy ? ["exercisetitle"] : fitbod ? ["exercise"] : ["exercisename", "exercise", "exercisetitle"]) ?? "").prefix(180))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { skipped += 1; continue }
            let sessionName = hevy ? String((row["title"] ?? "Workout").prefix(100))
                : fitbod ? "Workout" : String((firstValue(row, ["workoutname", "workouttitle", "title"]) ?? "Workout").prefix(100))
            let title = String("\(source) import · \(sessionName) · \(rawDate)".prefix(240))
            let sessionKey = "\(date)|\(title)"
            var exercises = groups[sessionKey] ?? [:]
            if exercises[name] == nil { exercises[name] = exercises.count + 1 }
            groups[sessionKey] = exercises
            let order = exercises[name]!
            let code = String(order)
            let exerciseKey = "\(sessionKey)|\(code)"
            var used = usedNumbers[exerciseKey] ?? []
            var setNumber = hevy ? (Int(row["setindex"] ?? "") ?? -1) + 1
                : generic ? (Int(firstValue(row, ["setorder", "setnumber", "set"]) ?? "") ?? used.count + 1)
                : used.count + 1
            if setNumber < 1 || used.contains(setNumber) { setNumber = (used.max() ?? 0) + 1 }
            guard setNumber <= 200 else { skipped += 1; continue }
            let reps = positiveNumber(firstValue(row, ["reps", "repetitions"]))
            let duration = positiveNumber(firstValue(row, hevy ? ["durationseconds"] : fitbod ? ["durations"] : ["durationseconds", "seconds", "durations"]))
                .flatMap { $0 > 0 ? $0 : nil }
            let poundsValue = positiveNumber(firstValue(row, ["weightlbs", "weightlb"]))
            let kilogramsValue = positiveNumber(row["weightkg"])
            let weightValue = fitbod ? kilogramsValue : poundsValue ?? kilogramsValue ?? positiveNumber(row["weight"])
            guard (reps ?? 0) > 0 || duration != nil || (weightValue ?? 0) > 0 else { skipped += 1; continue }
            let isPounds = (hevy || generic) && poundsValue != nil
                || (poundsValue == nil && kilogramsValue == nil && usesSelectedWeightUnit && weightUnit == .pounds)
            let weight = ((weightValue ?? 0) * (isPounds ? 1 : 2.2046226218) * 100).rounded() / 100
            let rawType = row["settype"]?.lowercased() ?? ""
            let isWarmup = rawType == "warmup" || (row["iswarmup"] ?? "").lowercased() == "true"
            let setType = duration != nil && (reps ?? 0) == 0 && (weightValue ?? 0) == 0 ? "timed"
                : isWarmup ? "warm_up" : rawType == "dropset" ? "drop"
                : rawType == "failure" ? "failure" : "working"
            let detailNotes = hevy
                ? [row["distancekm"].flatMap { $0.isEmpty ? nil : "Distance: \($0) km" },
                   row["distancemiles"].flatMap { $0.isEmpty ? nil : "Distance: \($0) miles" }]
                : [row["distancem"].flatMap { $0.isEmpty ? nil : "Distance: \($0) m" },
                   row["incline"].flatMap { $0.isEmpty ? nil : "Incline: \($0)" },
                   row["resistance"].flatMap { $0.isEmpty ? nil : "Resistance: \($0)" }]
            let notes = ([firstValue(row, hevy ? ["exercisenotes"] : ["note", "notes", "exercisenotes"]), hevy ? row["description"] : nil] + detailNotes)
                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
            let rpe = positiveNumber(row["rpe"])
            sets.append(CSVWorkoutSet(source: source.lowercased() == "csv" ? "csv_import" : source.lowercased(),
                date: date, title: title, exerciseCode: code, exerciseName: name,
                exerciseOrder: order - 1, setNumber: setNumber, weight: weight, reps: reps,
                notes: notes.isEmpty ? nil : String(notes.prefix(1000)), setType: setType,
                duration: duration, rpe: rpe.map { (1...10).contains($0) ? $0 : nil } ?? nil))
            used.insert(setNumber)
            usedNumbers[exerciseKey] = used
        }
        guard !sets.isEmpty else { throw WorkoutCSVImportError.noSets }
        return WorkoutCSVPreview(source: source, sets: sets, skipped: skipped,
            workoutCount: Set(sets.map(\.sessionIdentity)).count,
            usesSelectedWeightUnit: usesSelectedWeightUnit)
    }

    private static func canonicalHeader(_ value: String) -> String {
        value.lowercased().unicodeScalars.filter(CharacterSet.alphanumerics.contains).map(String.init).joined()
    }

    private static func firstValue(_ row: [String: String], _ names: [String]) -> String? {
        names.compactMap { row[$0] }.first(where: { !$0.isEmpty })
    }

    private static func positiveNumber(_ value: String?) -> Double? {
        guard let value, !value.isEmpty, let result = Double(value), result.isFinite, result >= 0 else { return nil }
        return result
    }

    private static func workoutDate(_ text: String) -> String? {
        let raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let pieces: [String]
        if raw.count >= 10, raw.dropFirst(4).first == "-" {
            pieces = String(raw.prefix(10)).split(separator: "-").map(String.init)
            if pieces.count == 3, let y = Int(pieces[0]), let m = Int(pieces[1]), let d = Int(pieces[2]), valid(y, m, d) {
                return String(format: "%04d-%02d-%02d", y, m, d)
            }
        }
        let words = raw.replacingOccurrences(of: ",", with: "").split(separator: " ").map(String.init)
        if words.count >= 3, let d = Int(words[0]), let y = Int(words[2]) {
            let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
            if let m = months.firstIndex(of: String(words[1].lowercased().prefix(3))).map({ $0 + 1 }), valid(y, m, d) {
                return String(format: "%04d-%02d-%02d", y, m, d)
            }
        }
        let slash = raw.split(separator: "/")
        if slash.count >= 3, let m = Int(slash[0]), let d = Int(slash[1]), let y = Int(slash[2].prefix(4)), valid(y, m, d) {
            return String(format: "%04d-%02d-%02d", y, m, d)
        }
        return nil
    }

    private static func valid(_ year: Int, _ month: Int, _ day: Int) -> Bool {
        var parts = DateComponents(); parts.year = year; parts.month = month; parts.day = day
        guard let date = Calendar(identifier: .gregorian).date(from: parts) else { return false }
        let decoded = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        return decoded.year == year && decoded.month == month && decoded.day == day
    }

    private static func csvRows(_ text: String) throws -> [[String]] {
        var rows: [[String]] = [], row: [String] = [], field = "", quoted = false
        let characters = Array(text.replacingOccurrences(of: "\u{feff}", with: ""))
        var index = 0
        while index < characters.count {
            let character = characters[index]
            if quoted {
                if character == "\"", index + 1 < characters.count, characters[index + 1] == "\"" {
                    field.append("\""); index += 1
                } else if character == "\"" { quoted = false }
                else { field.append(character) }
            } else if character == "\"" { quoted = true }
            else if character == "," { row.append(field); field = "" }
            else if character == "\n" || character == "\r" {
                if character == "\r", index + 1 < characters.count, characters[index + 1] == "\n" { index += 1 }
                row.append(field); field = ""
                if row.contains(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) { rows.append(row) }
                row = []
            } else { field.append(character) }
            index += 1
        }
        guard !quoted else { throw WorkoutCSVImportError.invalidFile }
        row.append(field)
        if row.contains(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) { rows.append(row) }
        return rows
    }
}

private struct ExistingWorkoutSet: Decodable {
    let entry_date: String
    let workout_title: String
    let exercise_code: String
    let set_number: Int
    let session_id: UUID?

    var identity: String { [entry_date, workout_title, exercise_code, String(set_number)].joined(separator: "|") }
    var sessionIdentity: String { [entry_date, workout_title].joined(separator: "|") }
}

private enum WorkoutCSVUploader {
    @MainActor static func save(_ preview: WorkoutCSVPreview, email: String, gym: String?) async throws -> Int {
        let client = AppConfiguration.supabase
        let account = try await client.auth.user()
        guard account.email?.lowercased() == email.lowercased() else { throw WorkoutCSVImportError.invalidFile }
        var existing: [ExistingWorkoutSet] = []
        var offset = 0
        while true {
            let page: [ExistingWorkoutSet] = try await client.from("client_workout_logs")
                .select("entry_date,workout_title,exercise_code,set_number,session_id")
                .eq("client_email", value: email.lowercased()).order("entry_date", ascending: true)
                .range(from: offset, to: offset + 499).execute().value
            existing.append(contentsOf: page)
            if page.count < 500 { break }
            offset += 500
        }
        let saved = Set(existing.map(\.identity))
        var sessions = Dictionary(existing.compactMap { row in row.session_id.map { (row.sessionIdentity, $0) } }, uniquingKeysWith: { first, _ in first })
        var seen = Set<String>()
        let sets = preview.sets.filter { !saved.contains($0.identity) && seen.insert($0.identity).inserted }
        let payloads = sets.map { set -> ImportedWorkoutSet in
            if sessions[set.sessionIdentity] == nil { sessions[set.sessionIdentity] = UUID() }
            return set.payload(email: email.lowercased(), gym: WorkoutGym.cleaned(gym), session: sessions[set.sessionIdentity]!)
        }
        for start in stride(from: 0, to: payloads.count, by: 100) {
            let batch = Array(payloads[start..<min(start + 100, payloads.count)])
            try await client.from("client_workout_logs").upsert(batch,
                onConflict: "client_email,entry_date,workout_title,exercise_code,set_number",
                returning: .minimal, ignoreDuplicates: true).execute()
        }
        return payloads.count
    }
}

struct WorkoutCSVImportView: View {
    let clientEmail: String

    @Environment(\.dismiss) private var dismiss
    @State private var choosingFile = false
    @State private var preview: WorkoutCSVPreview?
    @State private var csvText: String?
    @State private var weightUnit: CSVWeightUnit = .kilograms
    @State private var weightUnitConfirmed = false
    @State private var status = "Choose a workout-history CSV from Hevy, Fitbod, or another app with date and exercise columns."
    @State private var gymName = ""
    @State private var importing = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Import workout history") {
                    Text("Import completed exercises, sets, reps, and weights. Weights are stored in pounds, with kilogram values converted. Existing sets are preserved.")
                    Button("Choose workout CSV file") { choosingFile = true }
                        .accessibilityIdentifier("workoutCSV.chooseFile")
                    Text(status).font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)
                }
                if let preview {
                    Section("Preview") {
                        Text("\(preview.source) · \(preview.workoutCount) workouts · \(preview.sets.count) sets · \(preview.skipped) unsupported rows skipped")
                        if preview.usesSelectedWeightUnit {
                            Picker("Weight unit in this CSV", selection: $weightUnit) {
                                ForEach(CSVWeightUnit.allCases) { unit in
                                    Text(unit.rawValue).tag(unit)
                                }
                            }
                            Toggle("I checked the weight unit in this file", isOn: $weightUnitConfirmed)
                            Text("The file has a Weight column without a unit. Choose the unit used by the exporting app before importing.")
                                .font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)
                        }
                        TextField("Gym name for this file (optional)", text: $gymName)
                        Text("Use a single gym only if it applies to the whole file. Previous weights match by gym location.")
                            .font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)
                        Text("Imported history does not add gym visits or post to Community.")
                            .font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)
                        Button(importing ? "Importing…" : "Import workouts") {
                            Task { await importSets(preview) }
                        }
                        .disabled(importing || (preview.usesSelectedWeightUnit && !weightUnitConfirmed))
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.fwbCanvas.ignoresSafeArea())
            .navigationTitle("Import Workout")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Color.fwbCanvas, for: .navigationBar)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .onChange(of: weightUnit) { _, unit in
                weightUnitConfirmed = false
                guard let csvText else { return }
                do { preview = try WorkoutCSVParser.parse(csvText, weightUnit: unit) }
                catch { preview = nil; status = error.localizedDescription }
            }
            .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.commaSeparatedText, .plainText]) { result in
                switch result {
                case .success(let url):
                    Task {
                        do {
                            let text = try await Task.detached(priority: .userInitiated) { try WorkoutCSVParser.readText(url) }.value
                            preview = try WorkoutCSVParser.parse(text, weightUnit: weightUnit)
                            csvText = text
                            weightUnitConfirmed = false
                            status = "Review the count, then import when ready."
                        } catch { status = error.localizedDescription; preview = nil; csvText = nil }
                    }
                case .failure: status = "The file could not be opened."; preview = nil; csvText = nil
                }
            }
        }
    }

    private func importSets(_ preview: WorkoutCSVPreview) async {
        importing = true
        status = "Checking existing workout history…"
        do {
            let count = try await WorkoutCSVUploader.save(preview, email: clientEmail, gym: gymName)
            status = count == 0 ? "All sets are already saved." : "Imported \(count) new sets."
            self.preview = nil
            NotificationCenter.default.post(name: .fwbWorkoutHistoryDidChange, object: nil)
        } catch {
            status = "Import stopped: \(error.localizedDescription)"
        }
        importing = false
    }
}
