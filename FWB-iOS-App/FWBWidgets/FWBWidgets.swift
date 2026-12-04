import ActivityKit
import SwiftUI
import WidgetKit

private enum FWBWidgetTheme {
    static let primary = Color(red: 1, green: 214 / 255, blue: 0)
    static let deepInk = Color(red: 8 / 255, green: 10 / 255, blue: 8 / 255)
}

private struct FWBWidgetBrandMark: View {
    let size: CGFloat

    var body: some View {
        Image("WidgetBrandMark")
            .renderingMode(.original)
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.22))
            .accessibilityHidden(true)
    }
}

@main
struct FWBWidgetBundle: WidgetBundle {
    var body: some Widget {
        FWBTodayWorkoutWidget()
        FWBRestTimerLiveActivity()
        FWBWorkoutLogLiveActivity()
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
                    FWBWidgetBrandMark(size: 20)
                    Text("GRUNTR").fontWeight(.black)
                    Spacer()
                }
                Spacer(minLength: 0)
                Text(entry.workoutTitle == nil ? "Your next workout" : "Today’s workout")
                    .font(.caption).foregroundStyle(.white.opacity(0.72))
                Text(entry.workoutTitle ?? "Open GRUNTR")
                    .font(.headline).lineLimit(3).privacySensitive(entry.workoutTitle != nil)
                if !entry.isEnabled {
                    Text("Choose what to show in Settings.").font(.caption2).foregroundStyle(.white.opacity(0.72))
                }
            }
            .foregroundStyle(.white)
            .containerBackground(FWBWidgetTheme.deepInk, for: .widget)
            .widgetURL(FWBSystemRoute.workouts.url)
        }
        .configurationDisplayName("GRUNTR workout")
        .description("Open your workouts or show today’s assigned workout after enabling it in GRUNTR Settings.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct FWBRestTimerLiveActivity: Widget {
    var body: some WidgetConfiguration {
        if #available(iOS 18.0, *) {
            return configuration.supplementalActivityFamilies([.small])
        }
        return configuration
    }

    private var configuration: some WidgetConfiguration {
        ActivityConfiguration(for: FWBRestActivityAttributes.self) { context in
            if #available(iOS 18.0, *) {
                AdaptiveRestTimerActivity(context: context)
            } else {
                RestTimerLockScreenActivity(context: context)
            }
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label {
                        Text("GRUNTR")
                    } icon: {
                        FWBWidgetBrandMark(size: 18)
                    }
                    .font(.headline)
                    .foregroundStyle(FWBWidgetTheme.primary)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    RestTimerActivityCountdown(context: context).font(.title2.bold()).monospacedDigit().foregroundStyle(FWBWidgetTheme.primary)
                        .frame(maxWidth: 110, alignment: .trailing)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack {
                        Text(restTimerActivityStatus(context)).font(.headline)
                        Spacer()
                        Link("Open workout", destination: FWBSystemRoute.workouts.url)
                            .foregroundStyle(FWBWidgetTheme.primary)
                    }.padding(.top, 6)
                }
            } compactLeading: {
                Image(systemName: context.state.phase == .paused ? "pause.fill" : "timer").foregroundStyle(FWBWidgetTheme.primary)
            } compactTrailing: {
                RestTimerActivityCountdown(context: context).monospacedDigit().font(.caption).frame(width: 48).foregroundStyle(FWBWidgetTheme.primary)
            } minimal: {
                Image(systemName: context.state.phase == .paused ? "pause.fill" : "timer").foregroundStyle(FWBWidgetTheme.primary)
            }
            .widgetURL(FWBSystemRoute.workouts.url)
            .keylineTint(FWBWidgetTheme.primary)
        }
    }

}

private func restTimerActivityStatus(_ context: ActivityViewContext<FWBRestActivityAttributes>) -> String {
    if context.state.phase == .complete || (context.isStale && context.state.phase == .running) { return "Rest complete" }
    if context.isStale { return "Open GRUNTR to resume" }
    return context.state.phase == .paused ? "Rest paused" : "Rest timer"
}

private struct RestTimerActivityCountdown: View {
    let context: ActivityViewContext<FWBRestActivityAttributes>

    var body: some View {
        if context.state.phase == .running, let end = context.state.deadline, end > context.state.updatedAt {
            Text(timerInterval: context.state.updatedAt...end, countsDown: true, showsHours: false)
        } else if context.state.phase == .paused {
            Text(String(format: "%02d:%02d", context.state.pausedRemaining / 60, context.state.pausedRemaining % 60))
        } else {
            Text("00:00")
        }
    }
}

@available(iOS 18.0, *)
private struct AdaptiveRestTimerActivity: View {
    @Environment(\.activityFamily) private var family
    let context: ActivityViewContext<FWBRestActivityAttributes>

    var body: some View {
        if family == .small {
            HStack(spacing: 8) {
                Label {
                    Text(restTimerActivityStatus(context))
                        .lineLimit(2)
                } icon: {
                    Image(systemName: context.state.phase == .paused ? "pause.fill" : "timer")
                }
                .labelStyle(.titleAndIcon)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)

                Spacer(minLength: 0)
                RestTimerActivityCountdown(context: context)
                    .font(.system(size: 36, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(FWBWidgetTheme.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                    .multilineTextAlignment(.trailing)
                    .layoutPriority(1)
            }
            .padding(.horizontal, 8)
            .widgetURL(FWBSystemRoute.workouts.url)
        } else {
            RestTimerLockScreenActivity(context: context)
        }
    }
}

private struct RestTimerLockScreenActivity: View {
    let context: ActivityViewContext<FWBRestActivityAttributes>

    var body: some View {
        HStack(spacing: 16) {
            FWBWidgetBrandMark(size: 38)
            VStack(alignment: .leading, spacing: 4) {
                Text("GRUNTR • \(restTimerActivityStatus(context))").font(.headline)
                if let exerciseName = context.state.exerciseName {
                    Text(exerciseName).font(.caption).lineLimit(1).privacySensitive()
                } else {
                    Text("Tap to open your workout").font(.caption).foregroundStyle(.white.opacity(0.7))
                }
            }
            Spacer(minLength: 8)
            RestTimerActivityCountdown(context: context)
                .font(.system(.title, design: .rounded, weight: .bold))
                .monospacedDigit().foregroundStyle(FWBWidgetTheme.primary)
                .frame(maxWidth: 115, alignment: .trailing)
        }
        .padding(18)
        .activityBackgroundTint(FWBWidgetTheme.deepInk)
        .activitySystemActionForegroundColor(.white)
        .foregroundStyle(.white)
        .widgetURL(FWBSystemRoute.workouts.url)
    }
}

struct FWBWorkoutLogLiveActivity: Widget {
    private let gold = Color(red: 1, green: 212 / 255, blue: 0)

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: FWBWorkoutLogActivityAttributes.self) { context in
            HStack(spacing: 12) {
                FWBWidgetBrandMark(size: 36)
                    .frame(width: 44, height: 44)
                    .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
                summary(context)
                Spacer(minLength: 4)
                VStack(spacing: 4) {
                    Image(systemName: "arrow.up.right").font(.headline)
                    Text("Open workout").font(.caption2).multilineTextAlignment(.center)
                }
                .foregroundStyle(gold)
            }
            .padding(16)
            .foregroundStyle(.white)
            .activityBackgroundTint(FWBWidgetTheme.deepInk)
            .activitySystemActionForegroundColor(.white)
            .widgetURL(destination(context.attributes.sessionID))
            .accessibilityHint("Opens the active workout in GRUNTR")
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label {
                        Text("GRUNTR")
                    } icon: {
                        FWBWidgetBrandMark(size: 18)
                    }
                    .foregroundStyle(gold)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack {
                        summary(context)
                        Spacer(minLength: 4)
                        Link("Open workout", destination: destination(context.attributes.sessionID))
                            .foregroundStyle(gold)
                    }
                }
            } compactLeading: {
                FWBWidgetBrandMark(size: 17)
            } compactTrailing: {
                if !context.isStale, let end = context.state.restingUntil {
                    Text(timerInterval: min(Date(), end)...end, countsDown: true, showsHours: false)
                        .monospacedDigit().frame(maxWidth: 44).foregroundStyle(gold)
                } else {
                    Image(systemName: "arrow.up.right").foregroundStyle(gold)
                }
            } minimal: {
                FWBWidgetBrandMark(size: 17)
            }
            .widgetURL(destination(context.attributes.sessionID))
        }
    }

    private func destination(_ id: UUID) -> URL {
        FWBSystemRoute.resumeWorkout(sessionID: id).url
    }

    private func summary(_ context: ActivityViewContext<FWBWorkoutLogActivityAttributes>) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            if !context.isStale, let set = context.state.set {
                Text(set.exercise).font(.headline).lineLimit(1).privacySensitive()
                Text("Set \(set.number) of \(set.total)").font(.caption).privacySensitive()
                if let load = set.load {
                    Text(load).font(.caption).privacySensitive()
                }
            } else {
                Text("GRUNTR workout").font(.headline)
            }
            if !context.isStale, let end = context.state.restingUntil {
                let start = min(Date(), end)
                Text(timerInterval: start...end, countsDown: true, showsHours: false)
                    .font(.caption.monospacedDigit()).foregroundStyle(gold)
                    .accessibilityLabel("Rest countdown")
            } else if !context.isStale, let seconds = context.state.pausedRestSeconds {
                Text("Rest paused · \(seconds)s").font(.caption).foregroundStyle(gold)
            }
        }
    }
}
