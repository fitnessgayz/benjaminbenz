import ActivityKit
import SwiftUI
import WidgetKit

private enum FWBWidgetTheme {
    static let primary = Color(red: 214 / 255, green: 255 / 255, blue: 53 / 255)
    static let deepInk = Color(red: 8 / 255, green: 10 / 255, blue: 8 / 255)
}

@main
struct FWBWidgetBundle: WidgetBundle {
    var body: some Widget {
        FWBTodayWorkoutWidget()
        FWBRestTimerLiveActivity()
    }
}

struct FWBTodayWorkoutEntry: TimelineEntry {
    let date: Date
    let workoutTitle: String?
    let isEnabled: Bool
}

struct FWBTodayWorkoutProvider: TimelineProvider {
    func placeholder(in context: Context) -> FWBTodayWorkoutEntry {
        FWBTodayWorkoutEntry(date: Date(), workoutTitle: nil, isEnabled: false)
    }

    func getSnapshot(in context: Context, completion: @escaping (FWBTodayWorkoutEntry) -> Void) {
        completion(entry(at: Date()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<FWBTodayWorkoutEntry>) -> Void) {
        let now = Date()
        let midnight = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: now)) ?? now.addingTimeInterval(86_400)
        let expiry = UserDefaults(suiteName: FWBSystemConstants.appGroup)
            .flatMap { $0.data(forKey: FWBSystemConstants.widgetSnapshotKey) }
            .flatMap { try? JSONDecoder().decode(FWBWidgetWorkoutSnapshot.self, from: $0) }
            .map { $0.updatedAt.addingTimeInterval(86_400) }
        let expiresAt = min(midnight, expiry.flatMap { $0 > now ? $0 : nil } ?? midnight)
        let nextRefresh = min(expiresAt, now.addingTimeInterval(3_600))
        // A known future entry removes yesterday's title even if a reload is delayed.
        completion(Timeline(entries: [entry(at: now), entry(at: expiresAt)], policy: .after(nextRefresh)))
    }

    private func entry(at date: Date) -> FWBTodayWorkoutEntry {
        let defaults = UserDefaults(suiteName: FWBSystemConstants.appGroup)
        let enabled = defaults?.bool(forKey: FWBSystemConstants.widgetEnabledKey) == true
        let snapshot = defaults?.data(forKey: FWBSystemConstants.widgetSnapshotKey)
            .flatMap { try? JSONDecoder().decode(FWBWidgetWorkoutSnapshot.self, from: $0) }
        return FWBTodayWorkoutEntry(date: date, workoutTitle: enabled ? snapshot?.titleForToday(now: date) : nil, isEnabled: enabled)
    }
}

struct FWBTodayWorkoutWidget: Widget {
    let kind = FWBSystemConstants.widgetKind

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: FWBTodayWorkoutProvider()) { entry in
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: "dumbbell.fill").foregroundStyle(FWBWidgetTheme.primary)
                    Text("FWB Training").fontWeight(.black)
                    Spacer()
                }
                Spacer(minLength: 0)
                Text(entry.workoutTitle == nil ? "Your next workout" : "Today’s workout")
                    .font(.caption).foregroundStyle(.white.opacity(0.72))
                Text(entry.workoutTitle ?? "Open FWB Training")
                    .font(.headline).lineLimit(3).privacySensitive(entry.workoutTitle != nil)
                if !entry.isEnabled {
                    Text("Choose what to show in Settings.").font(.caption2).foregroundStyle(.white.opacity(0.72))
                }
            }
            .foregroundStyle(.white)
            .containerBackground(FWBWidgetTheme.deepInk, for: .widget)
            .widgetURL(FWBSystemRoute.workouts.url)
        }
        .configurationDisplayName("FWB Training workout")
        .description("Open your workouts or show today’s assigned workout after enabling it in FWB Training Settings.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct FWBRestTimerLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: FWBRestActivityAttributes.self) { context in
            HStack(spacing: 16) {
                Image(systemName: context.state.phase == .paused ? "pause.circle.fill" : "timer")
                    .font(.largeTitle).foregroundStyle(FWBWidgetTheme.primary)
                VStack(alignment: .leading, spacing: 4) {
                    Text("FWB Training • \(status(context))").font(.headline)
                    if let exerciseName = context.state.exerciseName {
                        Text(exerciseName).font(.caption).lineLimit(1).privacySensitive()
                    } else {
                        Text("Tap to open your workout").font(.caption).foregroundStyle(.white.opacity(0.7))
                    }
                }
                Spacer(minLength: 8)
                countdown(context).font(.system(.title, design: .rounded, weight: .bold))
                    .monospacedDigit().foregroundStyle(FWBWidgetTheme.primary)
                    .frame(maxWidth: 115, alignment: .trailing)
            }
            .padding(18)
            .activityBackgroundTint(FWBWidgetTheme.deepInk)
            .activitySystemActionForegroundColor(.white)
            .foregroundStyle(.white)
            .widgetURL(FWBSystemRoute.workouts.url)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("FWB Training", systemImage: "timer").font(.headline).foregroundStyle(FWBWidgetTheme.primary)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    countdown(context).font(.title2.bold()).monospacedDigit().foregroundStyle(FWBWidgetTheme.primary)
                        .frame(maxWidth: 110, alignment: .trailing)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack {
                        Text(status(context)).font(.headline)
                        Spacer()
                        Link("Open workout", destination: FWBSystemRoute.workouts.url)
                            .foregroundStyle(FWBWidgetTheme.primary)
                    }.padding(.top, 6)
                }
            } compactLeading: {
                Image(systemName: context.state.phase == .paused ? "pause.fill" : "timer").foregroundStyle(FWBWidgetTheme.primary)
            } compactTrailing: {
                countdown(context).monospacedDigit().font(.caption).frame(width: 48).foregroundStyle(FWBWidgetTheme.primary)
            } minimal: {
                Image(systemName: context.state.phase == .paused ? "pause.fill" : "timer").foregroundStyle(FWBWidgetTheme.primary)
            }
            .widgetURL(FWBSystemRoute.workouts.url)
            .keylineTint(FWBWidgetTheme.primary)
        }
    }

    private func status(_ context: ActivityViewContext<FWBRestActivityAttributes>) -> String {
        if context.state.phase == .complete || (context.isStale && context.state.phase == .running) { return "Rest complete" }
        if context.isStale { return "Open FWB Training to resume" }
        return context.state.phase == .paused ? "Rest paused" : "Rest timer"
    }

    @ViewBuilder
    private func countdown(_ context: ActivityViewContext<FWBRestActivityAttributes>) -> some View {
        if context.state.phase == .running, let end = context.state.deadline, end > context.state.updatedAt {
            Text(timerInterval: context.state.updatedAt...end, countsDown: true, showsHours: false)
        } else if context.state.phase == .paused {
            Text(String(format: "%02d:%02d", context.state.pausedRemaining / 60, context.state.pausedRemaining % 60))
        } else { Text("00:00") }
    }
}
