import SwiftUI
import UIKit

enum FWBBrand {
    static let productName = "GRUNTR"
    static let promise = "Lift hard. Grunt harder."
}

extension String {
    /// Storage titles keep their original identifiers; presentation removes only
    /// the generated wrapper and a validated trailing UUID.
    var fwbWorkoutDisplayTitle: String {
        let title = trimmingCharacters(in: .whitespacesAndNewlines)
        if title.lowercased().hasPrefix("copy of ") {
            var source = String(title.dropFirst("Copy of ".count))
            // Older copies used an eight-digit ID, only in this known format.
            if let suffix = source.range(of: " · [0-9a-fA-F]{8}$", options: .regularExpression) {
                source = String(source[..<suffix.lowerBound])
            }
            return "Copy of " + source.fwbWorkoutDisplayTitle
        }
        var parts = title.components(separatedBy: "·").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        if parts.count > 1, let last = parts.last, UUID(uuidString: last) != nil {
            parts.removeLast()
        }
        if parts.count > 1, parts.first?.caseInsensitiveCompare("Custom workout") == .orderedSame {
            parts.removeFirst()
        }
        let display = parts.joined(separator: " · ")
        return display.isEmpty ? title : display
    }

    /// Capitalizes the first letter of each displayed word without lowercasing
    /// the rest of the word, so exercise acronyms such as RDL and TRX survive.
    var fwbTitleCased: String {
        var result = ""
        var shouldCapitalize = true

        for character in self {
            let scalars = character.unicodeScalars
            let isLetter = scalars.contains { CharacterSet.letters.contains($0) }
            let isNumber = scalars.contains { CharacterSet.decimalDigits.contains($0) }

            if shouldCapitalize && isLetter {
                result.append(contentsOf: String(character).uppercased())
            } else {
                result.append(character)
            }

            if isLetter || isNumber {
                shouldCapitalize = false
            } else if character == "'" || character == "’" {
                shouldCapitalize = false
            } else {
                shouldCapitalize = true
            }
        }

        return result
    }
}

/// Semantic foregrounds and control outlines with contrast in both appearances.
enum FWBContrastPalette {
    struct Adaptive {
        let light: UInt32
        let dark: UInt32
    }

    static let attention = Adaptive(light: 0x145989, dark: 0x80CCFF)
    static let warmUp = Adaptive(light: 0x743900, dark: 0xFFAD59)
    static let drop = Adaptive(light: 0x006171, dark: 0x66DBEF)
    static let timed = Adaptive(light: 0x66319B, dark: 0xCFADFF)
    static let danger = Adaptive(light: 0x911922, dark: 0xFF8583)
    static let success = Adaptive(light: 0x434343, dark: 0x75DEAA)
    static let inputBorder = Adaptive(light: 0x777974, dark: 0x83878F)
    static let headingHighlight = Adaptive(light: 0xD8D7D2, dark: 0x444951)
    static let goldText = Adaptive(light: 0x72500B, dark: 0xFFDB38)
}

private extension Color {
    static func fwbAdaptive(_ palette: FWBContrastPalette.Adaptive) -> Color {
        Color(UIColor { traits in
            let rgb = traits.userInterfaceStyle == .dark ? palette.dark : palette.light
            return UIColor(red: CGFloat((rgb >> 16) & 255) / 255,
                           green: CGFloat((rgb >> 8) & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        })
    }
}

extension Color {
    // Canonical cross-platform brand roles. Values live in Assets.xcassets so
    // launch, SwiftUI, UIKit, widgets, and future extensions share one source.
    static let fwbBrandPrimary = Color("BrandPrimary")
    static let fwbBrandPrimaryInk = Color("BrandPrimaryInk")
    static let fwbInk = Color("Ink")
    static let fwbInkDeep = Color("InkDeep")
    static let fwbCanvas = Color("Canvas")
    static let fwbSurfaceSoft = Color("SurfaceSoft")
    static let fwbSurfaceRaised = Color("Surface")
    static let fwbSurfaceHighlight = Color("SurfaceHighlight")
    static let fwbTextMuted = Color("TextMuted")
    static let fwbBorder = Color("Border")
    static let fwbFocus = Color("Focus")
    static let fwbSecondaryAccent = Color("SecondaryAccent")
    static let fwbWarmAccent = Color("WarmAccent")

    static let fwbAccentFill = Color("ActionFill")
    static let fwbActionTint = Color("AccentColor")
    private static let lightControlIcon = UIColor(white: 77 / 255, alpha: 1)
    static let fwbLightControlIcon = Color(uiColor: lightControlIcon)
    static let fwbActionSurfaceIcon = Color(uiColor: UIColor { traits in
        guard traits.userInterfaceStyle == .dark else { return lightControlIcon }
        return (UIColor(named: "AccentColor") ?? .systemYellow).resolvedColor(with: traits)
    })
    static let fwbActionSurface = fwbNeutralLightSurface(darkTint: "AccentColor", opacity: 0.12)

    static func fwbFocusSurface(opacity: CGFloat) -> Color {
        fwbNeutralLightSurface(darkTint: "Focus", opacity: opacity)
    }

    private static func fwbNeutralLightSurface(darkTint: String, opacity: CGFloat) -> Color {
        Color(uiColor: UIColor { traits in
            if traits.userInterfaceStyle == .dark {
                return (UIColor(named: darkTint) ?? .systemBlue)
                    .resolvedColor(with: traits)
                    .withAlphaComponent(opacity)
            }
            return (UIColor(named: "SurfaceSoft") ?? .secondarySystemBackground).resolvedColor(with: traits)
        })
    }

    static let fwbWorkoutAccent = fwbActionTint
    static let fwbGoldText = fwbAdaptive(FWBContrastPalette.goldText)
    static let fwbLime = fwbFocus
    static let fwbHeading = fwbFocus
    static let fwbRed = fwbAdaptive(FWBContrastPalette.danger)
    static let fwbAttentionText = fwbAdaptive(FWBContrastPalette.attention)
    static let fwbSetWarmUpText = fwbAdaptive(FWBContrastPalette.warmUp)
    static let fwbSetDropText = fwbAdaptive(FWBContrastPalette.drop)
    static let fwbSetTimedText = fwbAdaptive(FWBContrastPalette.timed)
    static let fwbSuccessText = fwbAdaptive(FWBContrastPalette.success)
    static let fwbInputBorder = fwbAdaptive(FWBContrastPalette.inputBorder)
    static let fwbHeadingHighlight = fwbAdaptive(FWBContrastPalette.headingHighlight)
    static let fwbBackground = fwbCanvas
    static let fwbCard = fwbSurfaceRaised
    static let fwbSurface = fwbSurfaceSoft
    static let fwbWarmWhite = fwbInk
    static let fwbMuted = fwbTextMuted
    static let fwbLine = fwbBorder
}

extension Text {
    @ViewBuilder
    func fwbPageTitleHighlight() -> some View {
        if #available(iOS 18.0, *) {
            textRenderer(FWBPageTitleRenderer())
        } else {
            underline(color: .fwbHeadingHighlight)
        }
    }
}

extension View {
    func fwbInlinePageTitle(_ title: Text) -> some View {
        navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    title
                        .fwbPageTitleHighlight()
                        .font(FWBFont.headline.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .accessibilityAddTraits(.isHeader)
                }
            }
    }
}

@available(iOS 18.0, *)
private struct FWBPageTitleRenderer: TextRenderer {
    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for line in layout {
            let bounds = line.typographicBounds
            let height = bounds.ascent + bounds.descent
            let marker = CGRect(
                x: bounds.origin.x,
                y: bounds.origin.y - height * 0.12,
                width: bounds.width,
                height: height * 0.26
            )
            context.fill(Path(marker), with: .color(.fwbHeadingHighlight))
            context.draw(line)
        }
    }
}

struct FWBMark: View {
    var size: CGFloat = 72
    var assetName = "BrandMark"

    var body: some View {
        Image(assetName)
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.22))
            .accessibilityLabel(FWBBrand.productName)
    }
}

struct FasciaBackground: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var currentImageIndex = 0
    @State private var nextImageIndex = 1
    @State private var isFading = false

    private static let images = [
        "FasciaLogin", "FasciaLoginCurl", "FasciaLoginSide", "FasciaLoginShoulderPress",
        "FasciaLoginBack", "FasciaLoginRunning", "FasciaLoginLegs",
        "FasciaLoginSquat", "FasciaLoginQuads", "FasciaLoginMartialArts",
        "FasciaLoginGlutes", "FasciaLoginLunge", "FasciaLoginCalves"
    ]

    private var shouldAnimate: Bool { scenePhase == .active && !reduceMotion }

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color.fwbBackground
                fasciaImage(Self.images[currentImageIndex], size: geometry.size)
                    .opacity(isFading ? 0 : 0.15)
                fasciaImage(Self.images[nextImageIndex], size: geometry.size)
                    .opacity(isFading ? 0.15 : 0)
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
        .task(id: shouldAnimate) {
            if isFading { finishFade() }
            guard shouldAnimate else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(8)) }
                catch { break }
                withAnimation(.easeInOut(duration: 2.5)) {
                    isFading = true
                }
                do { try await Task.sleep(for: .seconds(2.5)) }
                catch { break }
                finishFade()
            }
        }
    }

    private func fasciaImage(_ name: String, size: CGSize) -> some View {
        Image(name)
            .resizable()
            .scaledToFill()
            .frame(width: size.width, height: size.height)
            .scaleEffect(1.35)
            .clipped()
    }

    private func finishFade() {
        withTransaction(Transaction(animation: nil)) {
            currentImageIndex = nextImageIndex
            nextImageIndex = (nextImageIndex + 1) % Self.images.count
            isFading = false
        }
    }
}

struct FWBRule: View {
    var color: Color = .fwbLine

    var body: some View {
        Rectangle()
            .fill(color)
            .frame(height: 1)
            .accessibilityHidden(true)
    }
}

enum FWBLayout {
    static let cardRadius: CGFloat = 18
    static let controlRadius: CGFloat = 12
    static let pagePadding: CGFloat = 16
}

@MainActor
struct ClientDuoLayout: DynamicProperty {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var measurement = DuoMeasurement(width: 0, fold: nil)

    var measuredWidth: CGFloat { measurement.width }
    private var fold: DuoMeasurement.Fold? { measurement.fold }

    // Keep the existing fixed-to-fold columns for browsing surfaces.
    var columnSpacing: CGFloat { fold.map { max(44, $0.frame.width + 32) } ?? 24 }

    var leadingColumnWidth: CGFloat? {
        guard let fold, measuredWidth >= 700 else { return nil }
        let width = fold.frame.midX - columnSpacing / 2
        guard width >= 260, measuredWidth - width - columnSpacing >= 260 else { return nil }
        return width
    }

    // Give the trailing pane more room when the display is open. In a book
    // pose, place the editor outside the system's reserved area.
    func expandedColumns(leadingFraction: CGFloat) -> (leadingWidth: CGFloat, spacing: CGFloat)? {
        guard let fold, measuredWidth >= 700 else { return nil }
        let preferredWidth = (measuredWidth * leadingFraction).rounded(.down)
        let spacing: CGFloat = 12
        guard fold.isActive else { return (preferredWidth, spacing) }
        let leadingWidth = min(preferredWidth, fold.frame.minX)
        return (leadingWidth, max(spacing, fold.frame.maxX - leadingWidth))
    }

    static func fold(in geometry: GeometryProxy) -> CGRect? {
        Self.division(in: geometry)?.frame
    }

    static func activeDivision(in geometry: GeometryProxy) -> CGRect? {
        guard let division = Self.division(in: geometry), division.isActive else { return nil }
        return division.frame
    }

    private static func division(in geometry: GeometryProxy) -> DuoMeasurement.Fold? {
        if #available(iOS 27.1, *),
           let region = geometry.reservedRegions(kind: .division, options: .includeInactive).first {
            return .init(frame: region.frame, isActive: region.isActive)
        }
        return nil
    }

    var showsColumns: Bool {
        !dynamicTypeSize.isAccessibilitySize && showsLoggerColumns
    }

    var showsLoggerColumns: Bool {
        if UIDevice.current.userInterfaceIdiom == .pad {
            return measuredWidth >= 700 && !dynamicTypeSize.isAccessibilitySize
        }
        return horizontalSizeClass == .regular
    }

    var showsExpandedColumns: Bool {
        guard showsColumns else { return false }
        guard let fold else { return true }
        guard measuredWidth >= 700 else { return false }
        guard fold.isActive else { return true }
        return fold.frame.height > fold.frame.width
            && fold.frame.minX >= 210 && measuredWidth - fold.frame.maxX >= 260
    }

    func measuring<Content: View>(_ content: Content) -> some View {
        content.onGeometryChange(for: DuoMeasurement.self) { geometry in
            DuoMeasurement(width: geometry.size.width, fold: Self.division(in: geometry))
        } action: { updated in
            measurement = updated
        }
    }
}

private struct DuoMeasurement: Equatable {
    struct Fold: Equatable {
        let frame: CGRect
        let isActive: Bool
    }

    let width: CGFloat
    let fold: Fold?
}

struct FWBCardModifier: ViewModifier {
    var backgroundOpacity: Double = 1

    func body(content: Content) -> some View {
        content
            .padding(16)
            .fwbCardSurface(opacity: backgroundOpacity)
            .shadow(color: .black.opacity(0.025), radius: 10, y: 4)
    }
}

struct FWBPrimaryButtonStyle: ButtonStyle {
    var fill: Color = .fwbAccentFill
    var ink: Color = .fwbBrandPrimaryInk
    var expands = true
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.clientMotionDisabled) private var clientMotionDisabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(FWBFont.headline.weight(.bold))
            .foregroundStyle(ink)
            .frame(maxWidth: expands ? .infinity : nil)
            .frame(minHeight: expands ? 52 : 44)
            .padding(.horizontal, 16)
            .background(fill, in: RoundedRectangle(cornerRadius: FWBLayout.controlRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: FWBLayout.controlRadius, style: .continuous)
                    .stroke(fill, lineWidth: 1)
            }
            .opacity(isEnabled ? 1 : 0.42)
            .scaleEffect(configuration.isPressed && !reduceMotion && !clientMotionDisabled ? 0.985 : 1)
            .animation(reduceMotion || clientMotionDisabled ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct FWBSecondaryButtonStyle: ButtonStyle {
    var accent: Color = .fwbLime
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.clientMotionDisabled) private var clientMotionDisabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(FWBFont.headline.weight(.bold))
            .foregroundStyle(accent)
            .frame(maxWidth: .infinity)
            .frame(minHeight: 50)
            .padding(.horizontal, 16)
            .background(Color.fwbCard, in: RoundedRectangle(cornerRadius: FWBLayout.controlRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: FWBLayout.controlRadius, style: .continuous)
                    .stroke(accent, lineWidth: 1)
            }
            .opacity(isEnabled ? 1 : 0.42)
            .scaleEffect(configuration.isPressed && !reduceMotion && !clientMotionDisabled ? 0.985 : 1)
            .animation(reduceMotion || clientMotionDisabled ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct FWBDestructiveButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.clientMotionDisabled) private var clientMotionDisabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(FWBFont.headline.weight(.bold))
            .foregroundStyle(Color.fwbRed)
            .frame(maxWidth: .infinity)
            .frame(minHeight: 50)
            .padding(.horizontal, 16)
            .background(Color.fwbCard, in: RoundedRectangle(cornerRadius: FWBLayout.controlRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: FWBLayout.controlRadius, style: .continuous)
                    .stroke(Color.fwbRed.opacity(0.75), lineWidth: 1)
            }
            .opacity(isEnabled ? 1 : 0.42)
            .scaleEffect(configuration.isPressed && !reduceMotion && !clientMotionDisabled ? 0.985 : 1)
            .animation(reduceMotion || clientMotionDisabled ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct FWBTextFieldStyle: TextFieldStyle {
    func _body(configuration: TextField<Self._Label>) -> some View {
        configuration
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(minHeight: 52)
            .background(Color.fwbSurface, in: RoundedRectangle(cornerRadius: FWBLayout.controlRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: FWBLayout.controlRadius, style: .continuous)
                    .stroke(Color.fwbInputBorder, lineWidth: 1)
            }
    }
}

extension View {
    func fwbCard(backgroundOpacity: Double = 1) -> some View {
        modifier(FWBCardModifier(backgroundOpacity: backgroundOpacity))
    }

    func fwbCardSurface(cornerRadius: CGFloat = FWBLayout.cardRadius, opacity: Double = 1) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let gradient = LinearGradient(
            colors: [Color.fwbSurfaceHighlight, Color.fwbCard],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        return background(gradient.opacity(opacity), in: shape)
            .overlay { shape.strokeBorder(Color.fwbLine).allowsHitTesting(false) }
    }
}

struct FWBLoadingState: View {
    let title: String
    var message: String = FWBBrand.promise

    var body: some View {
        VStack(spacing: 14) {
            ProgressView()
                .controlSize(.large)
                .tint(Color.fwbActionTint)
                .accessibilityHidden(true)
            Text(title)
                .font(FWBFont.title3.weight(.bold))
                .foregroundStyle(Color.fwbInk)
                .multilineTextAlignment(.center)
            Text(message)
                .font(FWBFont.subheadline)
                .foregroundStyle(Color.fwbTextMuted)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title). \(message)")
    }
}

struct FWBBrandPromise: View {
    var markAssetName = "BrandMark"

    var body: some View {
        HStack(spacing: 10) {
            FWBMark(size: 34, assetName: markAssetName)
            VStack(alignment: .leading, spacing: 2) {
                Text(FWBBrand.productName)
                    .font(FWBFont.footnote.weight(.bold))
                    .foregroundStyle(Color.fwbInk)
                Text(FWBBrand.promise)
                    .font(FWBFont.caption)
                    .foregroundStyle(Color.fwbTextMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The web app's Inter family, using the same compact size hierarchy while
/// retaining the user's Dynamic Type preference.
enum FWBFont {
    static func sized(_ size: CGFloat, relativeTo style: Font.TextStyle = .body) -> Font {
        .custom("Inter-Regular", size: size, relativeTo: style)
    }
    static let largeTitle = sized(30, relativeTo: .largeTitle)
    static let title = sized(28, relativeTo: .title)
    static let title2 = sized(24, relativeTo: .title2)
    static let title3 = sized(20, relativeTo: .title3)
    static let headline = sized(17, relativeTo: .headline)
    static let body = sized(16)
    static let callout = sized(16, relativeTo: .callout)
    static let subheadline = sized(14, relativeTo: .subheadline)
    static let footnote = sized(13, relativeTo: .footnote)
    static let caption = sized(12, relativeTo: .caption)
    static let caption2 = sized(11, relativeTo: .caption2)
}
