import SwiftUI

enum AppAppearanceMode: String, CaseIterable, Identifiable {
    case light
    case dark
    case system

    var id: String { rawValue }

    var title: String {
        switch self {
        case .light: "Light"
        case .dark: "Dark"
        case .system: "System"
        }
    }

    var icon: String {
        switch self {
        case .light: "sun.max.fill"
        case .dark: "moon.fill"
        case .system: "iphone"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .light: .light
        case .dark: .dark
        case .system: nil
        }
    }
}

enum AppAppearancePreference {
    static let modeKey = "appAppearanceMode"
    static let defaultMode = AppAppearanceMode.dark

    static func mode(for storedValue: String) -> AppAppearanceMode {
        AppAppearanceMode(rawValue: storedValue) ?? defaultMode
    }
}

enum AppTextSize: String, CaseIterable, Identifiable {
    // Keep the stored value for anyone who already selected Default.
    case standard = "device"
    case small
    case large
    case extraLarge

    static let preferenceKey = "appTextSize"
    var id: String { rawValue }

    var title: String {
        switch self {
        case .standard: "Default"
        case .small: "Small"
        case .large: "Large"
        case .extraLarge: "Extra Large"
        }
    }

    var dynamicTypeSize: DynamicTypeSize {
        switch self {
        case .standard: .large
        case .small: .medium
        case .large: .xLarge
        case .extraLarge: .accessibility1
        }
    }
}

struct AppTextSizeModifier: ViewModifier {
    @AppStorage(AppTextSize.preferenceKey) private var storedSize = AppTextSize.standard

    func body(content: Content) -> some View {
        content.dynamicTypeSize(storedSize.dynamicTypeSize)
    }
}

struct AppearanceSettingsView: View {
    @AppStorage(AppAppearancePreference.modeKey) private var storedMode = AppAppearancePreference.defaultMode.rawValue
    @AppStorage(AppTextSize.preferenceKey) private var textSize = AppTextSize.standard
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var selectedMode: Binding<AppAppearanceMode> {
        Binding(
            get: { AppAppearancePreference.mode(for: storedMode) },
            set: { storedMode = $0.rawValue }
        )
    }

    var body: some View {
        ZStack {
            Color.fwbBackground.ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    SectionHeading(kicker: "DISPLAY", title: "Appearance")

                    FWBRule()
                    VStack(alignment: .leading, spacing: 16) {
                        Label("COLOR MODE", systemImage: "circle.lefthalf.filled")
                            .font(FWBFont.footnote.bold())
                            .tracking(1)
                            .foregroundStyle(Color.fwbLime)

                        Text("Choose how \(FWBBrand.productName) looks")
                            .font(FWBFont.title3.weight(.black))
                            .foregroundStyle(Color.fwbHeading)

                        if dynamicTypeSize.isAccessibilitySize {
                            colorModePicker.pickerStyle(.menu)
                        } else {
                            colorModePicker.pickerStyle(.segmented)
                        }

                        FWBRule()

                        Text(statusText)
                            .font(FWBFont.footnote)
                            .foregroundStyle(Color.fwbMuted)
                    }

                    FWBRule()
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Text Size")
                            .font(FWBFont.title3.weight(.bold))
                            .foregroundStyle(Color.fwbHeading)
                            .accessibilityAddTraits(.isHeader)

                        Picker("Text Size", selection: $textSize) {
                            ForEach(AppTextSize.allCases) { size in
                                Text(size.title).tag(size)
                            }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                        .accessibilityIdentifier("appearance.textSize")

                        Text("Default uses GRUNTR’s standard text size.")
                            .font(FWBFont.footnote)
                            .foregroundStyle(Color.fwbMuted)
                    }
                }
                .padding(FWBLayout.pagePadding)
            }
            .observesClientTabDockScroll()
        }
        .fwbInlinePageTitle(Text("Appearance & Tabs"))
        .toolbarBackground(Color.fwbBackground, for: .navigationBar)
    }

    private var colorModePicker: some View {
        Picker("Color mode", selection: selectedMode) {
            ForEach(AppAppearanceMode.allCases) { mode in
                Label(mode.title, systemImage: mode.icon).tag(mode)
            }
        }
        .accessibilityIdentifier("appearance.mode")
    }

    private var statusText: String {
        switch selectedMode.wrappedValue {
        case .light: "Light mode is on."
        case .dark: "Dark mode is on."
        case .system: "Following your device’s \(colorScheme == .light ? "Light" : "Dark") appearance."
        }
    }
}
