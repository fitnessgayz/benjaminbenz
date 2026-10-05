import SwiftUI

/// Navigation home for Community. Social data stays unavailable until the
/// opt-in profile, accepted connections, and leaderboard services are ready.
struct ClientCommunityView: View {
    private enum Section: String, CaseIterable, Identifiable {
        case leaderboard = "Leaderboard"
        case connections = "Connections"
        case challenges = "Challenges"

        var id: String { rawValue }
        var icon: String {
            switch self {
            case .leaderboard: "trophy"
            case .connections: "person.2"
            case .challenges: "flag.checkered"
            }
        }
        var headline: String {
            switch self {
            case .leaderboard: "Celebrate Your Consistency"
            case .connections: "Connect With Your Training Friends"
            case .challenges: "A Little Friendly Competition"
            }
        }
        var detail: String {
            switch self {
            case .leaderboard: "Compare XP, levels, and badges with other clients who choose to join. Weekly rankings give everyone a fresh start."
            case .connections: "Connect by invite code or QR code. Once you both accept, compare achievements and choose which progress to share with each other."
            case .challenges: "Join coach challenges or work toward a goal with your connections. Celebrate milestones together and earn bonus XP."
            }
        }
    }

    let clientEmail: String
    @State private var section: Section = .leaderboard
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 14) {
                    Image("NavCommunity")
                        .renderingMode(.template)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 32, height: 32)
                        .foregroundStyle(Color.fwbLime)
                        .frame(width: 60, height: 60)
                        .background(Color.fwbLime.opacity(0.1), in: RoundedRectangle(cornerRadius: 18))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Better Together")
                            .font(FWBFont.title2.weight(.bold))
                            .foregroundStyle(Color.fwbHeading)
                        Text("Your community. Your connections. Your wins.")
                            .font(FWBFont.subheadline)
                            .foregroundStyle(Color.fwbMuted)
                    }
                }

                NavigationLink {
                    ClientBadgesView(clientEmail: clientEmail)
                } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "medal")
                            .font(.system(size: 26, weight: .semibold))
                            .foregroundStyle(Color.fwbLime)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Your XP & Badges")
                                .font(FWBFont.headline)
                                .foregroundStyle(Color.fwbWarmWhite)
                            Text("View your level and earned achievements.")
                                .font(FWBFont.footnote)
                                .foregroundStyle(Color.fwbMuted)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .foregroundStyle(Color.fwbLime)
                            .accessibilityHidden(true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fwbCard()
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("community.achievements")

                sectionPicker

                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        Image(systemName: section.icon)
                            .font(.system(size: 30, weight: .medium))
                            .foregroundStyle(Color.fwbLime)
                            .accessibilityHidden(true)
                        Spacer()
                        Text("Coming Soon")
                            .font(FWBFont.caption.weight(.semibold))
                            .foregroundStyle(Color.fwbMuted)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Color.fwbSurfaceSoft, in: Capsule())
                    }
                    Text(section.headline)
                        .font(FWBFont.title3.weight(.bold))
                        .foregroundStyle(Color.fwbHeading)
                    Text(section.detail)
                        .font(FWBFont.subheadline)
                        .foregroundStyle(Color.fwbMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .fwbCard()
                .accessibilityIdentifier("community.sectionContent")

                Label("Only XP, levels, and badges are shown in rankings. Progress comparisons require an accepted connection and your permission.", systemImage: "lock.shield")
                    .font(FWBFont.footnote)
                    .foregroundStyle(Color.fwbMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
        }
        .background(Color.fwbBackground.ignoresSafeArea())
        .foregroundStyle(Color.fwbWarmWhite)
        .navigationTitle("Community")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Color.fwbBackground, for: .navigationBar)
    }

    private var sectionPicker: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 6))
            : AnyLayout(HStackLayout(spacing: 4))
        return layout {
            ForEach(Section.allCases) { item in
                Button { section = item } label: {
                    Text(item.rawValue)
                        .font(FWBFont.footnote.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .foregroundStyle(section == item ? Color.fwbBrandPrimaryInk : Color.fwbMuted)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(section == item ? Color.fwbAccentFill : Color.clear, in: RoundedRectangle(cornerRadius: 12))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(section == item ? .isSelected : [])
                .accessibilityIdentifier("community.\(item.rawValue.lowercased())")
            }
        }
        .padding(4)
        .background(Color.fwbCard, in: RoundedRectangle(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(Color.fwbLine, lineWidth: 1) }
    }
}
