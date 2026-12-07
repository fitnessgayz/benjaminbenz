import AVFAudio
import UIKit
import SwiftUI
import XCTest
@testable import FWBCoach

final class WorkoutLayoutTests: XCTestCase {
    func testHomeColumnsRefitWhenDuoRotatesBetweenWideAndNarrowViewports() throws {
        for width: CGFloat in [637, 919, 637] {
            let columns = try XCTUnwrap(ClientHomeColumns.fit(width: width, division: nil, allowsColumns: true))
            XCTAssertEqual(columns.leadingWidth + columns.gap + columns.trailingWidth, width)
            XCTAssertGreaterThan(columns.trailingWidth, columns.leadingWidth)
        }
        XCTAssertNil(ClientHomeColumns.fit(width: 370, division: nil, allowsColumns: true))
        XCTAssertNil(ClientHomeColumns.fit(width: 919, division: nil, allowsColumns: false))
    }

    func testHomeColumnsStayOnTheirSideOfAnActiveDivision() throws {
        let vertical = CGRect(x: 280, y: 0, width: 77, height: 800)
        let columns = try XCTUnwrap(ClientHomeColumns.fit(width: 637, division: vertical, allowsColumns: true))
        XCTAssertLessThanOrEqual(columns.leadingWidth, vertical.minX)
        XCTAssertGreaterThanOrEqual(columns.leadingWidth + columns.gap, vertical.maxX)
        XCTAssertEqual(columns.leadingWidth + columns.gap + columns.trailingWidth, 637)

        let horizontal = CGRect(x: 0, y: 310, width: 637, height: 62)
        XCTAssertNil(ClientHomeColumns.fit(width: 637, division: horizontal, allowsColumns: true))
        XCTAssertNil(ClientHomeColumns.fit(width: 637, division: vertical.offsetBy(dx: 36, dy: 0), allowsColumns: true))
    }

    func testWorkoutMusicAcceptsOnlySpotifyPlaylistLinks() {
        let playlist = "37i9dQZF1DX76Wlfdnj7AP"
        let expected = "https://open.spotify.com/playlist/\(playlist)"
        for input in [
            "  \(expected)?si=share-id  ",
            "https://open.spotify.com/intl-es/playlist/\(playlist)",
            "spotify:playlist:\(playlist)"
        ] {
            XCTAssertEqual(WorkoutMusicLink.spotifyPlaylist(input)?.absoluteString, expected)
        }
        for input in [
            "https://open.spotify.com.evil.example/playlist/\(playlist)",
            "https://open.spotify.com@elsewhere.example/playlist/\(playlist)",
            "http://open.spotify.com/playlist/\(playlist)",
            "https://open.spotify.com/track/\(playlist)",
            "spotify:playlist:too-short"
        ] {
            XCTAssertNil(WorkoutMusicLink.spotifyPlaylist(input), input)
        }
    }

    func testIntervalSoundAssetsAreBundled() throws {
        for name in ["work", "rest", "finished", "three-beeps", "chime", "whistle", "soft-gong", "boxing-bell"] {
            let url = try XCTUnwrap(Bundle.main.url(forResource: name, withExtension: "wav", subdirectory: "HIITCues"), name)
            let cue = try AVAudioPlayer(contentsOf: url)
            XCTAssertGreaterThan(cue.duration, 0, name)
            XCTAssertLessThan(cue.duration, 0.8, name)
        }
    }

    func testClientBrandMarkAndDisplayNameUseGRUNTRAcrossAppearances() throws {
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String, "GRUNTR")
        XCTAssertEqual(Bundle.main.bundleIdentifier, "com.benjaminbenz.fwb")

        func samplePixel(_ image: CGImage, x: Int, y: Int) throws -> [UInt8] {
            let pixel = try XCTUnwrap(image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)))
            let context = try XCTUnwrap(CGContext(
                data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            ))
            context.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            let rgba = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
            return Array(UnsafeBufferPointer(start: rgba, count: 4))
        }

        for style in [UIUserInterfaceStyle.light, .dark] {
            let traits = UITraitCollection(userInterfaceStyle: style)
            for (asset, size) in [("BrandMark", 256.0), ("ApprovedGRUNTRIcon", 1024.0), ("LaunchPulseMark", 96.0)] {
                let mark = try XCTUnwrap(UIImage(named: asset, in: .main, compatibleWith: traits))
                let image = try XCTUnwrap(mark.cgImage)
                XCTAssertEqual(mark.size, CGSize(width: size, height: size))
                XCTAssertEqual(image.width, Int(mark.size.width * mark.scale))
                XCTAssertEqual(image.height, Int(mark.size.height * mark.scale))

                let background = try samplePixel(image, x: image.width / 10, y: image.height / 10)
                if asset == "LaunchPulseMark" {
                    XCTAssertEqual(background[3], 0, asset)
                } else {
                    XCTAssertEqual(background[3], 255, asset)
                    for channel in background.prefix(3) {
                        if style == .light {
                            XCTAssertGreaterThan(channel, 230, asset)
                        } else {
                            XCTAssertLessThan(channel, 40, asset)
                        }
                    }
                }

                if asset == "BrandMark" || asset == "LaunchPulseMark" {
                    let logo = try samplePixel(image, x: image.width / 2, y: image.height / 2)
                    XCTAssertGreaterThan(logo[3], 240, asset)
                    XCTAssertGreaterThan(Int(logo[2]) - Int(logo[1]), 30, asset)
                    XCTAssertGreaterThan(Int(logo[1]) - Int(logo[0]), 45, asset)
                }
            }
        }
    }

    func testNewExerciseAnatomyCardsArePackagedAndVariantSpecific() throws {
        let names = [
            "Close-Grip Lat Pulldown", "Incline Machine Chest Press", "Incline Dumbbell Curl",
            "Standing Dumbbell Shoulder Press", "Standing Leg Curl", "Hip Thrust Machine",
            "Seated Dip Machine", "Plank", "Side Plank", "Decline Cable Fly"
        ]
        let assets = try names.enumerated().map { index, name in
            let media = ExerciseMedia.preview(for: Exercise(code: "probe", name: name), approvedExercises: [])
            let asset = try XCTUnwrap(media.anatomyAssetName, name)
            XCTAssertTrue(asset.hasPrefix("ExerciseAnatomy-\(index + 51)-"))
            XCTAssertNotNil(UIImage(named: asset), "Missing bundled image for \(name)")
            return asset
        }
        XCTAssertEqual(Set(assets).count, names.count)
        XCTAssertEqual(BundledExerciseAnatomy.assetName(for: "INCLINE DB CURL"), assets[2])
        XCTAssertEqual(BundledExerciseAnatomy.assetName(for: "Front Plank"), assets[7])
        XCTAssertEqual(BundledExerciseAnatomy.assetName(for: "Seated Dip"), assets[6])
        let catalogID = try XCTUnwrap(UUID(uuidString: "14e0e888-5182-44e0-b73f-0e6ba65a49f4"))
        XCTAssertEqual(BundledExerciseAnatomy.assetName(for: "Catalog rename", approvedID: catalogID), assets[0])
        XCTAssertNil(BundledExerciseAnatomy.assetName(for: "Incline Dumbbell Curl", approvedID: UUID()))
        XCTAssertNil(BundledExerciseAnatomy.assetName(for: "Incline Barbell Curl"))
        XCTAssertEqual(BundledExerciseAnatomy.assetName(for: "Seated Dumbbell Shoulder Press"), "ExerciseAnatomy-25-seated-dumbbell-shoulder-press")
        XCTAssertNil(BundledExerciseAnatomy.assetName(for: "Dumbbell Hip Thrust"))
    }

    func testWorkoutPreviewDisplaysOnlyConfiguredRest() {
        XCTAssertNil(ExercisePreviewPrescriptionBadge.restLabel(""))
        XCTAssertNil(ExercisePreviewPrescriptionBadge.restLabel("  "))
        XCTAssertEqual(ExercisePreviewPrescriptionBadge.restLabel(" 75 sec "), "Rest 75 sec")
        XCTAssertEqual(ExercisePreviewPrescriptionBadge.restLabel("1:30"), "Rest 1:30")
        XCTAssertEqual(ExercisePreviewPrescriptionBadge.restLabel("0 sec"), "Rest off")
        XCTAssertEqual(ExercisePreviewPrescriptionBadge.restLabel("OFF"), "Rest off")
    }

    func testReadOnlyExerciseGuideUsesProgramInstructionsWithoutArtwork() {
        let exercise = Exercise(code: "a", name: "Arm Blaster", instructions: ["First cue", "Second cue"])
        let media = ExerciseMedia.preview(for: exercise, approvedExercises: [])
        XCTAssertFalse(media.hasVisual)
        XCTAssertEqual(media.instructions, "First cue\nSecond cue")
    }

    func testClientDockUsesSocialForProfileAndFeed() {
        XCTAssertEqual(ClientRootTab.dockTabs, [.today, .workouts, .profile, .spotter])
        XCTAssertEqual(Set(ClientRootTab.dockTabs.map(\.id)).count, ClientRootTab.dockTabs.count)
        XCTAssertEqual(ClientRootTab.profile.dockTitle, "Social")
        XCTAssertEqual(ClientRootTab.notifications.title, "Settings")
        XCTAssertEqual(ClientRootTab.workouts.title, "Routine")
    }

    func testSecondaryDestinationsStayOutOfPrimaryDock() {
        XCTAssertFalse(ClientRootTab.dockTabs.contains(.questionnaire))
        XCTAssertFalse(ClientRootTab.dockTabs.contains(.sessions))
        XCTAssertFalse(ClientRootTab.dockTabs.contains(.stats))
        XCTAssertFalse(ClientRootTab.dockTabs.contains(.nutrition))
        XCTAssertFalse(ClientRootTab.dockTabs.contains(.logs))
        XCTAssertFalse(ClientRootTab.dockTabs.contains(.progress))
        XCTAssertFalse(ClientRootTab.dockTabs.contains(.notifications))
        XCTAssertTrue(ClientRootTab.allCases.contains(.stats))
        XCTAssertTrue(ClientRootTab.allCases.contains(.nutrition))
    }

    func testClientDockCanHideShowReorderAndAlwaysKeepsProfile() {
        var layout = ClientDockLayout.default
        layout.hide(.workouts)
        layout.hide(.profile)
        XCTAssertEqual(layout.visible, [.today, .profile, .spotter])
        XCTAssertEqual(layout.hidden, [.workouts])

        layout.moveVisible(from: IndexSet(integer: 2), to: 0)
        XCTAssertEqual(layout.visible, [.spotter, .today, .profile])
        layout.show(.workouts)
        XCTAssertEqual(layout.visible, [.spotter, .today, .workouts, .profile])
        XCTAssertTrue(layout.hidden.isEmpty)
    }

    @MainActor
    func testClientDockPreferencesPersistPerAccountAndRepairInvalidSavedLayout() throws {
        let suite = "client-dock-tests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let firstAccount = UUID()
        let secondAccount = UUID()
        let first = ClientDockPreferences(accountID: firstAccount, defaults: defaults)
        first.hide(.workouts)
        XCTAssertEqual(ClientDockPreferences(accountID: firstAccount, defaults: defaults).layout.hidden, [.workouts])
        XCTAssertEqual(ClientDockPreferences(accountID: secondAccount, defaults: defaults).layout, .default)

        let legacyDefault = try JSONSerialization.data(withJSONObject: [
            "visible": ClientDockLayout.previousDefaultOrder.map(\.rawValue),
            "hidden": [String]()
        ])
        defaults.set(legacyDefault, forKey: "fwb.clientDockLayout.v1.\(secondAccount.uuidString.lowercased())")
        let migrated = ClientDockPreferences(accountID: secondAccount, defaults: defaults)
        XCTAssertEqual(migrated.layout, .default)
        migrated.moveVisible(from: IndexSet(integer: 3), to: 2)
        XCTAssertEqual(ClientDockPreferences(accountID: secondAccount, defaults: defaults).layout.visible,
                       [.today, .workouts, .spotter, .profile])

        let repaired = ClientDockLayout(visible: [.workouts, .workouts, .logs, .progress], hidden: [.notifications, .today, .profile])
        XCTAssertEqual(repaired.visible, [.workouts, .profile, .spotter])
        XCTAssertEqual(repaired.hidden, [.today])
        first.reset()
        XCTAssertEqual(ClientDockPreferences(accountID: firstAccount, defaults: defaults).layout, .default)
    }

    func testCanonicalClientBrandCopy() {
        XCTAssertEqual(FWBBrand.productName, "GRUNTR")
        XCTAssertEqual(FWBBrand.promise, "Lift hard. Grunt harder.")
    }

    func testWorkoutWeekStreakAllowsCurrentWeekToBeInProgressAndStopsAtMissingWeek() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let today = calendar.date(from: DateComponents(year: 2026, month: 10, day: 8))!
        XCTAssertEqual(ClientWorkoutWeekStreak.count(workoutDays: ["2026-10-01", "2026-09-21", "2026-09-13"],
            today: today, calendar: calendar), 2)
        XCTAssertEqual(ClientWorkoutWeekStreak.count(workoutDays: ["2026-10-08", "2026-10-01", "2026-09-21"],
            today: today, calendar: calendar), 3)
        XCTAssertEqual(ClientWorkoutWeekStreak.count(workoutDays: ["2026-09-21"],
            today: today, calendar: calendar), 0)
    }

    private let programID = UUID(uuidString: "A6875577-72B1-4EB5-85F1-85A856CA93F0")!
    private var source: [[String: Any]] {
        [
            ["title": "Workout A", "focus": "Strength", "coach_revision": 1,
             "exercises": [["code": "A1", "name": "Press", "prescription": "3 × 8"], ["code": "A2", "name": "Curl"]]],
            ["title": "Workout B", "exercises": [["code": "B1", "name": "Squat"]]]
        ]
    }

    func testV2AppliesPersonalExercisesWithoutReorderingAssignedWorkouts() throws {
        let layout = try makeLayout(exercises: [[
            ["code": "A2", "name": "Row", "prescription": "4 × 10", "rest": "90 sec"],
            ["code": "A1", "name": "Press", "prescription": "3 × 8"]
        ], []])
        let program = try decode(workouts: source, layout: layout)
        XCTAssertEqual(program.workouts.map(\.title), ["Workout A", "Workout B"])
        XCTAssertEqual(program.workouts[0].exercises.map(\.name), ["Row", "Press"])
        XCTAssertEqual(program.workouts[0].exercises[0].prescription, "4 × 10")
        XCTAssertEqual(program.workouts[0].exercises[0].rest, "90 sec")
        XCTAssertTrue(program.workouts[1].exercises.isEmpty)
        XCTAssertEqual(program.assignedWorkouts[0].exercises.map(\.name), ["Press", "Curl"])
        XCTAssertEqual(program.workouts.map(\.id), program.assignedWorkouts.map(\.id))
    }

    func testCoachChangesToUnknownSourceFieldsInvalidateSavedEdits() throws {
        let layout = try makeLayout(exercises: [[ ["name": "Row"] ], []])
        var changed = source
        changed[0]["coach_revision"] = 2
        let program = try decode(workouts: changed, layout: layout)
        XCTAssertEqual(program.workouts, program.assignedWorkouts)
        XCTAssertEqual(program.workouts[0].exercises[0].name, "Press")
    }

    func testCoachPrescriptionChangeInvalidatesSavedEdits() throws {
        let layout = try makeLayout(exercises: [[ ["name": "Row"] ], []])
        var changed = source
        changed[0]["exercises"] = [["name": "Press", "prescription": "5 × 5"]]
        let program = try decode(workouts: changed, layout: layout)
        XCTAssertEqual(program.workouts[0].exercises[0].prescription, "5 × 5")
    }

    func testLegacyMalformedAndWrongVersionLayoutsUseAssignedWorkouts() throws {
        let valid = try makeLayout(exercises: [[ ["name": "Row"] ], []])
        let layouts: [Any] = [
            NSNull(), "invalid", ["version": 1, "source": valid["source"]!, "order": []],
            ["version": "2", "source": valid["source"]!, "exercises": [[]]],
            ["version": 2, "source": "not JSON", "exercises": [[]]],
            ["version": 2, "source": valid["source"]!, "exercises": "invalid"]
        ]
        for layout in layouts {
            let program = try decode(workouts: source, layout: layout)
            XCTAssertEqual(program.workouts, program.assignedWorkouts)
        }
    }

    func testMalformedExerciseArrayFallsBackPerWorkoutAndMissingIndexIsPreserved() throws {
        let malformedExercises: [[Any]] = [[NSNull(), "invalid"]]
        let malformed = try makeLayout(exercises: malformedExercises)
        let invalidProgram = try decode(workouts: source, layout: malformed)
        XCTAssertEqual(invalidProgram.workouts, invalidProgram.assignedWorkouts)

        let partial = try makeLayout(exercises: [[ ["name": "Row"] ]])
        let program = try decode(workouts: source, layout: partial)
        XCTAssertEqual(program.workouts[0].exercises[0].name, "Row")
        XCTAssertEqual(program.workouts[1], program.assignedWorkouts[1])
    }

    func testNumericKeyedExerciseOverridesMatchWebPropertyAccess() throws {
        let layout = try makeLayout(exercises: ["0": [["name": "Row"]], "1": []])
        let program = try decode(workouts: source, layout: layout)
        XCTAssertEqual(program.workouts[0].exercises[0].name, "Row")
        XCTAssertTrue(program.workouts[1].exercises.isEmpty)
    }

    func testNullOptionalProgramFieldsDoNotBlockWorkouts() throws {
        let program = try decode(workouts: source, layout: NSNull())
        XCTAssertEqual(program.clientName, "Client")
        XCTAssertEqual(program.sessionCountUsed, 0)
        XCTAssertEqual(program.workouts.count, 2)
    }

    func testNutritionReplacementPreservesAssignedAndPersonalWorkouts() throws {
        let program = try decode(workouts: source, layout: makeLayout(exercises: [[ ["name": "Row"] ], []]))
        let plan = try XCTUnwrap(ClientProgram.preview.nutritionPlan)
        let updated = program.replacingNutritionPlan(plan)
        XCTAssertEqual(updated.workouts, program.workouts)
        XCTAssertEqual(updated.assignedWorkouts, program.assignedWorkouts)
        XCTAssertEqual(updated.clientWorkoutLayout, program.clientWorkoutLayout)
    }

    @MainActor
    func testProgramSelectionOnlySelectsAvailablePrograms() throws {
        let first = try decode(workouts: source, layout: NSNull())
        let second = try decode(workouts: [], layout: NSNull(), id: UUID())
        let store = ClientProgramStore(previewProgram: first, availablePrograms: [first, second])
        store.selectProgram(second.id)
        XCTAssertEqual(store.program?.id, second.id)
        XCTAssertEqual(store.availablePrograms.count, 2)
        store.selectProgram(UUID())
        XCTAssertEqual(store.program?.id, second.id)
    }

    func testUpdateEncodingMatchesWebFingerprintAndPreservesUnknownExerciseFields() throws {
        let raw = #"[{"title":"A","exercises":[{"name":"Press","code":"A1","coach":{"tempo":"slow"}},{"name":"Row","code":"A2","video_url":"https://example.com/demo","extra":true}]},{"title":"B","exercises":[{"name":"Squat","code":"B1","note":"retain"}]}]"#
        let data = Data("{\"id\":\"\(programID.uuidString)\",\"client_email\":\"client@example.com\",\"workouts\":\(raw)}".utf8)
        let program = try JSONDecoder().decode(ClientProgram.self, from: data)
        let update = try ClientWorkoutLayoutUpdate.make(
            from: program, responseData: data, workoutID: program.workouts[0].id,
            exercises: Array(program.workouts[0].exercises.reversed())
        )
        let encoded = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(update)) as? [String: Any])
        XCTAssertEqual(Set(encoded.keys), ["client_workout_layout"])
        let layout = try XCTUnwrap(encoded["client_workout_layout"] as? [String: Any])
        XCTAssertEqual(layout["source"] as? String, raw)
        let exercises = try XCTUnwrap(layout["exercises"] as? [[[String: Any]]])
        XCTAssertEqual(exercises[0][0]["name"] as? String, "Row")
        XCTAssertEqual(exercises[0][0]["extra"] as? Bool, true)
        XCTAssertNil(exercises[0][0]["video"])
        XCTAssertEqual(exercises[0][0]["video_url"] as? String, "https://example.com/demo")
        XCTAssertEqual((exercises[0][1]["coach"] as? [String: String])?["tempo"], "slow")
        XCTAssertEqual(exercises[1][0]["note"] as? String, "retain")
    }

    func testUpdatePreservesOtherWorkoutOverridesAndRestoreUsesAssignedExercises() throws {
        let original = try decode(workouts: source, layout: makeLayout(exercises: [[ ["code": "A1", "name": "Row"] ], []]))
        let data = try original.workoutLayoutPreviewResponseData()
        let update = try ClientWorkoutLayoutUpdate.make(
            from: original, responseData: data, workoutID: original.workouts[0].id,
            exercises: [Exercise(code: "A1", name: "Row", prescription: "5 × 6")]
        )
        let edited = original.replacingWorkoutLayout(update.clientWorkoutLayout)
        XCTAssertEqual(edited.workouts[0].exercises[0].prescription, "5 × 6")
        XCTAssertTrue(edited.workouts[1].exercises.isEmpty)
        XCTAssertFalse(original.hasSameWorkoutRevision(as: edited))
        let restore = try ClientWorkoutLayoutUpdate.make(from: edited, responseData: data, restoring: true)
        XCTAssertEqual(edited.replacingWorkoutLayout(restore.clientWorkoutLayout).workouts, original.assignedWorkouts)
    }

    @MainActor
    func testPreviewCanEditAndRestoreWithoutAnAuthenticatedSession() async throws {
        let original = ClientProgram.preview
        let store = ClientProgramStore(previewProgram: original)
        let saved = await store.saveWorkoutExercises(
            workoutID: original.workouts[0].id,
            exercises: [Exercise(code: "A1", name: "Preview Row", prescription: "3 × 10")]
        )
        XCTAssertTrue(saved)
        XCTAssertEqual(store.program?.workouts[0].exercises.first?.name, "Preview Row")
        XCTAssertEqual(store.workoutLayoutSaveState, .saved)
        let restored = await store.restoreAssignedWorkoutExercises()
        XCTAssertTrue(restored)
        XCTAssertEqual(store.program?.workouts, original.assignedWorkouts)
    }

    private func makeLayout(exercises: Any) throws -> [String: Any] {
        let data = try JSONSerialization.data(withJSONObject: source, options: [.sortedKeys])
        return ["version": 2, "source": String(decoding: data, as: UTF8.self), "order": [1, 0], "exercises": exercises]
    }

    private func decode(workouts: [[String: Any]], layout: Any, id: UUID? = nil) throws -> ClientProgram {
        let object: [String: Any] = [
            "id": (id ?? programID).uuidString, "client_email": "client@example.com",
            "client_name": NSNull(), "session_count_used": NSNull(),
            "workouts": workouts, "client_workout_layout": layout
        ]
        return try JSONDecoder().decode(ClientProgram.self, from: JSONSerialization.data(withJSONObject: object))
    }
}

extension WorkoutLayoutTests {
    @MainActor
    func testFloatingClientDockLeavesPinnedScreenActionsAboveIt() async throws {
        let pinnedAction = DockFrameProbe()
        let dock = DockFrameProbe()
        let viewport = DockFrameProbe()
        let dockHeight: CGFloat = 62
        let dockInset: CGFloat = 8
        let clearance = dockHeight + 2 * dockInset
        let host = UIHostingController(rootView: ClientDockViewport(floats: true) {
            NavigationStack {
                ScrollView {
                    VStack {
                        ForEach(0..<18) { Text("Exercise \($0)").frame(height: 44) }
                    }
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    Button("Copy workout") {}
                        .frame(minHeight: 44)
                        .background(pinnedAction)
                        .padding(.bottom, clearance)
                }
                .background(viewport)
                .navigationTitle("Workout Log")
                .navigationBarTitleDisplayMode(.inline)
            }
        } dock: {
            Color.clear.frame(height: dockHeight)
                .background(dock)
                .padding(.vertical, dockInset)
        })

        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 375, height: 667))
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        try await Task.sleep(for: .milliseconds(200))
        window.layoutIfNeeded()
        let container = try XCTUnwrap(host.view)
        let dockFrame = try XCTUnwrap(dock.frame(in: container))
        let pinnedFrame = try XCTUnwrap(pinnedAction.frame(in: container))
        let viewportFrame = try XCTUnwrap(viewport.frame(in: container))

        XCTAssertEqual(viewportFrame.maxY, container.safeAreaLayoutGuide.layoutFrame.maxY, accuracy: 2)
        XCTAssertEqual(dockFrame.minY - pinnedFrame.maxY, dockInset, accuracy: 2)
    }

    @MainActor
    func testClientDockFloatsOverScrollViewportAndLeavesLastRowReachable() async throws {
        let viewport = DockFrameProbe()
        let lastRow = DockFrameProbe()
        let dock = DockFrameProbe()
        let dockHeight: CGFloat = 62
        let dockPadding: CGFloat = 8
        let bottomClearance = dockHeight + 2 * dockPadding + 8
        let host = UIHostingController(rootView: ClientDockViewport(floats: true) {
            NavigationStack {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(0..<24) { Text("Option \($0)").frame(height: 44) }
                        Text("Last option")
                            .frame(height: 44)
                            .background(lastRow)
                    }
                }
                .defaultScrollAnchor(.bottom)
                .contentMargins(.bottom, bottomClearance, for: .scrollContent)
                .background(viewport)
                .navigationTitle("Workout")
                .navigationBarTitleDisplayMode(.inline)
            }
        } dock: {
            Color.clear
                .frame(height: dockHeight)
                .background(dock)
                .padding(.vertical, dockPadding)
        })

        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 375, height: 667))
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        try await Task.sleep(for: .milliseconds(200))
        window.layoutIfNeeded()
        let container = try XCTUnwrap(host.view)
        let viewportFrame = try XCTUnwrap(viewport.frame(in: container))
        let lastRowFrame = try XCTUnwrap(lastRow.frame(in: container))
        let dockFrame = try XCTUnwrap(dock.frame(in: container))

        XCTAssertEqual(viewportFrame.maxY, container.safeAreaLayoutGuide.layoutFrame.maxY, accuracy: 2)
        XCTAssertEqual(viewportFrame.maxY - dockFrame.maxY, dockPadding, accuracy: 2)
        XCTAssertGreaterThanOrEqual(lastRowFrame.minY, viewportFrame.minY)
        XCTAssertLessThanOrEqual(lastRowFrame.maxY + dockPadding, dockFrame.minY)
    }

    @MainActor
    func testClientDockReservesViewportForNavigationAndPinnedControls() async throws {
        for (typeSize, dockHeight) in [(DynamicTypeSize.large, CGFloat(62)), (.accessibility3, 95)] {
            for showsDock in [true, false] {
                let viewport = DockFrameProbe()
                let pinnedAction = DockFrameProbe()
                let dock = DockFrameProbe()
                let host = UIHostingController(rootView: ClientDockViewport {
                    NavigationStack {
                        ScrollView {
                            VStack {
                                ForEach(0..<18) { Text("Option \($0)") }
                            }
                        }
                        .safeAreaInset(edge: .bottom, spacing: 0) {
                            Button("Next") {}
                                .frame(minHeight: 44)
                                .background(pinnedAction)
                        }
                        .navigationTitle("Generate Workout Plan")
                        .navigationBarTitleDisplayMode(.inline)
                    }
                    .background(viewport)
                } dock: {
                    if showsDock {
                        Color.clear.frame(height: dockHeight)
                            .background(dock)
                            .padding(.vertical, 8)
                    }
                }
                .environment(\.dynamicTypeSize, typeSize))

                let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 375, height: 667))
                window.rootViewController = host
                window.isHidden = false
                try await Task.sleep(for: .milliseconds(200))
                window.layoutIfNeeded()
                let container = try XCTUnwrap(host.view)
                let viewportFrame = try XCTUnwrap(viewport.frame(in: container))
                let pinnedFrame = try XCTUnwrap(pinnedAction.frame(in: container))
                XCTAssertEqual(viewportFrame.maxY, pinnedFrame.maxY, accuracy: 2)
                if showsDock {
                    let dockFrame = try XCTUnwrap(dock.frame(in: container))
                    XCTAssertEqual(dockFrame.minY - pinnedFrame.maxY, 8, accuracy: 2)
                    XCTAssertEqual(dockFrame.height, dockHeight, accuracy: 1)
                    XCTAssertEqual(container.safeAreaLayoutGuide.layoutFrame.maxY - dockFrame.maxY, 8, accuracy: 2)
                } else {
                    XCTAssertNil(dock.frame(in: container))
                    XCTAssertEqual(viewportFrame.maxY, container.safeAreaLayoutGuide.layoutFrame.maxY, accuracy: 2)
                }
                window.isHidden = true
            }
        }
    }
}

private struct DockFrameProbe: UIViewRepresentable {
    private final class Storage { weak var nativeView: UIView? }
    private let storage = Storage()

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        storage.nativeView = view
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {}

    func frame(in container: UIView) -> CGRect? {
        storage.nativeView.map { $0.convert($0.bounds, to: container) }
    }
}

extension WorkoutLayoutTests {
    func testExploreSportRoutinesKeepUniqueIdentitiesAndLoggerSetTypes() throws {
        let programs = ExploreRoutinePrograms.sportPrograms
        XCTAssertEqual(programs.map(\.title), ["Pickleball", "Tennis", "Basketball", "Volleyball", "Swimming", "Running"])
        XCTAssertEqual(Set(programs.map(\.id)).count, programs.count)

        let routines = programs.flatMap(\.routines)
        XCTAssertEqual(Set(routines.map(\.id)).count, routines.count)
        XCTAssertEqual(Set(routines.map(\.title)).count, routines.count)
        XCTAssertEqual(ExploreRoutinePrograms.sportRoutineIDs, Set(routines.map(\.id)))
        XCTAssertTrue(Set(routines.map(\.id)).isDisjoint(with: ExploreRoutinePrograms.programs.flatMap(\.routines).map(\.id)))

        for program in programs {
            XCTAssertEqual(program.routines.map(\.title), ["Warm-up", "Mobility", "Strength"].map { "\(program.title) \($0)" })
            for workout in program.routines {
                // Explore launches "single" prescriptions through the generated logger path.
                XCTAssertEqual(workout.format, "single")
                XCTAssertFalse(workout.exercises.isEmpty, workout.title)
                XCTAssertEqual(Set(workout.exercises.map(\.id)).count, workout.exercises.count, workout.title)
                for exercise in workout.exercises {
                    let isTimedTarget = exercise.prescription.contains("seconds") || exercise.prescription.contains("sec/side")
                    XCTAssertEqual(GeneratedWorkoutLoggerPreparation.initialSetType(for: exercise),
                                   isTimedTarget ? .timed : .working,
                                   "\(workout.title): \(exercise.name) · \(exercise.prescription)")
                }
            }
        }

        func exercise(in title: String, named name: String) throws -> Exercise {
            let workout = try XCTUnwrap(routines.first { $0.title == title }, title)
            return try XCTUnwrap(workout.exercises.first { $0.name == name }, name)
        }

        func setType(in title: String, for name: String) throws -> WorkoutSetType {
            try GeneratedWorkoutLoggerPreparation.initialSetType(for: exercise(in: title, named: name))
        }

        XCTAssertEqual(try setType(in: "Pickleball Warm-up", for: "Pickleball Split Step"), .timed)
        XCTAssertEqual(try setType(in: "Pickleball Mobility", for: "Standing Calf Stretch"), .timed)
        XCTAssertEqual(try setType(in: "Tennis Strength", for: "Side Plank"), .timed)
        XCTAssertEqual(try setType(in: "Basketball Strength", for: "Goblet Squat"), .working)

        let newTargets: [(title: String, name: String, prescription: String, type: WorkoutSetType, rest: Int)] = [
            ("Swimming Warm-up", "Arm Circles", "30 seconds x 2 sets", .timed, 15),
            ("Swimming Strength", "One-Arm Dumbbell Row", "3 x 8–12 reps per side", .working, 60),
            ("Running Warm-up", "High Knees", "25 seconds x 2 sets", .timed, 15),
            ("Running Strength", "Dumbbell Step Up", "3 x 8–10 reps per side", .working, 60)
        ]
        for target in newTargets {
            let movement = try exercise(in: target.title, named: target.name)
            XCTAssertEqual(movement.prescription, target.prescription)
            XCTAssertEqual(GeneratedWorkoutLoggerPreparation.initialSetType(for: movement), target.type)
            XCTAssertEqual(RestDurationParser.seconds(from: movement.rest, defaultSeconds: 120), target.rest)
        }

        let swimming = try XCTUnwrap(routines.first { $0.title == "Swimming Warm-up" })
        let swimmingID = ContinuitySync.stableUUID(namespace: "fwb-explore-sport-routine-v1", name: "swimming-warm-up")
        XCTAssertEqual(swimming.id, swimmingID)
        let snapshot = OfflineWorkoutSession(clientEmail: "sports@example.com", workoutTemplateID: swimming.id,
            entryDate: "2026-11-26", workoutTitle: swimming.title, exercises: swimming.exercises, drafts: [])
        let date = Date(timeIntervalSince1970: 0)
        let active = ActiveWorkoutSession(snapshot: snapshot, startedAt: date, entryDate: date,
            workoutID: swimming.id, workoutFocus: swimming.focus, workoutFormat: swimming.format,
            isGeneratedWorkout: true, customWorkoutFormatRaw: CustomWorkoutFormat.single.rawValue,
            energyBefore: nil, energyAfter: nil)
        let restored = try JSONDecoder().decode(ActiveWorkoutSession.self, from: JSONEncoder().encode(active)).workout
        XCTAssertEqual(restored.id, swimmingID)
        XCTAssertTrue(ExploreRoutinePrograms.sportRoutineIDs.contains(restored.id))
        XCTAssertEqual(restored.exercises.map(\.rest), swimming.exercises.map(\.rest))
    }

    func testExploreAtHomeRoutinesHaveOrderedLevelsEquipmentAndStableIDs() {
        let routines = ExploreTrainingCatalog.atHomeRoutines
        XCTAssertEqual(routines.map(\.focus), [
            "Beginner · Bodyweight", "Intermediate · Bodyweight",
            "Intermediate · Dumbbells", "Advanced · Dumbbells",
        ])
        let legacy = ExploreTrainingCatalog.routines
        XCTAssertEqual(legacy.map(\.title), ["At Home", "Travel", "Dumbbells Only", "Gym", "Mobility"])
        XCTAssertTrue(Set(routines.map(\.id)).isDisjoint(with: legacy.map(\.id)))
        XCTAssertEqual(Set(routines.map(\.id)).count, 4)
        XCTAssertEqual(routines.map(\.id), ["foundations", "lower-core", "upper-strength", "full-strength"].map {
            ContinuitySync.stableUUID(namespace: "fwb-explore-at-home-v1", name: $0)
        })
        XCTAssertEqual(routines.map { $0.exercises.count }, [4, 5, 5, 6])
        let timed = routines.flatMap(\.exercises).filter { GeneratedWorkoutLoggerPreparation.initialSetType(for: $0) == .timed }
        XCTAssertEqual(timed.map(\.name), ["Side Plank", "Front Plank"])
        for routine in routines {
            XCTAssertEqual(Set(routine.exercises.map(\.id)).count, routine.exercises.count)
            XCTAssertTrue(routine.exercises.allSatisfy {
                !$0.name.isEmpty && $0.prescription.contains(" sets") && !$0.rest.isEmpty
            })
            XCTAssertTrue(routine.exercises.allSatisfy { !$0.name.contains("Bench Press") })
        }
    }

    func testExploreAtHomeRoutineCoverArtMatchesTheExistingCardGrid() throws {
        let cards = ExploreTrainingCatalog.atHomeCoveredRoutines
        XCTAssertEqual(cards.map(\.workout.title), [
            "Full Body Foundations", "Lower Body & Core", "Upper Body Strength", "Full Body Strength",
        ])
        XCTAssertEqual(cards.map(\.coverSlug), ["full-body", "abs-butt", "benjamin-push-day", "upper-lower"])
        XCTAssertEqual(cards.map(\.id), ExploreTrainingCatalog.atHomeRoutines.map(\.id))
        for card in cards {
            let image = try XCTUnwrap(UIImage(named: "RoutineDrawing-\(card.coverSlug)"), card.workout.title)
            XCTAssertEqual(image.size.width / image.size.height, 1.5, accuracy: 0.01, card.workout.title)
        }
    }

    func testAtHomeRoutineIllustrationsArePackagedAndRejectDifferentVariants() throws {
        let expected = [
            "Push-Up", "Bodyweight Squat", "Goblet Squat", "Dumbbell Romanian Deadlift", "One-Arm Dumbbell Row",
            "Dumbbell Reverse Fly", "Hammer Curl", "Dead Bug", "Standing Dumbbell Shoulder Press",
            "Front Plank", "Side Plank",
        ]
        let movements = Set(ExploreTrainingCatalog.atHomeRoutines.flatMap(\.exercises).map(\.name))
        XCTAssertEqual(movements.filter { BundledExerciseAnatomy.assetName(for: $0) != nil }, Set(expected))
        for name in expected {
            let asset = try XCTUnwrap(BundledExerciseAnatomy.assetName(for: name))
            XCTAssertNotNil(UIImage(named: asset), "Missing bundled illustration for \(name)")
        }
        let pushUpID = UUID(uuidString: "07931525-adcc-474d-8582-98e79ccdaaff")!
        XCTAssertNotNil(BundledExerciseAnatomy.assetName(for: "Push-Up", approvedID: pushUpID))
        XCTAssertNil(BundledExerciseAnatomy.assetName(for: "Push-Up", approvedID: UUID()))
        XCTAssertNil(BundledExerciseAnatomy.assetName(for: "Dumbbell Floor Press"))
    }
}


extension WorkoutLayoutTests {
    func testFullGalleryAssetsLoadAndDoNotApplyUnmatchedVariants() {
        let assets = BundledExerciseAnatomy.mappedAssets
        XCTAssertEqual(assets.count, 58)
        XCTAssertEqual(Set(assets).count, 58)
        for asset in assets { XCTAssertNotNil(UIImage(named: asset), "Missing bundled illustration: \(asset)") }
        for name in [
            "Standing Cable Glute Kickback", "Preacher Curl", "Cable Crunch", "Kneeling Cable Crunch",
            "Assisted Pull-Up", "Incline Push-Up", "Standing Calf Raise", "Seated Dumbbell Row",
            "Bulgarian Split Squat", "Dumbbell Floor Press", "Hack Squat", "Pendulum Squat",
            "Leg Press", "Horizontal Leg Press", "Cable Curl",
        ] {
            XCTAssertNil(BundledExerciseAnatomy.assetName(for: name), "Incorrect offline match: \(name)")
        }
        XCTAssertEqual(BundledExerciseAnatomy.assetName(for: "Standing Cable Crunch (Star Trac)"),
                       "ExerciseAnatomy-38-cable-crunch")
        XCTAssertEqual(BundledExerciseAnatomy.assetName(for: "Two Dumbbell Bulgarian Split Squat"),
                       "ExerciseAnatomy-31-bulgarian-split-squat")
    }

    func testIllustrationIsPrimaryStillButKeepsApprovedMotionAndVideo() {
        func fixture(id: String, name: String, aliases: [String] = []) -> ApprovedExercise {
            ApprovedExercise(
                id: UUID(uuidString: id)!, name: name, aliases: aliases,
                primaryMuscle: "lats", secondaryMuscles: [], equipment: "machine",
                difficulty: "beginner", movementPattern: "pull", defaultSets: 3,
                defaultReps: "10", defaultRestSeconds: 60, substitutionGroup: "pulldown",
                demoURL: "https://youtu.be/ZeSIXXSuVvk", imageURL: "https://example.com/photo.jpg",
                motionURL: "\(AppConfiguration.supabaseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/")))/storage/v1/object/public/exercise-images/approved/2026-11-22/motion-webp/fixture.webp",
                instructions: "Local fixture"
            )
        }
        let ambiguous = fixture(id: "6a90808c-384f-44a1-bfe1-2de36772be65", name: "Lat Pulldown", aliases: ["Lat Pulldown Machine"])
        let pinned = fixture(id: "58f16fc2-95da-4634-9b9e-fe505aab9b8b", name: "Lat Pulldown Machine")
        let matching = ExerciseMedia.preview(for: Exercise(code: "A1", name: pinned.name), approvedExercises: [ambiguous, pinned])
        XCTAssertEqual(matching.primaryStaticArtwork, .illustration("ExerciseAnatomy-05-lat-pulldown-machine"))
        XCTAssertEqual(matching.imageURL?.absoluteString, pinned.imageURL)
        XCTAssertEqual(matching.motionURL?.absoluteString, pinned.motionURL)
        XCTAssertEqual(matching.fallbackDemoURL?.absoluteString, pinned.demoURL)
        let unmatched = ExerciseMedia.preview(for: Exercise(code: "A2", name: ambiguous.name), approvedExercises: [ambiguous, pinned])
        XCTAssertEqual(unmatched.primaryStaticArtwork, .none)
        XCTAssertFalse(unmatched.hasStaticArtwork)
        XCTAssertEqual(unmatched.motionURL?.absoluteString, ambiguous.motionURL)
    }
}

extension WorkoutLayoutTests {
    func testLatestCatalogAnatomyWinsWithoutReplacingMotionOrBundledFallback() throws {
        let origin = AppConfiguration.supabaseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let anatomyRoot = origin + "/storage/v1/object/public/exercise-images/anatomy/2026-11-21/"
        let motionRoot = origin + "/storage/v1/object/public/exercise-videos/generated/"
        func fixture(id: String, name: String, image: String, motion: String) -> ApprovedExercise {
            ApprovedExercise(
                id: UUID(uuidString: id)!, name: name, aliases: [], primaryMuscle: "glutes",
                secondaryMuscles: [], equipment: "machine", difficulty: "beginner", movementPattern: "squat",
                defaultSets: 3, defaultReps: "10", defaultRestSeconds: 60, substitutionGroup: "legs",
                demoURL: nil, imageURL: image, motionURL: motion, instructions: "Form notes"
            )
        }
        let exercises = [
            fixture(id: "e1e6dcb3-407b-4e95-91c0-b79730a288f2", name: "Belt Squat",
                    image: anatomyRoot + "belt-squat.webp", motion: motionRoot + "2026-10-04/belt-squat.mp4"),
            fixture(id: "a8ea6382-5f23-4ce3-83e6-5e6e808f2a50", name: "45° Degree Glute Drive Machine",
                    image: anatomyRoot + "45-degree-glute-drive-machine.webp", motion: motionRoot + "2026-10-05/45-degree-glute-hip-drive.mp4"),
            fixture(id: "71ef23f3-1e66-43c2-854d-78ccddb72dd5", name: "Machine Chest Press",
                    image: anatomyRoot + "machine-chest-press.webp",
                    motion: origin + "/storage/v1/object/public/exercise-images/approved/2026-11-21/motion-webp/machine-chest-press.webp"),
        ]
        for entry in exercises {
            let media = ExerciseMedia.preview(for: Exercise(code: "A", name: entry.name), approvedExercises: exercises)
            let url = try XCTUnwrap(media.imageURL)
            XCTAssertEqual(media.primaryStaticArtwork, .catalogIllustration(url))
            XCTAssertTrue(media.hasAnatomyArtwork)
            XCTAssertFalse(media.cropsThumbnailToPhotoPanels)
            if entry.motionURL?.hasSuffix(".mp4") == true {
                XCTAssertNil(media.motionURL)
                XCTAssertEqual(media.fallbackDemoURL?.absoluteString, entry.motionURL)
            } else {
                XCTAssertEqual(media.motionURL?.absoluteString, entry.motionURL)
                XCTAssertEqual(media.anatomyAssetName, "ExerciseAnatomy-37-machine-chest-press")
            }
        }

        let untrusted = fixture(id: "71ef23f3-1e66-43c2-854d-78ccddb72dd5", name: "Machine Chest Press",
                                image: "https://other.supabase.co/storage/v1/object/public/exercise-images/anatomy/2026-11-21/machine.webp",
                                motion: "https://other.supabase.co/storage/v1/object/public/exercise-videos/generated/2026-11-21/machine.mp4")
        let rejected = ExerciseMedia.preview(for: Exercise(code: "A", name: untrusted.name), approvedExercises: [untrusted])
        XCTAssertEqual(rejected.primaryStaticArtwork, .illustration("ExerciseAnatomy-37-machine-chest-press"))
        XCTAssertEqual(rejected.fallbackDemoURL?.host, "www.youtube.com")
        XCTAssertNil(ExerciseMediaURL.approvedCatalogAnatomyURL(URL(string: anatomyRoot + "belt-squat.webp?token=unexpected")))
    }
}
