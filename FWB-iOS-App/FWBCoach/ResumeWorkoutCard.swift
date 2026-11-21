import SwiftUI

private struct ActiveWorkoutSessionStoreKey: EnvironmentKey {
    static let defaultValue: ActiveWorkoutSessionStore? = nil
}

extension EnvironmentValues {
    var activeWorkoutSessionStore: ActiveWorkoutSessionStore? {
        get { self[ActiveWorkoutSessionStoreKey.self] }
        set { self[ActiveWorkoutSessionStoreKey.self] = newValue }
    }
}

/// Both tabs link to the same account-scoped active session.
struct ResumeWorkoutCard: View {
    @Environment(\.activeWorkoutSessionStore) private var store
    var compact = false

    var body: some View {
        if let store { ActiveWorkoutResumeCard(store: store, compact: compact) }
    }
}

private struct ActiveWorkoutResumeCard: View {
    @Environment(\.openClientWorkout) private var openClientWorkout
    @ObservedObject var store: ActiveWorkoutSessionStore
    let compact: Bool

    var body: some View {
        Group {
            if let session = store.session {
                if compact {
                    resumeAction(session: session) {
                        HStack(spacing: 10) {
                            Image(systemName: "play.fill")
                                .foregroundStyle(Color.fwbLime)
                                .frame(width: 36, height: 36)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Resume Workout")
                                    .font(FWBFont.subheadline.weight(.bold))
                                    .foregroundStyle(Color.fwbWarmWhite)
                                Text(session.workout.title.fwbWorkoutDisplayTitle)
                                    .font(FWBFont.caption)
                                    .foregroundStyle(Color.fwbMuted)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "arrow.right")
                                .foregroundStyle(Color.fwbLime)
                        }
                        .frame(minHeight: 44)
                        .padding(10)
                        .background(Color.fwbCard, in: RoundedRectangle(cornerRadius: FWBLayout.cardRadius))
                        .overlay {
                            RoundedRectangle(cornerRadius: FWBLayout.cardRadius)
                                .strokeBorder(Color.fwbLine, lineWidth: 1)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("workout.resume")
                    if let message = store.storageError {
                        Text(message).font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("WORKOUT IN PROGRESS")
                            .font(FWBFont.caption.weight(.bold))
                            .foregroundStyle(Color.fwbLime)
                        Text(session.workout.title.fwbWorkoutDisplayTitle)
                            .font(FWBFont.title3.weight(.bold))
                            .foregroundStyle(Color.fwbWarmWhite)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("Pick up where you left off.")
                            .font(FWBFont.subheadline)
                            .foregroundStyle(Color.fwbMuted)
                        resumeAction(session: session) {
                            Label("Resume Workout", systemImage: "play.fill")
                        }
                        .buttonStyle(FWBPrimaryButtonStyle())
                        .accessibilityIdentifier("workout.resume")
                        if let message = store.storageError {
                            Text(message).font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)
                        }
                    }
                    .fwbCard(backgroundOpacity: 0.5)
                }
            }
        }
    }

    @ViewBuilder
    private func resumeAction<Label: View>(
        session: ActiveWorkoutSession,
        @ViewBuilder label: () -> Label
    ) -> some View {
        if let openClientWorkout {
            Button(action: { openClientWorkout(.resume(session)) }, label: label)
        } else {
            NavigationLink(value: session, label: label)
        }
    }
}
