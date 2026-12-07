import SwiftUI
import UIKit
import ImageIO
import AVFoundation
import AVKit
import UniformTypeIdentifiers
import WebKit

enum ExerciseMediaURL {
    static func approvedMotionURL(_ value: String?) -> URL? {
        guard let value, let url = URL(string: value.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme?.lowercased() == "https",
              url.host?.lowercased() == AppConfiguration.supabaseURL.host?.lowercased(),
              url.port == nil, url.user == nil, url.password == nil,
              url.query == nil, url.fragment == nil,
              url.path.range(
                  of: #"^/storage/v1/object/public/exercise-images/approved/[0-9]{4}-[0-9]{2}-[0-9]{2}/(?:motion-webp/[a-z0-9][a-z0-9_-]*\.webp|motion-gif/[a-z0-9][a-z0-9_-]*\.gif)$"#,
                  options: .regularExpression
              ) != nil else { return nil }
        return url
    }

    static func approvedCatalogAnatomyURL(_ url: URL?) -> URL? {
        guard let url,
              url.scheme?.lowercased() == "https",
              url.host?.lowercased() == AppConfiguration.supabaseURL.host?.lowercased(),
              url.port == nil, url.user == nil, url.password == nil,
              url.query == nil, url.fragment == nil,
              url.path.range(
                of: #"^/storage/v1/object/public/exercise-images/anatomy/[0-9]{4}-[0-9]{2}-[0-9]{2}/[a-z0-9][a-z0-9-]*\.webp$"#,
                options: .regularExpression
              ) != nil else { return nil }
        return url
    }

    static func thumbnail(for imageURL: URL?) -> URL? {
        guard let imageURL,
              var components = URLComponents(url: imageURL, resolvingAgainstBaseURL: false),
              components.path.contains("/exercise-images/approved/"),
              components.path.contains("/webp-768/"),
              components.path.hasSuffix(".webp") else { return imageURL }
        components.path = components.path.replacingOccurrences(of: "/webp-768/", with: "/webp-480/")
        return components.url ?? imageURL
    }

    static func isBrandedCard(_ imageURL: URL?) -> Bool {
        guard let path = imageURL?.path.lowercased() else { return false }
        guard path.contains("/exercise-images/approved/") else { return false }
        return ["webp", "png", "jpg", "jpeg"].contains(imageURL?.pathExtension.lowercased() ?? "")
    }

    static func preferredDemoURL(
        for exercise: Exercise, approvedDemoURL: String?, approvedMotionURL: String? = nil
    ) -> URL? {
        let approvedValue = WorkoutGenerator.safeDemoURL(approvedDemoURL)
        let approvedURL = approvedValue.isEmpty ? nil : URL(string: approvedValue)

        if isUploadedExerciseVideo(approvedURL) {
            return approvedURL
        }
        // Some reviewed entries keep the original MP4 in the motion column.
        // Keep that playable through the video player; the inline frame player
        // intentionally continues to accept only validated WebP/GIF assets.
        if let motion = approvedMotionURL?.trimmingCharacters(in: .whitespacesAndNewlines),
           let video = URL(string: motion),
           video.host?.lowercased() == AppConfiguration.supabaseURL.host?.lowercased(),
           video.port == nil,
           isUploadedExerciseVideo(video) {
            return video
        }
        if !exercise.video.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return exercise.demoURL
        }
        return approvedURL ?? exercise.demoURL
    }

    static func isUploadedExerciseVideo(_ url: URL?) -> Bool {
        guard let url,
              url.scheme?.lowercased() == "https",
              url.user == nil,
              url.password == nil,
              let host = url.host?.lowercased(),
              host.range(of: #"^[a-z0-9-]+\.supabase\.co$"#, options: .regularExpression) != nil,
              url.path.range(
                  of: #"^/storage/v1/object/public/exercise-videos/[a-z0-9/-]+\.(mp4|mov|m4v|webm)$"#,
                  options: [.regularExpression, .caseInsensitive]
              ) != nil,
              url.query == nil,
              url.fragment == nil else { return false }
        return true
    }

}

enum ExerciseMuscleHighlight {
    static func assetName(for name: String, in exercises: [ApprovedExercise]) -> String? {
        let identity = ExerciseNameIdentity.key(for: name)
        let exercise = exercises.first(where: { item in
            ExerciseNameIdentity.key(for: item.name) == identity
                || item.aliases.contains { ExerciseNameIdentity.key(for: $0) == identity }
        })

        let tagged = exercise?.primaryMuscle.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        let primary = UIImage(named: "Muscle-\(tagged)") != nil ? tagged : (inferredPrimaryMuscle(for: name) ?? tagged)
        guard isSafeTag(primary) else { return nil }
        let secondary = Array(Set((exercise?.secondaryMuscles ?? [])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { $0 != primary && isSafeTag($0) })).sorted()
        let key = ([primary] + secondary).joined(separator: "--")
        let exact = "Muscle-\(key)"
        if UIImage(named: exact) != nil { return exact }
        let fallback = "Muscle-\(primary)"
        return UIImage(named: fallback) != nil ? fallback : nil
    }

    static func assetName(for name: String, primaryMuscle: String?) -> String? {
        let primary = primaryMuscle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let tagged = primary.lowercased()
        let muscle = UIImage(named: "Muscle-\(tagged)") != nil ? tagged : inferredPrimaryMuscle(for: name)
        guard let muscle, isSafeTag(muscle) else { return nil }
        let asset = "Muscle-\(muscle)"
        return UIImage(named: asset) != nil ? asset : nil
    }

    static func thumbnailFallbackAsset(for name: String, primaryMuscle: String?) -> String {
        assetName(for: name, primaryMuscle: primaryMuscle) ?? "Muscle-full_body"
    }

    static func inferredPrimaryMuscle(for name: String) -> String? {
        let lower = name.lowercased()
        let rules: [(String, String)] = [
            (#"lat[ -]?pull[ -]?down|pull[ -]?up|chin[ -]?up"#, "lats"),
            (#"row|pullover"#, "back"),
            (#"shoulder press|overhead press|lateral raise|front raise|rear delt"#, "shoulders"),
            (#"curl"#, "biceps"),
            (#"tricep|pushdown|skull crusher"#, "triceps"),
            (#"bench|chest press|push[ -]?up|chest fly|pec deck"#, "chest"),
            (#"hip thrust|glute bridge|kickback"#, "glutes"),
            (#"romanian deadlift|rdl|leg curl"#, "hamstrings"),
            (#"squat|lunge|leg press|leg extension|step[ -]?up"#, "quads"),
            (#"calf|calves"#, "calves"),
            (#"plank|crunch|sit[ -]?up|dead bug|pallof"#, "core")
        ]
        return rules.first(where: { lower.range(of: $0.0, options: .regularExpression) != nil })?.1
    }

    private static func isSafeTag(_ tag: String) -> Bool {
        !tag.isEmpty && tag.range(of: "^[a-z0-9_]+$", options: .regularExpression) != nil
    }
}

private struct ExerciseMuscleThumbnail: View {
    let name: String
    let approvedExercises: [ApprovedExercise]
    let fallbackSystemName: String
    var width: CGFloat? = 80
    var height: CGFloat = 54

    var body: some View {
        Group {
            let media = ExerciseMedia.preview(for: Exercise(code: "", name: name), approvedExercises: approvedExercises)
            if media.hasStaticArtwork {
                ExercisePrimaryArtwork(media: media)
            } else if let asset = ExerciseMuscleHighlight.assetName(for: name, in: approvedExercises) {
                Image(asset)
                    .resizable()
                    .scaledToFit()
            } else {
                Image(systemName: fallbackSystemName)
                    .font(FWBFont.subheadline.weight(.bold))
                    .foregroundStyle(Color.fwbBrandPrimaryInk)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.fwbAccentFill)
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: FWBLayout.controlRadius, style: .continuous))
        .accessibilityHidden(true)
    }
}

enum ExerciseVideoPlayback {
    enum Destination: Equatable {
        case native(URL)
        case uploadedWebM(URL)
        case external(URL)
    }

    private static let youtubeHosts: Set<String> = [
        "m.youtube.com", "www.youtube.com", "youtube.com",
        "youtu.be", "www.youtu.be",
        "youtube-nocookie.com", "www.youtube-nocookie.com"
    ]

    static func destination(for url: URL) -> Destination? {
        guard let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              url.user == nil, url.password == nil, let host = url.host?.lowercased() else { return nil }

        if youtubeHosts.contains(host) {
            return .external(externalYouTubeURL(for: url))
        }

        if isFirstPartyUpload(url) {
            return url.pathExtension.lowercased() == "webm" ? .uploadedWebM(url) : .native(url)
        }

        return .external(url)
    }

    private static func isFirstPartyUpload(_ url: URL) -> Bool {
        guard let origin = AppConfiguration.supabaseURL.host?.lowercased(),
              url.host?.lowercased() == origin, url.port == nil || url.port == 443 else { return false }
        return ExerciseMediaURL.isUploadedExerciseVideo(url)
    }

    static func uploadedWebMDocument(for url: URL) -> String? {
        guard destination(for: url) == .uploadedWebM(url),
              let host = AppConfiguration.supabaseURL.host?.lowercased() else { return nil }
        let source = url.absoluteString
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
        return """
        <!doctype html>
        <html><head>
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; media-src https://\(host):443; style-src 'unsafe-inline'">
        <meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1">
        <style>html,body{margin:0;width:100%;height:100%;background:#000}video{width:100%;height:100%;object-fit:contain}</style>
        </head><body>
        <video controls autoplay loop playsinline preload="auto" src="\(source)"></video>
        </body></html>
        """
    }

    static func allowsUploadedWebMNavigation(to url: URL?) -> Bool {
        // The player is a local HTML document. Its media subresource is confined
        // separately by the CSP, including when that media request redirects.
        url?.absoluteString == "about:blank"
    }

    private static func externalYouTubeURL(for url: URL) -> URL {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        let host = url.host?.lowercased() ?? ""
        let pathParts = url.path.split(separator: "/")
        let videoID: String?
        if host == "youtu.be" || host == "www.youtu.be" {
            videoID = pathParts.first.map(String.init)
        } else if let first = pathParts.first, ["embed", "shorts", "live", "v"].contains(first) {
            videoID = pathParts.dropFirst().first.map(String.init)
        } else {
            videoID = components.queryItems?.first(where: { $0.name == "v" })?.value
        }

        components.scheme = "https"
        if let videoID,
           videoID.range(of: #"^[A-Za-z0-9_-]{6,}$"#, options: .regularExpression) != nil {
            let playbackParameters = (components.queryItems ?? []).filter {
                ["t", "start", "list", "index"].contains($0.name)
            }
            components.host = "www.youtube.com"
            components.port = nil
            components.path = "/watch"
            components.queryItems = [URLQueryItem(name: "v", value: videoID)] + playbackParameters
        }
        return components.url ?? url
    }
}

private struct ExerciseVideoRequest: Identifiable {
    let id = UUID()
    let exerciseName: String
    let destination: ExerciseVideoPlayback.Destination
}

struct ExerciseVideoButton<Content: View>: View {
    let exerciseName: String
    let url: URL
    private let content: () -> Content

    @Environment(\.openURL) private var openURL
    @State private var request: ExerciseVideoRequest?

    init(exerciseName: String, url: URL, @ViewBuilder content: @escaping () -> Content) {
        self.exerciseName = exerciseName
        self.url = url
        self.content = content
    }

    var body: some View {
        let destination = ExerciseVideoPlayback.destination(for: url)
        Button {
            switch destination {
            case .external(let url):
                openURL(url)
            case .native, .uploadedWebM:
                if let destination {
                    request = ExerciseVideoRequest(exerciseName: exerciseName, destination: destination)
                }
            case nil:
                break
            }
        } label: {
            content()
        }
        .disabled(destination == nil)
        .accessibilityHint(Text(exerciseVideoHint(for: destination)))
        .sheet(item: $request) { request in
            ExerciseVideoPlayerSheet(request: request)
        }
    }

    private func exerciseVideoHint(for destination: ExerciseVideoPlayback.Destination?) -> String {
        if case .external = destination { return "Opens outside GRUNTR" }
        return ""
    }
}

private struct ExerciseVideoPlayerSheet: View {
    @Environment(\.dismiss) private var dismiss

    let request: ExerciseVideoRequest

    var body: some View {
        NavigationStack {
            Group {
                switch request.destination {
                case .native(let url):
                    NativeExerciseVideoPlayer(url: url)
                case .uploadedWebM(let url):
                    UploadedExerciseWebMPlayer(url: url)
                case .external:
                    EmptyView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.black)
            .fwbInlinePageTitle(Text(request.exerciseName.fwbTitleCased))
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close", systemImage: "xmark.circle.fill") { dismiss() }
                        .accessibilityIdentifier("exercise.video.close")
                }
            }
        }
    }
}

private struct NativeExerciseVideoPlayer: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var player: AVQueuePlayer
    @State private var looper: AVPlayerLooper

    init(url: URL) {
        let player = AVQueuePlayer()
        player.automaticallyWaitsToMinimizeStalling = true
        let looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url))
        _player = State(initialValue: player)
        _looper = State(initialValue: looper)
    }

    var body: some View {
        VideoPlayer(player: player)
            .onAppear { player.play() }
            .onDisappear { player.pause() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    player.play()
                } else {
                    player.pause()
                }
            }
            .accessibilityLabel("Exercise video player")
    }
}

private struct UploadedExerciseWebMPlayer: UIViewRepresentable {
    let url: URL

    final class Coordinator: NSObject, WKNavigationDelegate {
        var loadedURL: URL?

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
            ExerciseVideoPlayback.allowsUploadedWebMNavigation(to: navigationAction.request.url) ? .allow : .cancel
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.allowsInlineMediaPlayback = true
        configuration.allowsAirPlayForMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.isOpaque = false
        webView.backgroundColor = .black
        webView.scrollView.backgroundColor = .black
        load(url, in: webView)
        context.coordinator.loadedURL = url
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        guard context.coordinator.loadedURL != url else { return }
        load(url, in: webView)
        context.coordinator.loadedURL = url
    }

    static func dismantleUIView(_ webView: WKWebView, coordinator: Coordinator) {
        webView.stopLoading()
        webView.loadHTMLString("", baseURL: nil)
    }

    private func load(_ url: URL, in webView: WKWebView) {
        guard let html = ExerciseVideoPlayback.uploadedWebMDocument(for: url) else { return }
        webView.loadHTMLString(html, baseURL: nil)
    }
}

/// Selected exact-movement cards from the FWB Exercise Anatomy gallery.
/// The gallery's selected stills are bundled independently of approved motion and demo media.
enum BundledExerciseAnatomy {
    // Catalog UUIDs are authoritative when the approved catalog is loaded.
    // Offline aliases are explicit and variant-specific; no substring matching.
    private static let cards: [(catalogID: String, asset: String, offlineNames: [String])] = [
        ("ecf9a7b3-ed07-456b-bbc3-6723167be3c0", "ExerciseAnatomy-01-cable-reverse-fly", ["Cable Reverse Fly"]),
        ("e8e72484-cf15-4cba-9afc-d4a3512d964d", "ExerciseAnatomy-02-chest-supported-row-machine", ["Chest Supported Row Machine"]),
        ("f38beddf-e599-4c7c-b9f5-9ee72e248075", "ExerciseAnatomy-03-decline-cable-chest-press-underhand", ["Decline Cable Chest Press — Underhand"]),
        ("f5196bca-ae8d-4783-9030-009a5be31776", "ExerciseAnatomy-04-incline-cable-fly", ["Incline Cable Fly"]),
        ("58f16fc2-95da-4634-9b9e-fe505aab9b8b", "ExerciseAnatomy-05-lat-pulldown-machine", ["Lat Pulldown Machine"]),
        ("dede5940-d1a5-40d3-a060-aa2211f53b7b", "ExerciseAnatomy-06-overhead-dumbbell-triceps-extension", ["Overhead Dumbbell Triceps Extension"]),
        ("893ca987-7d3c-48c0-a07f-7a5e2b37da73", "ExerciseAnatomy-07-barbell-bench-press", ["Barbell Bench Press"]),
        ("aa33be6c-cdaf-4a52-810d-0364d932d904", "ExerciseAnatomy-08-dumbbell-bench-press", ["Dumbbell Bench Press"]),
        ("2a0b4a49-4ae7-4719-b88c-1c38c98e94ff", "ExerciseAnatomy-09-single-arm-dumbbell-chest-press", ["Single-Arm Dumbbell Chest Press"]),
        ("de30a73f-1d48-49f0-afee-8c0243e0c4ca", "ExerciseAnatomy-10-alternating-dumbbell-chest-press", ["Alternating Dumbbell Chest Press"]),
        ("07931525-adcc-474d-8582-98e79ccdaaff", "ExerciseAnatomy-11-push-up", ["Push-Up"]),
        ("df0c38e2-7e66-484a-a174-3b7b575c566a", "ExerciseAnatomy-12-pull-up", ["Pull-Up"]),
        ("ce5b04d8-2f72-4652-b426-a5ca565ce933", "ExerciseAnatomy-13-goblet-squat", ["Goblet Squat"]),
        ("a2b78545-b2fc-41c5-a250-9021d64dd8f7", "ExerciseAnatomy-14-dumbbell-romanian-deadlift", ["Dumbbell Romanian Deadlift"]),
        ("7e0f4318-25b5-448c-9739-147e27ce50a3", "ExerciseAnatomy-15-dumbbell-curl", ["Dumbbell Curl"]),
        ("91955c87-38aa-4679-a179-6197ec917c73", "ExerciseAnatomy-16-dumbbell-lateral-raise", ["Dumbbell Lateral Raise"]),
        ("5b0c83e6-1585-4014-8f94-c8a6cdafa808", "ExerciseAnatomy-17-leg-extension", ["Leg Extension"]),
        ("d5d1f9b4-5be8-41d4-a761-aa0e2d5ab5bc", "ExerciseAnatomy-18-standing-calf-raise", ["Standing Calf Raise Machine"]),
        ("f44a71b8-8783-4b6b-937e-245a5128501b", "ExerciseAnatomy-19-leg-press", ["45-Degree Leg Press", "45-Degree Sled Leg Press"]),
        ("1c591a67-247d-41da-8458-d2e326abc06a", "ExerciseAnatomy-20-rope-triceps-pressdown", ["Rope Triceps Pressdown"]),
        ("adbcc6b7-c0c5-48ae-a473-663fb3ce9c0b", "ExerciseAnatomy-21-incline-dumbbell-press", ["Incline Dumbbell Press"]),
        ("a27aaecf-67db-43aa-a1c5-c1b11532537c", "ExerciseAnatomy-22-chest-supported-dumbbell-row", ["Chest-Supported Dumbbell Row"]),
        ("7d7145b0-9320-48d7-8817-fd6d7d535846", "ExerciseAnatomy-23-one-arm-dumbbell-row", ["One-Arm Dumbbell Row", "Bench-Supported One-Arm Dumbbell Row"]),
        ("97c2e940-0a03-4eac-98ed-7419e23d2d9d", "ExerciseAnatomy-24-seated-cable-row", ["Seated Cable Row"]),
        ("8c3fe671-ff24-4755-b9f3-ef4c5c1e4820", "ExerciseAnatomy-25-seated-dumbbell-shoulder-press", ["Seated Dumbbell Shoulder Press"]),
        ("eeded50d-2e21-4cad-a25e-f37dcc4e3ad1", "ExerciseAnatomy-26-face-pull", ["Face Pull", "Cable Face Pull"]),
        ("012cd17c-e06e-4367-ac7b-4d432d2347c4", "ExerciseAnatomy-27-dumbbell-reverse-fly", ["Dumbbell Reverse Fly"]),
        ("4c5c8e03-2cc6-49cb-abba-137585c1deb6", "ExerciseAnatomy-28-hammer-curl", ["Hammer Curl"]),
        ("c1c4e27f-b6ba-485d-abb9-bccad9d4ea88", "ExerciseAnatomy-29-barbell-curl", ["Barbell Curl"]),
        ("c09c056e-7ba9-4129-9f47-6bc1731cfb62", "ExerciseAnatomy-30-overhead-cable-triceps-extension", ["Overhead Cable Triceps Extension"]),
        ("118d49a3-ee83-4665-b239-e95234e9f98a", "ExerciseAnatomy-31-bulgarian-split-squat", ["Two Dumbbell Bulgarian Split Squat"]),
        ("1cc4408e-6a86-4d74-904f-6abc2ce9ac15", "ExerciseAnatomy-32-hack-squat", ["Linear Hack Squat", "45-Degree Hack Squat"]),
        ("e787cf81-c0f7-40fc-94db-0589e22a4ed7", "ExerciseAnatomy-33-hip-thrust", ["Barbell Hip Thrust"]),
        ("c1bd71ac-7a29-4776-8352-0335850b4cdc", "ExerciseAnatomy-34-45-degree-back-extension", ["45-Degree Back Extension"]),
        ("add4bb6b-56ff-46aa-b98f-42d017c19a43", "ExerciseAnatomy-36-seated-calf-raise", ["Seated Calf Raise"]),
        ("71ef23f3-1e66-43c2-854d-78ccddb72dd5", "ExerciseAnatomy-37-machine-chest-press", ["Machine Chest Press"]),
        ("dc764b50-ea4a-46d9-beac-b1f3fa92778f", "ExerciseAnatomy-38-cable-crunch", ["Standing Cable Crunch (Star Trac)", "Star Trac Standing Cable Crunch"]),
        ("d6db96cb-76ad-45ea-88e3-bf56e304b50d", "ExerciseAnatomy-39-hanging-knee-raise", ["Hanging Knee Raise"]),
        ("44c7648f-7817-4fcd-947e-fc6c1b1ff47a", "ExerciseAnatomy-40-dead-bug", ["Dead Bug"]),
        ("80d296fa-7238-4366-8598-02e875ae802d", "ExerciseAnatomy-41-dumbbell-chest-fly", ["Dumbbell Chest Fly"]),
        ("1d6cf7ad-5a75-46eb-8090-041c9139f084", "ExerciseAnatomy-42-machine-shoulder-press", ["Machine Shoulder Press"]),
        ("54f051a1-2a0a-4788-bb9d-7ea6fad9ec8e", "ExerciseAnatomy-43-seated-leg-curl", ["Seated Leg Curl"]),
        ("fd0975ad-6de4-4678-a228-94b6ceab85e4", "ExerciseAnatomy-44-hip-adduction-machine", ["Hip Adduction Machine"]),
        ("5a99451c-bdf9-4edd-8973-bd39e5d94046", "ExerciseAnatomy-46-bench-dip", ["Bench Dip"]),
        ("f61d4780-52d8-4801-9275-a2fa659dd396", "ExerciseAnatomy-47-lying-leg-raise", ["Lying Leg Raise"]),
        ("1a83e676-f712-4e13-ad69-c47a304da859", "ExerciseAnatomy-48-pallof-press", ["Pallof Press"]),
        ("3a377d34-5f02-441d-b227-1557cc76c388", "ExerciseAnatomy-49-cable-curl", ["Straight-Bar Cable Curl"]),
        ("e1ef58e3-d5dd-42c5-a8b8-d40767565998", "ExerciseAnatomy-50-cable-chest-fly", ["Cable Chest Fly"]),
        ("14e0e888-5182-44e0-b73f-0e6ba65a49f4", "ExerciseAnatomy-51-close-grip-lat-pulldown", ["Close-Grip Lat Pulldown"]),
        ("663a3366-ebe0-401f-a41c-2ce30ae8dbe1", "ExerciseAnatomy-52-incline-machine-chest-press", ["Incline Machine Chest Press"]),
        ("7631a136-d172-48e5-8890-fd4f51aa2f14", "ExerciseAnatomy-53-incline-dumbbell-curl", ["Incline Dumbbell Curl"]),
        ("67996958-5eac-475c-8a46-80b698c756c0", "ExerciseAnatomy-54-standing-dumbbell-shoulder-press", ["Standing Dumbbell Shoulder Press"]),
        ("6560ad7d-7ddf-43fe-85ab-f7d7252d2963", "ExerciseAnatomy-55-standing-leg-curl", ["Standing Leg Curl"]),
        ("f0a8695a-e046-4e64-9aa8-63b93dab0ca9", "ExerciseAnatomy-56-hip-thrust-machine", ["Hip Thrust Machine"]),
        ("0b03ae4c-6bd4-48be-8158-a9b60ae7dbd9", "ExerciseAnatomy-57-seated-dip-machine", ["Seated Dip Machine", "Seated Dip"]),
        ("a2d76602-228a-4cc4-a0a2-7fd245fb4b50", "ExerciseAnatomy-58-plank", ["Plank", "Front Plank"]),
        ("0a58cea6-9aff-42d0-b93f-771dfba61093", "ExerciseAnatomy-59-side-plank", ["Side Plank"]),
        ("1e46a14e-a105-43cb-9e65-0e1c07551e7e", "ExerciseAnatomy-60-decline-cable-fly", ["Decline Cable Fly"]),
    ]
    private static let assetsByID = Dictionary(uniqueKeysWithValues: cards.map { ($0.catalogID, $0.asset) })
    private static let assetsByName = Dictionary(uniqueKeysWithValues: cards.flatMap { card in
        card.offlineNames.map { (ExerciseNameIdentity.key(for: $0), card.asset) }
    })

    // Built-in sports routines can reference exercises outside the active catalog.
    private static let routineAssetsByName = Dictionary(uniqueKeysWithValues: [
        ("Ankle CARs", "ExerciseRoutine-AnkleCARs"),
        ("Arm Circles", "ExerciseRoutine-ArmCircles"),
        ("Bodyweight Squat", "ExerciseRoutine-BodyweightSquat"),
        ("Brisk March", "ExerciseRoutine-BriskMarch"),
        ("Child's Pose Lat Stretch", "ExerciseRoutine-ChildsPoseLatStretch"),
        ("Easy Jog", "ExerciseRoutine-EasyJog"),
        ("Front-to-Back Leg Swings", "ExerciseRoutine-FrontToBackLegSwings"),
        ("High Knees", "ExerciseRoutine-HighKnees"),
        ("Jumping Jack", "ExerciseRoutine-JumpingJack"),
        ("Lateral Leg Swings", "ExerciseRoutine-LateralLegSwings"),
        ("Lateral Shuffle", "ExerciseRoutine-LateralShuffle"),
        ("Pickleball Split Step", "ExerciseRoutine-PickleballSplitStep"),
        ("Snap-Down Landing Drill", "ExerciseRoutine-SnapDownLandingDrill"),
        ("Standing Calf Stretch", "ExerciseRoutine-StandingCalfStretch"),
        ("Tennis Shadow Swings", "ExerciseRoutine-TennisShadowSwings"),
        ("Volleyball Approach Footwork", "ExerciseRoutine-VolleyballApproachFootwork"),
        ("Walking Lunge With Rotation", "ExerciseRoutine-WalkingLungeWithRotation"),
        ("Wrist Flexor Stretch", "ExerciseRoutine-WristFlexorStretch"),
    ].map { (ExerciseNameIdentity.key(for: $0.0), $0.1) })

    static var mappedAssets: [String] { cards.map(\.asset) }

    static func assetName(for name: String, approvedID: UUID? = nil) -> String? {
        let key = ExerciseNameIdentity.key(for: name)
        let routineAsset = routineAssetsByName[key]
        if let approvedID { return assetsByID[approvedID.uuidString.lowercased()] ?? routineAsset }
        return assetsByName[key] ?? routineAsset
    }
}

struct ExerciseMedia: Equatable {
    let imageURL: URL?
    let thumbnailURL: URL?
    let instructions: String
    let primaryMuscle: String
    let equipment: String
    let fallbackDemoURL: URL?
    var motionURL: URL? = nil
    var anatomyAssetName: String? = nil

    static func preview(for exercise: Exercise, approvedExercises: [ApprovedExercise]) -> Self {
        let approved = approvedMatch(for: exercise.name, in: approvedExercises)
        let imageValue = approved?.imageURL?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let imageURL = imageValue.isEmpty ? nil : URL(string: imageValue)
        let instructions = approved?.instructions.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return Self(
            imageURL: imageURL,
            thumbnailURL: ExerciseMediaURL.thumbnail(for: imageURL),
            instructions: instructions.isEmpty ? exercise.instructions.joined(separator: "\n") : instructions,
            primaryMuscle: approved?.primaryMuscle ?? "",
            equipment: approved?.equipment ?? "",
            fallbackDemoURL: ExerciseMediaURL.preferredDemoURL(
                for: exercise, approvedDemoURL: approved?.demoURL, approvedMotionURL: approved?.motionURL
            ),
            motionURL: ExerciseMediaURL.approvedMotionURL(approved?.motionURL),
            anatomyAssetName: BundledExerciseAnatomy.assetName(for: exercise.name, approvedID: approved?.id)
        )
    }

    static func approvedMatch(for name: String, in exercises: [ApprovedExercise]) -> ApprovedExercise? {
        let key = ExerciseNameIdentity.key(for: name)
        return ExerciseNameIdentity.canonicalCatalogExercise(forKey: key, in: exercises)
            ?? exercises.first { ExerciseNameIdentity.key(for: $0.name) == key }
            ?? exercises.first { $0.aliases.contains { ExerciseNameIdentity.key(for: $0) == key } }
    }

    enum StaticArtwork: Equatable {
        case illustration(String)
        case catalogIllustration(URL)
        case photo
        case none
    }

    var primaryStaticArtwork: StaticArtwork {
        if let catalogAnatomyURL = ExerciseMediaURL.approvedCatalogAnatomyURL(imageURL) {
            return .catalogIllustration(catalogAnatomyURL)
        }
        if let anatomyAssetName { return .illustration(anatomyAssetName) }
        return thumbnailURLs.isEmpty ? .none : .photo
    }

    var hasStaticArtwork: Bool { primaryStaticArtwork != .none }
    var hasAnatomyArtwork: Bool {
        switch primaryStaticArtwork {
        case .illustration, .catalogIllustration: true
        case .photo, .none: false
        }
    }
    var hasVisual: Bool { hasStaticArtwork || motionURL != nil }
    var cropsThumbnailToPhotoPanels: Bool {
        ExerciseMediaURL.isBrandedCard(imageURL) || ExerciseMediaURL.isBrandedCard(thumbnailURL)
    }
    var photoOnlyCropRect: CGRect? {
        cropsThumbnailToPhotoPanels
            ? CGRect(x: 0.065, y: 0.17, width: 0.435, height: 0.65)
            : nil
    }
    var photoOnlyAspectRatio: CGFloat { cropsThumbnailToPhotoPanels ? (1902 * 0.435) / (827 * 0.65) : 16 / 9 }

    var thumbnailURLs: [URL] {
        [thumbnailURL, imageURL].compactMap { $0 }.reduce(into: []) { urls, url in
            if !urls.contains(url) { urls.append(url) }
        }
    }
}

/// One still-image policy for the exercise picker, workout cards and read-only guide.
struct ExercisePrimaryArtwork: View {
    let media: ExerciseMedia
    var prefersFullSizePhoto = false
    var prefersFirstPose = false
    var fallbackAnatomyAsset: String? = nil
    var showsPoseLabels = false

    var body: some View {
        switch media.primaryStaticArtwork {
        case .illustration(let asset):
            ExerciseBundledArtwork(asset: asset, prefersFirstPose: prefersFirstPose,
                                   fallbackAnatomyAsset: fallbackAnatomyAsset, showsPoseLabels: showsPoseLabels)
        case .catalogIllustration(let url):
            ExerciseBrandedArtwork(urls: [url], isBranded: false,
                                   preservesPhotoAspectRatio: prefersFullSizePhoto,
                                   illustrationFallbackAsset: media.anatomyAssetName,
                                   prefersFirstPose: prefersFirstPose,
                                   isCatalogIllustration: true,
                                   fallbackAnatomyAsset: fallbackAnatomyAsset,
                                   showsPoseLabels: showsPoseLabels)
                .id(url)
        case .photo, .none:
            let urls = prefersFullSizePhoto ? [media.imageURL].compactMap { $0 } + media.thumbnailURLs : media.thumbnailURLs
            ExerciseBrandedArtwork(urls: urls,
                                   isBranded: media.cropsThumbnailToPhotoPanels,
                                   preservesPhotoAspectRatio: prefersFullSizePhoto,
                                   prefersFirstPose: prefersFirstPose,
                                   fallbackAnatomyAsset: fallbackAnatomyAsset,
                                   showsPoseLabels: showsPoseLabels)
        }
    }
}

struct ExerciseCompactThumbnailArtwork: View {
    let exerciseName: String
    let media: ExerciseMedia?

    var body: some View {
        let anatomy = ExerciseMuscleHighlight.thumbnailFallbackAsset(for: exerciseName, primaryMuscle: media?.primaryMuscle)
        if let media, media.hasStaticArtwork {
            ExercisePrimaryArtwork(media: media, prefersFirstPose: true, fallbackAnatomyAsset: anatomy)
                .id(media.thumbnailURLs)
        } else {
            Image(anatomy).resizable().scaledToFit()
        }
    }
}

private struct ExerciseBundledArtwork: View {
    let asset: String
    let prefersFirstPose: Bool
    var fallbackAnatomyAsset: String? = nil
    var showsPoseLabels = false

    var body: some View {
        if showsPoseLabels, let image = UIImage(named: asset), let pixels = image.cgImage,
           ExercisePhotoPanelBounds.illustrationFirstPose(in: pixels, reviewedPair: true) != nil {
            VStack(spacing: 0) {
                artwork.accessibilityHidden(true)
                ExercisePoseLabels()
            }
        } else {
            artwork.accessibilityHidden(showsPoseLabels)
        }
    }

    private var artwork: some View {
        Group {
            if prefersFirstPose, let image = UIImage(named: asset), let pixels = image.cgImage,
               let crop = ExercisePhotoPanelBounds.illustrationFirstPose(in: pixels, reviewedPair: true) {
                ExerciseUIImageView(image: image, normalizedCropRect: crop)
            } else if let fallbackAnatomyAsset, UIImage(named: asset) == nil {
                Image(fallbackAnatomyAsset).resizable().scaledToFit()
            } else {
                Image(asset).resizable().scaledToFit()
            }
        }
        .accessibilityIdentifier("exercise.illustration.\(asset)")
    }
}

private struct ExercisePoseLabels: View {
    var body: some View {
        HStack(spacing: 0) {
            Text("START").frame(maxWidth: .infinity)
            Text("END").frame(maxWidth: .infinity)
        }
        .font(FWBFont.caption.weight(.bold))
        .foregroundStyle(Color.fwbWarmWhite)
        .padding(.vertical, 8)
        .background(Color.fwbSurface)
    }
}

struct ExerciseMediaViewerRequest: Identifiable {
    let id = UUID()
    let exerciseName: String
    let media: ExerciseMedia
}

private enum WorkoutEntryDateFormatter {
    static let day: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()
}

enum WorkoutLogFocus: Hashable {
    case set(UUID)
    case weight(UUID)
    case reps(UUID)
    case effort(UUID)
    case duration(UUID)
    case note(UUID)

    var numericDraftID: UUID? {
        switch self {
        case .weight(let id), .reps(let id), .effort(let id), .duration(let id): id
        case .set, .note: nil
        }
    }

    static func next(after focus: WorkoutLogFocus, isTimedSet: Bool = false) -> WorkoutLogFocus? {
        switch focus {
        case .duration(let id):
            return .weight(id)
        case .weight(let id):
            return isTimedSet ? nil : .reps(id)
        case .reps:
            return nil
        case .set, .effort, .note:
            return nil
        }
    }

    var accessibilityIdentifier: String {
        switch self {
        case .set(let id): "workout.setLabel.\(id.uuidString)"
        case .weight(let id): "workout.weight.\(id.uuidString)"
        case .reps(let id): "workout.reps.\(id.uuidString)"
        case .effort(let id): "workout.effort.\(id.uuidString)"
        case .duration(let id): "workout.duration.\(id.uuidString)"
        case .note(let id): "workout.note.\(id.uuidString)"
        }
    }
}

private enum WorkoutSaveIntent: Equatable {
    case progress
    case finish
}

private enum WorkoutGroupSaveStatus: Equatable {
    case pending
    case saving
    case saved

    var title: String {
        switch self {
        case .pending: "AUTOSAVE ON"
        case .saving: "SAVING…"
        case .saved: "AUTOSAVED"
        }
    }

    var systemImage: String {
        switch self {
        case .pending: "icloud"
        case .saving: "arrow.triangle.2.circlepath.icloud"
        case .saved: "checkmark.icloud"
        }
    }
}

private enum WorkoutEntryStyle {
    case strength
    case mobility

    var firstHeading: String { self == .mobility ? "SECONDS" : "WEIGHT" }
    var secondHeading: String { self == .mobility ? "ROUNDS" : "REPS" }
    var firstSuffix: String { self == .mobility ? "sec" : "lb" }
    var secondSuffix: String { self == .mobility ? "rounds" : "reps" }
}

private enum CustomExercisePlacement: Equatable {
    case currentGroup
    case newCircuit
}

private struct ExerciseEditorRequest: Identifiable {
    enum Mode {
        case add(CustomExercisePlacement)
        case substitute(Exercise)
        case chooseName(Exercise, search: String)
    }

    let id = UUID()
    let mode: Mode

    var title: String {
        switch mode {
        case .add:
            return "Add Exercise"
        case .substitute:
            return "Substitute Exercise"
        case .chooseName(let exercise, _):
            return exercise.name.isEmpty ? "Choose Exercise" : "Change Exercise"
        }
    }

    var actionTitle: String {
        switch mode {
        case .add:
            return "ADD EXERCISE"
        case .substitute:
            return "SUBSTITUTE EXERCISE"
        case .chooseName:
            return "USE EXERCISE"
        }
    }
}

private struct SequenceEditorRequest: Identifiable {
    let id = UUID()
}

private struct ExerciseNavigationRequest: Identifiable {
    let id = UUID()
}

private struct WorkoutScrollRequest: Equatable {
    let id = UUID()
    let target: String
}

private struct WorkoutExerciseNavigationRow: Identifiable {
    let id: String
    let label: String
    let title: String
    let group: String?
    let completed: Int
    let total: Int
    let target: String
}

private struct WorkoutHistoryCopyPromptRequest: Identifiable {
    let exercise: Exercise
    let sources: [WorkoutExerciseCopySource]
    let currentGym: String?

    var id: String { exercise.id }
}

private struct WorkoutPRHistoryRequest: Identifiable {
    let id = UUID()
    let group: WorkoutParityGroup
    let round: Int
    let history: [(exercise: Exercise, records: [WorkoutHistoryRecord])]
    let sessions: [WorkoutHistorySession]
    let exerciseIdentity: ExerciseHistoryIdentity
    let editableExerciseCodes: Set<String>
    let gymName: String?
}

private struct WorkoutPRLoadRequest: Identifiable {
    let id = UUID()
    let sessionID: UUID
    let draftID: UUID
    let exerciseCode: String
    let exerciseName: String
    let record: WorkoutHistoryRecord
    let selectedGym: String?
    let canApply: Bool
}

private struct WorkoutPRLoadSheet: View {
    @Environment(\.dismiss) private var dismiss
    let request: WorkoutPRLoadRequest
    let onUse: (Double) -> Bool
    @State private var applyError = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(request.exerciseName.fwbTitleCased)
                            .font(FWBFont.title2.weight(.bold))
                        Text("PR: \(WorkoutParityModel.historySummary(request.record))")
                            .font(FWBFont.subheadline)
                            .foregroundStyle(Color.fwbMuted)
                        if let gym = request.record.gymName {
                            Label(gym, systemImage: "mappin.and.ellipse")
                                .font(FWBFont.footnote)
                                .foregroundStyle(Color.fwbMuted)
                        }
                    }
                    if let estimate = WorkoutPRLoadEstimate(exerciseName: request.exerciseName, record: request.record) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Estimated 1RM · 100%")
                                .font(FWBFont.subheadline.weight(.semibold))
                            Text(weightLabel(estimate.oneRepMax))
                                .font(FWBFont.largeTitle.weight(.bold))
                                .foregroundStyle(Color.fwbWorkoutAccent)
                                .accessibilityIdentifier("workout.prLoads.estimatedMax")
                            Text("Use these estimated loads as a starting point and adjust to your equipment and effort.")
                                .font(FWBFont.footnote)
                                .foregroundStyle(Color.fwbMuted)
                        }
                        loads("Warm-up loads", percentages: WorkoutPRLoadEstimate.warmUpPercentages, estimate: estimate)
                        loads("Working loads", percentages: WorkoutPRLoadEstimate.workingPercentages, estimate: estimate)
                    } else {
                        Text(unavailableMessage)
                            .font(FWBFont.subheadline)
                            .foregroundStyle(Color.fwbMuted)
                    }
                    if applyError {
                        Text("This set changed. Close the sheet and select the set again.")
                            .font(FWBFont.footnote).foregroundStyle(Color.fwbRed)
                    }
                }
                .padding(FWBLayout.pagePadding)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Color.fwbCanvas.ignoresSafeArea())
            .foregroundStyle(Color.fwbInk)
            .fwbInlinePageTitle(Text("PR Weight Estimates"))
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.large])
    }

    private var unavailableMessage: String {
        if WorkoutAssistance.kind(request.exerciseName) != nil || WorkoutAssistance.kind(request.record.exerciseName) != nil {
            return "This PR shows machine assistance. Percentage loads require a logged resistance weight."
        }
        return "Log a weighted set of 1–10 reps to see percentage loads."
    }

    private func loads(_ title: String, percentages: [Int], estimate: WorkoutPRLoadEstimate) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(FWBFont.headline.weight(.bold)).padding(.bottom, 4)
            ForEach(percentages, id: \.self) { percentage in
                let weight = estimate.weight(at: percentage)
                let displayWeight = weightLabel(weight)
                HStack(spacing: 12) {
                    Text("\(percentage)%").foregroundStyle(Color.fwbMuted)
                    Spacer()
                    Text(displayWeight).fontWeight(.semibold)
                    if request.canApply, weight > 0 {
                        Button {
                            if onUse(weight) { dismiss() }
                            else { applyError = true }
                        } label: {
                            Text("Use")
                                .fontWeight(.semibold)
                                .foregroundStyle(Color.fwbWorkoutAccent)
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Use \(displayWeight) for this set")
                        .accessibilityIdentifier("workout.prLoads.use.\(percentage)")
                    }
                }
                .font(FWBFont.subheadline)
                .frame(minHeight: 44)
                FWBRule(color: Color.fwbLine.opacity(0.6))
            }
        }
    }

    private func weightLabel(_ weight: Double) -> String {
        "\(weight.formatted(.number.precision(.fractionLength(0...2)))) lb"
    }
}

private struct WorkoutPRHistorySheet: View {
    @Environment(\.dismiss) private var dismiss
    let request: WorkoutPRHistoryRequest
    let onUse: (Exercise, WorkoutHistoryRecord) -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text(request.editableExerciseCodes.isEmpty
                        ? "Review previous working sets and personal records. Reopen this \(request.group.format == .single ? "set" : "round") before using past values."
                        : "Review previous working sets before choosing a weight. Tap Use to apply the selected weight and reps in this \(request.group.format == .single ? "set" : "round"); you can edit them before logging.")
                        .font(FWBFont.sized(14))
                        .foregroundStyle(Color.fwbTextMuted)
                    if let gym = request.gymName {
                        Label(gym, systemImage: "mappin.and.ellipse")
                            .font(FWBFont.footnote.weight(.semibold))
                            .foregroundStyle(Color.fwbTextMuted)
                    }
                    ForEach(Array(request.history.enumerated()), id: \.offset) { _, item in
                        VStack(alignment: .leading, spacing: 10) {
                            Text(item.exercise.name.isEmpty ? "Exercise" : item.exercise.name)
                                .font(FWBFont.sized(19).weight(.bold))
                            if !item.exercise.name.isEmpty {
                                NavigationLink {
                                    WorkoutExerciseHistoryScreen(exerciseName: item.exercise.name,
                                        sessions: request.sessions, exerciseIdentity: request.exerciseIdentity)
                                } label: {
                                    Label("Detailed exercise history", systemImage: "chart.xyaxis.line")
                                        .font(FWBFont.sized(14).weight(.semibold))
                                }
                                .accessibilityIdentifier("workout.parity.detailedHistory.\(item.exercise.code)")
                            }
                            if item.records.isEmpty {
                                Text(request.gymName == nil ? "No logged working sets yet." : "No logged working sets at this gym yet.")
                                    .font(FWBFont.sized(14))
                                    .foregroundStyle(Color.fwbTextMuted)
                            } else {
                                ForEach(Array(item.records.enumerated()), id: \.offset) { _, record in
                                    HStack(alignment: .center, spacing: 10) {
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(WorkoutParityModel.historySummary(record))
                                                .font(FWBFont.sized(14).weight(.semibold))
                                            Text("\(record.workoutTitle) · \(record.gymName ?? "Gym not recorded") · Set \(record.setNumber)")
                                                .font(FWBFont.sized(12))
                                                .foregroundStyle(Color.fwbTextMuted)
                                        }
                                        Spacer(minLength: 4)
                                        if request.editableExerciseCodes.contains(item.exercise.code) {
                                            Button("Use") { onUse(item.exercise, record) }
                                                .font(FWBFont.sized(13).weight(.bold))
                                                .buttonStyle(FWBPrimaryButtonStyle(expands: false))
                                        }
                                    }
                                    .padding(10)
                                    .background(Color.fwbSurfaceRaised, in: RoundedRectangle(cornerRadius: 12))
                                }
                            }
                        }
                    }
                }
                .padding(18)
            }
            .background(Color.fwbCanvas)
            .foregroundStyle(Color.fwbInk)
            .fwbInlinePageTitle(Text("PR & history"))
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.large])
    }
}

/// Generated targets initialize empty sets; saved entries and edits remain authoritative.
enum GeneratedWorkoutLoggerPreparation {
    static func initialSetType(for exercise: Exercise) -> WorkoutSetType {
        if exercise.name.range(of: #"^Run \d+ · (?:500 m|1 km)$"#, options: .regularExpression) != nil {
            return .timed
        }
        let prescription = exercise.prescription.trimmingCharacters(in: .whitespacesAndNewlines)
        let timedTarget = #"^\d+(?:\s*[-–—−]\s*\d+)?\s*(?:sec(?:onds?)?|s|min(?:utes?)?)(?:\s*/\s*side)?\s*[x×]\s*\d+\s*sets?$"#
        return prescription.range(of: timedTarget, options: [.regularExpression, .caseInsensitive]) == nil
            ? .working : .timed
    }

    static func restoredExercises(
        originals: [Exercise],
        records: [WorkoutLogRecord],
        isCompleted: Bool = false
    ) -> [Exercise] {
        // A finished log is the final inventory; absent plan exercises were skipped or removed.
        var exercises = isCompleted ? [] : originals
        var restoredCodes = Set<String>()
        for record in records where restoredCodes.insert(record.exerciseCode).inserted {
            let original = originals.first {
                $0.code == record.exerciseCode &&
                    ExerciseNameIdentity.key(for: $0.name) == ExerciseNameIdentity.key(for: record.exerciseName)
            }
            let restored = Exercise(
                code: record.exerciseCode,
                name: record.exerciseName,
                prescription: original?.prescription ?? "Custom",
                rest: original?.rest ?? "",
                instructions: original?.instructions ?? [],
                video: original?.video ?? "",
                progression: original?.progression ?? record.progressionTarget,
                hasInvalidProgression: original?.hasInvalidProgression ?? false
            )
            if let index = exercises.firstIndex(where: { $0.code == record.exerciseCode }) {
                exercises[index] = restored
            } else {
                exercises.append(restored)
            }
        }
        return exercises
    }
}

/// Prevent a status-bar tap from moving an in-progress logger to its first exercise.
private struct WorkoutStatusBarScrollGuard: UIViewRepresentable {
    final class ProbeView: UIView {
        private weak var guardedScrollView: UIScrollView?
        private var previousScrollsToTop = true

        override func didMoveToSuperview() {
            super.didMoveToSuperview()
            guardNearestScrollView()
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guardNearestScrollView()
        }

        func guardNearestScrollView() {
            var ancestor = superview
            while let view = ancestor {
                if let scrollView = view as? UIScrollView {
                    if guardedScrollView !== scrollView {
                        restore()
                        guardedScrollView = scrollView
                        previousScrollsToTop = scrollView.scrollsToTop
                    }
                    scrollView.scrollsToTop = false
                    return
                }
                ancestor = view.superview
            }
        }

        func restore() {
            guardedScrollView?.scrollsToTop = previousScrollsToTop
            guardedScrollView = nil
        }
    }

    func makeUIView(context: Context) -> ProbeView { ProbeView(frame: .zero) }
    func updateUIView(_ uiView: ProbeView, context: Context) { uiView.guardNearestScrollView() }
    static func dismantleUIView(_ uiView: ProbeView, coordinator: ()) { uiView.restore() }
}

@MainActor
enum WorkoutScreenAwake {
    private static var owners = Set<UUID>()
    private static var previousIdleTimerValue = false

    static func update(for owner: UUID, isActive: Bool) {
        if isActive {
            guard owners.insert(owner).inserted, owners.count == 1 else { return }
            previousIdleTimerValue = UIApplication.shared.isIdleTimerDisabled
            UIApplication.shared.isIdleTimerDisabled = true
        } else {
            guard owners.remove(owner) != nil, owners.isEmpty else { return }
            UIApplication.shared.isIdleTimerDisabled = previousIdleTimerValue
        }
    }
}

private let retiredClientPickerLabels = Set([
    "Super incoming dumbbell chest press",
    "Biking from caltrain",
    "EZ-bar or dumbbell curl",
    "Lateral shuffle → controlled stop",
    "Split step → 2 shuffles → controlled stop",
    "Split step + lateral push-off"
].map(ExerciseNameIdentity.key(for:)))

struct WorkoutLoggingView<WorkoutSelector: View>: View {
    @Environment(\.clientFitnessGoalsPreference) private var fitnessGoals
    private enum CompactSetupSection: String, Identifiable {
        case gym, options

        var id: String { rawValue }
        var title: String {
            switch self {
            case .gym: "Gym Location"
            case .options: "Workout Options"
            }
        }
    }

    private enum ExitAction: String, Identifiable {
        case leave, discard

        var id: Self { self }
    }

    private enum DeferredWorkoutOption {
        case warmUp
        case repeatWorkout(WorkoutHistorySession)
    }

    @Environment(\.activeWorkoutSessionStore) private var activeWorkoutStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openClientWorkout) private var openClientWorkout
    @Environment(\.openClientWorkouts) private var openClientWorkouts
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.clientNavigationTabID) private var clientNavigationTabID
    @Environment(\.clientNavigationTabIsSelected) private var clientNavigationTabIsSelected
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.workoutGymCheckIn) private var workoutGymCheckIn
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    private var duoLayout = ClientDuoLayout()

    let workout: Workout
    @State private var seedSession: WorkoutHistorySession?
    let resumeSession: ActiveWorkoutSession?
    let clientEmail: String
    let embedded: Bool
    let suggestedExercises: [Exercise]
    let workoutSelector: WorkoutSelector
    let previewMode: Bool
    private let openedGeneratedWorkout: Bool
    private let opensExerciseLog: Bool
    private let squadTemplateOwner: UUID?
    let generatedWarmUpCount: Int?
    let generatedWorkingSetCount: Int?
    let scheduledWorkoutID: UUID?
    let coachAccountID: UUID?

    @StateObject private var logStore = WorkoutLogStore()
    @StateObject private var suggestionStore = ExerciseSuggestionStore()
    @StateObject private var exerciseLibraryStore = ExerciseLibraryStore()
    // Only timer controls observe second-by-second ticks. Rebuilding
    // the entire workout logger for each timer tick makes set entry sluggish.
    @State private var restTimerStore = RestTimerStore()
    // A missing entry inherits the workout default; zero is an explicit Off.
    @State private var restSecondsOverridesByExerciseCode: [String: Int] = [:]
    @StateObject private var achievementHistoryStore = WorkoutHistoryStore()
    @StateObject private var commentStore = WorkoutCommentStore()
    @ObservedObject private var offlineSyncStore: WorkoutOfflineSyncStore
    @AppStorage("restTimerHapticsEnabled") private var restTimerHapticsEnabled = true
    @AppStorage(WorkoutRestTimerPreference.secondsKey) private var workoutDefaultRestSeconds = 0
    @AppStorage(WorkoutAutoCollapsePreference.key) private var autoCollapseCompletedExercises = WorkoutAutoCollapsePreference.defaultEnabled
    @AppStorage(WorkoutExerciseCompletionPopupPreference.key) private var exerciseCompletionPopupEnabled = WorkoutExerciseCompletionPopupPreference.defaultEnabled
    @AppStorage("workoutPraiseHapticsEnabled") private var workoutPraiseHapticsEnabled = true
    @AppStorage("weeklyWorkoutGoal") private var weeklyWorkoutGoal = 3
    @AppStorage("workoutEffortScale") private var workoutEffortScale = WorkoutEffortScale.rpe.rawValue
    @AppStorage("workoutKeepScreenAwake") private var workoutKeepScreenAwake = false
    @State private var activeWorkoutOwner = UUID()
    @State private var loggerIsVisible = false
    @State private var firstWorkoutTourIndex: Int?
    @State private var offeredFirstWorkoutTour = false
    @State private var entryDate = Date()
    @State private var gymName = ""
    @State private var didChooseWorkoutGym = false
    @State private var canPrefillCheckInGym = false
    @State private var recentGymNames: [String] = []
    @State private var defaultGymName: String?
    @State private var hiddenGymNames: [String] = []
    @State private var requestedOpenExerciseCode: String?
    @State private var exerciseMinimizeRequest: WorkoutExerciseMinimizeRequest?
    @State private var compactSetupSection: CompactSetupSection?
    @State private var exercises: [Exercise]
    // Display lookups follow library/history changes, never numeric keystrokes.
    @State private var entryReferenceData = WorkoutEntryReferenceData.empty
    @State private var entryReferenceRefresh: Task<Void, Never>?
    @State private var progressionRecommendations: [String: WorkoutProgressionRecommendation] = [:]
    @State private var progressionRefresh: Task<Void, Never>?
    @State private var drafts: [WorkoutSetDraft]
    @State private var sessionWarmUpExercises: [WorkoutWarmUpExercise] = []
    @State private var deferredWorkoutOption: DeferredWorkoutOption?
    @State private var didOpenInitialExerciseLog = false
    @State private var isPickingWarmUpExercises = false
    @State private var groupAssignments: [String: WorkoutGroupAssignment]
    @State private var customWorkoutFormat: CustomWorkoutFormat
    @State private var customWorkoutTitle: String?
    @State private var titleDraft = ""
    @State private var isEditingWorkoutTitle = false
    @State private var startedAt = Date()
    @State private var sessionID = UUID()
    @State private var baseRemoteUpdatedAt: Date?
    @State private var activeSaveIntent: WorkoutSaveIntent?
    @State private var activeExerciseSaveID: String?
    @State private var lastSuccessfulSave: WorkoutSaveIntent?
    @State private var lastSavedExerciseID: String?
    @State private var activeAutosaveToken: String?
    @State private var lastAutosavedPersistenceToken: String?
    @State private var exerciseEditorRequest: ExerciseEditorRequest?
    @State private var sequenceEditorRequest: SequenceEditorRequest?
    @State private var isReorderingExercises = false
    @State private var reorderTargetGroupID: String?
    @State private var exerciseNavigationRequest: ExerciseNavigationRequest?
    @State private var pendingNavigationTarget: String?
    @State private var pendingAddExerciseFromNavigation = false
    @State private var pendingAddExerciseFromSequence = false
    @State private var pendingFinishWorkoutFromNavigation = false
    @State private var scrollRequest: WorkoutScrollRequest?
    @State private var navigationTargetExerciseID: String?
    @State private var duoSelectedExerciseID: String?
    @State private var seedLoadedDate: String?
    @State private var seedBaselineToken: String?
    @State private var seededCopyWasEdited = false
    @State private var pendingSlotAssignment: WorkoutGroupAssignment?
    @State private var commentsExpanded = false
    @State private var pendingGroupedCopyID: UUID?
    @State private var pendingSwipedSetDeletion: WorkoutSetDraft?
    @State private var formCheckContext: FormCheckContext?
    @State private var pendingExerciseRemoval: Exercise?
    @State private var substitutionOriginals: [String: Exercise] = [:]
    @State private var copiedDraftIDs: Set<UUID> = []
    @State private var collapsedCompletedGroups: Set<String> = []
    @State private var didLoadSession = false
    @State private var restoredPersistenceToken: String?
    @State private var praiseBanner: WorkoutPraiseBannerItem?
    @State private var completionCelebration: WorkoutCelebration?
    @State private var historyCopyPrompt: WorkoutHistoryCopyPromptRequest?
    @State private var pendingHistoryCopyExerciseID: String?
    @State private var parityValidation: [String: String] = [:]
    @State private var parityValidationDraftIDs: [String: UUID] = [:]
    @State private var parityCopies: [String: WorkoutParityCopyResult] = [:]
    @State private var paritySavingGroup: String?
    @State private var queuedParityLogIDs: [UUID] = []
    @State private var queuedParityKeyboardFocus: [UUID: WorkoutParityField] = [:]
    @State private var pendingParityKeyboardFocus: WorkoutParityField?
    @State private var completedExercisePrompt: CompletedExercisePrompt?
    @State private var parityRestGroup: String?
    @State private var parityRestRound: Int?
    @State private var clientRestExerciseCode: String?
    @State private var parityMessage: String?
    @State private var parityPRHistory: WorkoutPRHistoryRequest?
    @State private var parityPRLoad: WorkoutPRLoadRequest?
    @State private var parityExercise: Exercise?
    @State private var selectedExerciseDetailTab = 0
    @State private var parityHistoryExercise: Exercise?
    @State private var parityMediaRequest: ExerciseMediaViewerRequest?
    @State private var progressionExercise: Exercise?
    @State private var parityEditingSet: UUID?
    @State private var parityResetPrompt = false
    @State private var startOverPrompt = false
    @State private var isStartingOver = false
    @State private var hasStartedOver = false
    @State private var parityFinishPrompt = false
    @State private var paritySessionStarted = false
    @State private var parityFinishedAt: Date?
    @State private var autoShareFinishDecision: (owner: UUID, timestamp: String)?
    @State private var exitConfirmation: ExitAction?
    @State private var confirmedExit: ExitAction?
    @State private var isLeavingWorkout = false
    @State private var parityEnergyBefore: Int?
    @State private var parityEnergyAfter: Int?
    @State private var parityCalculator: WorkoutCalculatorKind?
    @State private var parityCalculatorExercise: Exercise?
    @State private var parityCalculatorSources: [OneRepMaxSource] = []
    @FocusState private var focusedField: WorkoutLogFocus?
    @FocusState private var parityFocusedField: WorkoutParityField?
    @FocusState private var gymNameFocused: Bool

    init(
        workout: Workout,
        clientEmail: String,
        embedded: Bool = false,
        suggestedExercises: [Exercise] = [],
        seedSession: WorkoutHistorySession? = nil,
        confirmedRepeatGym: String? = nil,
        previewMode: Bool = false,
        previewFormat: CustomWorkoutFormat? = nil,
        initialDate: Date? = nil,
        isGeneratedWorkout: Bool = false,
        squadTemplateOwner: UUID? = nil,
        generatedWarmUpCount: Int? = nil,
        generatedWorkingSetCount: Int? = nil,
        scheduledWorkoutID: UUID? = nil,
        coachAccountID: UUID? = nil,
        resumeSession: ActiveWorkoutSession? = nil,
        initialWorkoutTitle: String? = nil,
        opensExerciseLog: Bool = false,
        @ViewBuilder workoutSelector: () -> WorkoutSelector
    ) {
        self.workout = workout
        _seedSession = State(initialValue: seedSession)
        self.resumeSession = resumeSession
        self.clientEmail = clientEmail
        self.embedded = embedded
        self.suggestedExercises = suggestedExercises
        self.workoutSelector = workoutSelector()
        self.previewMode = previewMode
        self.openedGeneratedWorkout = isGeneratedWorkout
        self.opensExerciseLog = opensExerciseLog
        self.squadTemplateOwner = squadTemplateOwner
        self.generatedWarmUpCount = generatedWarmUpCount
        self.generatedWorkingSetCount = generatedWorkingSetCount
        self.scheduledWorkoutID = scheduledWorkoutID
        self.coachAccountID = coachAccountID
        _entryDate = State(initialValue: resumeSession?.entryDate ?? initialDate ?? Date())
        let savedDefaultGym = previewMode ? nil : WorkoutGym.defaultName(for: clientEmail)
        let initialGym = WorkoutHistoryCopyPlan.initialGym(
            for: seedSession, defaultGym: savedDefaultGym, confirmedGym: confirmedRepeatGym
        )
        _gymName = State(initialValue: resumeSession?.snapshot.gymName
            ?? initialGym.name)
        _didChooseWorkoutGym = State(initialValue: resumeSession?.snapshot.gymWasChosen ?? initialGym.wasChosen)
        _recentGymNames = State(initialValue: previewMode ? [] : WorkoutGym.recent(for: clientEmail))
        _defaultGymName = State(initialValue: savedDefaultGym)
        _hiddenGymNames = State(initialValue: previewMode ? [] : WorkoutGym.hidden(for: clientEmail))
        _offlineSyncStore = ObservedObject(wrappedValue: previewMode ? WorkoutOfflineSyncStore.previewStore()
            : coachAccountID.map { WorkoutOfflineSyncStore.coachStore(accountID: $0) } ?? .shared)
#if DEBUG
        if previewMode { _restTimerStore = State(initialValue: RestTimerStore(notificationScheduler: WorkoutParityPreviewNotifications())) }
#endif
        _exercises = State(initialValue: workout.exercises)
        _drafts = State(initialValue: Self.makeDrafts(
            for: workout.exercises, isGeneratedWorkout: isGeneratedWorkout,
            warmUpCount: generatedWarmUpCount, workingSetCount: generatedWorkingSetCount
        ))
#if DEBUG
        if previewMode && ProcessInfo.processInfo.arguments.contains("--workout-empty-card-audit") {
            var previewExercises = workout.exercises
            if previewExercises.count > 1 {
                let unused = previewExercises[1]
                previewExercises[1] = Exercise(code: unused.code, name: "", prescription: unused.prescription)
            }
            var entries = Self.makeDrafts(for: previewExercises)
            for index in entries.indices where entries[index].exerciseCode == previewExercises.first?.code {
                entries[index].weight = "30"
                entries[index].reps = "8"
                entries[index].isCompleted = ProcessInfo.processInfo.arguments.contains("--workout-empty-card-finish-audit")
            }
            _exercises = State(initialValue: previewExercises)
            _drafts = State(initialValue: entries)
        }
        if previewMode && ProcessInfo.processInfo.arguments.contains("--workout-progression-audit") {
            var entries = Self.makeDrafts(for: workout.exercises, isGeneratedWorkout: isGeneratedWorkout,
                                          warmUpCount: generatedWarmUpCount, workingSetCount: generatedWorkingSetCount)
            if let first = entries.firstIndex(where: { $0.setType == .working }) { entries[first].weight = "41" }
            _drafts = State(initialValue: entries)
        }
#endif
        _groupAssignments = State(initialValue: WorkoutSequencePlanner.inferredAssignments(for: workout))
        let followsWorkoutFormat = seedSession != nil || (isGeneratedWorkout && coachAccountID == nil)
        _customWorkoutFormat = State(
            initialValue: previewFormat ?? (followsWorkoutFormat ? .single : Self.savedCustomWorkoutFormat(for: clientEmail))
        )
        let preferredTitle = resumeSession?.snapshot.workoutTitle ?? initialWorkoutTitle
        _customWorkoutTitle = State(initialValue: preferredTitle == workout.title ? nil : preferredTitle)
    }

    private var workoutContent: some View {
        let split = duoLayout.expandedColumns(leadingFraction: 0.32)
        let cardioGroups = inlineCardioGroups
        let cardioGroupIDs = Set(cardioGroups.map(\.id))
        return HStack(spacing: 0) {
            if usesDuoWorkoutLayout {
                let sidebarWidth = split?.leadingWidth ?? min(310, max(250, duoLayout.measuredWidth - 460))
                duoExerciseSidebar(width: sidebarWidth)
                Color.clear.frame(width: split?.spacing ?? 0)
            }

            ScrollViewReader { scrollProxy in
            ScrollView {
                // Keep numeric set fields mounted while the keyboard changes the
                // viewport. LazyVStack can recycle a focused row during edits and
                // reset the workout's scroll position to the top.
                VStack(alignment: .leading, spacing: 16) {
                    if !isCustomWorkout || !usesCompactWorkoutSetup {
                        workoutSelector
                            .padding(.horizontal, -20)
                    }

                    if embedded {
                        EmbeddedWorkoutHeader(workout: workout)
                    } else if coachAccountID != nil && !isCustomWorkout && workout.format.lowercased() != "mobility" {
                        WorkoutSessionHeader(title: workout.title.fwbWorkoutDisplayTitle)
                    }
                    if coachAccountID == nil && !didLoadSession {
                        ProgressView("Loading saved sets…")
                            .font(FWBFont.subheadline)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityIdentifier("workout.loadingSavedSets")
                    }
                    if commentsExpanded && coachAccountID == nil {
                        WorkoutCommentSummaryCard(store: commentStore, context: commentContext)
                    }
                    if usesCompactWorkoutSetup {
                        clientWorkoutHeading
                        compactWorkoutSetupBar
                    } else {
                        workoutDateCard
                    }

                    if let seedSession {
                        VStack(alignment: .leading, spacing: 4) {
                            Label("Repeating a workout", systemImage: "arrow.clockwise")
                                .font(FWBFont.sized(12).weight(.semibold))
                            Text("Log your sets for this new session.")
                                .font(FWBFont.sized(11))
                            if seedSession.records.contains(where: {
                                ($0.isCardio && $0.resolvedSetType != .timed)
                                    || $0.exerciseCode.caseInsensitiveCompare("WARMUP") == .orderedSame
                            }) {
                                Text("Standalone cardio and session warm-up entries stay in the original log.")
                                    .font(FWBFont.sized(11))
                            }
                        }
                        .foregroundStyle(Color.fwbMuted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("workout.copiedSessionNotice")
                    }

                    if isCustomWorkout && !usesCompactWorkoutSetup {
                        WorkoutParityFormatPicker(selection: customWorkoutFormatBinding)
                        quickWorkoutTitleControl
                    }
                    if coachAccountID != nil {
                        if !isCustomWorkout || !exercises.isEmpty { paritySessionControls }
                    }

                    if coachAccountID != nil && (!isCustomWorkout || !exercises.isEmpty) {
                        Button { sequenceEditorRequest = SequenceEditorRequest() } label: {
                            Label("Organize and Add Exercise", systemImage: "list.bullet")
                        }
                        .buttonStyle(LoggerCompactButtonStyle(electricBlue: true, allowWrap: true))
                        .accessibilityIdentifier("workout.editSequence")
                        .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    clientWorkoutSupplementalSections(cardioGroups: cardioGroups)
                    ForEach(displayedParityGroups.filter { !cardioGroupIDs.contains($0.id) }) { group in
                        parityGroupView(group)
                            .padding(.horizontal, coachAccountID == nil ? -FWBLayout.pagePadding : 0)
                            .dropDestination(for: String.self) { groupIDs, _ in
                                guard let sourceID = groupIDs.first else { return false }
                                return moveParityGroup(from: sourceID, to: group.id)
                            } isTargeted: { targeted in
                                if targeted { reorderTargetGroupID = group.id }
                                else if reorderTargetGroupID == group.id { reorderTargetGroupID = nil }
                            }
                            .overlay {
                                if reorderTargetGroupID == group.id {
                                    RoundedRectangle(cornerRadius: 20)
                                        .stroke(Color.fwbLime, lineWidth: 2)
                                        .allowsHitTesting(false)
                                }
                            }
                            .id("workout.parity.\(group.id)")
                    }
                    if isCustomWorkout {
                        if exercises.isEmpty {
                            firstExerciseCard
                            if coachAccountID != nil { compactWorkoutStartControls }
                        } else {
                            Button { presentExercisePicker() } label: {
                                Label("Add Exercise", systemImage: "plus.circle.fill")
                                    .frame(maxWidth: .infinity, minHeight: 48)
                            }
                            .buttonStyle(FWBSecondaryButtonStyle(accent: .fwbWorkoutAccent))
                            .accessibilityIdentifier("workout.addExercise")
                        }
                    } else {
                        if exercises.isEmpty {
                            if coachAccountID == nil { LoggerEmptyState().padding(.vertical, 18) }
                            else { LoggerEmptyState().fwbCard() }
                        }
                        customExerciseActions
                    }
                    if coachAccountID == nil {
                        restTimerControl.frame(maxWidth: .infinity, alignment: .leading)
                    }
                    VStack(spacing: 10) {
                        if coachAccountID != nil { paritySessionSummary }
                        statusMessage
                    }
                    .id("workout.summary")

                    if let parityMessage {
                        Text(parityMessage).font(FWBFont.footnote)
                            .foregroundStyle(Color.fwbMuted)
                            .accessibilityIdentifier("workout.parity.message")
                    }

                    if !paritySessionStarted && coachAccountID != nil {
                        finishWorkoutButton
                    }
                }
                .disabled(isWorkoutSetEntryLocked)
                .padding(FWBLayout.pagePadding)
                .padding(.bottom, 22)
                .background {
                    if coachAccountID == nil {
                        WorkoutStatusBarScrollGuard().frame(width: 0, height: 0)
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .task(id: firstWorkoutTourScrollTarget) {
                guard let request = firstWorkoutTourScrollTarget else { return }
                let target = request.target
                if request.usesDuo, let id = target.exerciseID(in: drafts), id != duoEffectiveExerciseID {
                    selectExerciseForFirstWorkoutTour(id)
                    await Task.yield()
                    guard !Task.isCancelled else { return }
                }
                if case let .sidebarExercise(id) = target {
                    scrollProxy.scrollTo(FirstWorkoutTourTarget.exercise(id), anchor: .center)
                    return
                }
                guard target != .finish, target != .sidebarAddExercise else { return }
                scrollProxy.scrollTo(target, anchor: .center)
            }
#if DEBUG
            .task {
                if previewMode && ProcessInfo.processInfo.arguments.contains("--workout-empty-card-finish-audit") {
                    try? await Task.sleep(for: .milliseconds(500))
                    scrollRequest = WorkoutScrollRequest(target: "workout.summary")
                }
            }
#endif
            .onChange(of: scrollRequest) { request in
                guard let request else { return }
                withAnimation(.easeInOut(duration: 0.3)) {
                    scrollProxy.scrollTo(request.target,
                        anchor: request.target.hasPrefix("workout.rest.") ? .center : .top)
                }
                scrollRequest = nil
            }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if usesDuoWorkoutLayout && canShowWorkoutRestTimer {
                    WorkoutRestTimerTray(store: restTimerStore)
                }
            }
        }
        .background(Color.fwbBackground.ignoresSafeArea())
    }

    private var canShowWorkoutRestTimer: Bool {
        coachAccountID == nil && parityFinishedAt == nil && !gymNameFocused
            && focusedField == nil && parityFocusedField == nil && completedExercisePrompt == nil
    }

    private var usesDuoWorkoutLayout: Bool {
        coachAccountID == nil && duoLayout.showsExpandedColumns
    }

    private var showsRepsInReserve: Bool {
        coachAccountID == nil && UIDevice.current.userInterfaceIdiom == .pad
    }

    private var duoEffectiveExerciseID: String? {
        if let duoSelectedExerciseID,
           exercises.contains(where: { $0.id == duoSelectedExerciseID }) {
            return duoSelectedExerciseID
        }
        return exercises.first?.id
    }

    private var displayedParityGroups: [WorkoutParityGroup] {
        guard usesDuoWorkoutLayout else { return parityGroups }
        guard let exerciseID = duoEffectiveExerciseID else { return [] }
        return parityGroups.filter { group in
            group.exercises.contains(where: { $0.id == exerciseID })
        }
    }

    private func duoExerciseSidebar(width: CGFloat) -> some View {
        let tourTarget = firstWorkoutTourStep?.target

        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("EXERCISES")
                    .font(FWBFont.sized(12).weight(.bold))
                    .foregroundStyle(Color.fwbHeading)
                Text("\(exerciseNavigationRows.count) in this workout")
                    .font(FWBFont.sized(11))
                    .foregroundStyle(Color.fwbMuted)
            }
            .padding(.horizontal, 14)
            .padding(.top, 16)
            .padding(.bottom, 12)

            ScrollViewReader { sidebarProxy in
                ScrollView {
                    LazyVStack(spacing: 7) {
                        ForEach(exerciseNavigationRows) { row in
                            let selected = row.id == duoEffectiveExerciseID
                            Button {
                                duoSelectedExerciseID = row.id
                                navigationTargetExerciseID = row.id
                                if let exercise = exercises.first(where: { $0.id == row.id }) {
                                    requestedOpenExerciseCode = exercise.code
                                }
                                Task { @MainActor in
                                    await Task.yield()
                                    scrollRequest = WorkoutScrollRequest(target: row.target)
                                }
                            } label: {
                                HStack(spacing: 8) {
                                    Text(row.label)
                                        .font(FWBFont.sized(11).weight(.bold))
                                        .frame(width: 28, height: 28)
                                        .background(Color.fwbSurface, in: RoundedRectangle(cornerRadius: 7))
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(row.title)
                                            .font(FWBFont.sized(12).weight(.semibold))
                                            .lineLimit(2)
                                        if let group = row.group {
                                            Text(group)
                                                .font(FWBFont.sized(10))
                                                .foregroundStyle(Color.fwbMuted)
                                                .lineLimit(1)
                                        }
                                    }
                                    Spacer(minLength: 2)
                                    Text("\(row.completed)/\(row.total)")
                                        .font(FWBFont.sized(10))
                                        .foregroundStyle(Color.fwbMuted)
                                }
                                .foregroundStyle(Color.fwbWarmWhite)
                                .padding(.horizontal, 9)
                                .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                                .background(Color.fwbCard, in: RoundedRectangle(cornerRadius: 11))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 11)
                                        .stroke(selected ? Color.fwbBrandPrimary : Color.fwbLine,
                                                lineWidth: selected ? 2 : 1)
                                }
                            }
                            .buttonStyle(.plain)
                            .disabled(tourTarget != nil)
                            .accessibilityLabel("\(row.title), \(row.completed) of \(row.total) sets complete")
                            .accessibilityIdentifier("workout.duo.exercise.\(row.id)")
                            .firstWorkoutTourAnchor(.sidebarExercise(row.id))
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.bottom, 12)
                }
                .task(id: tourTarget) {
                    guard case let .sidebarExercise(id)? = tourTarget else { return }
                    sidebarProxy.scrollTo(FirstWorkoutTourTarget.sidebarExercise(id), anchor: .center)
                }
            }

            VStack(spacing: 8) {
                Button { presentExercisePicker() } label: {
                    Label("Add exercise", systemImage: "plus")
                        .frame(maxWidth: .infinity, minHeight: 42)
                }
                .buttonStyle(FWBPrimaryButtonStyle())
                .disabled(isWorkoutEntryLocked || previewMode || tourTarget != nil)
                .accessibilityIdentifier("workout.duo.addExercise")
                .firstWorkoutTourAnchor(.sidebarAddExercise)

                HStack(spacing: 8) {
                    Button(role: .destructive) { exitConfirmation = .discard } label: {
                        Image(systemName: "trash")
                            .font(.body.weight(.semibold))
                            .frame(width: 48, height: 50)
                    }
                    .buttonStyle(CompactWorkoutFooterButtonStyle(isSecondary: true))
                    .disabled(isDiscardWorkoutDisabled || tourTarget != nil)
                    .accessibilityLabel("Discard Workout")
                    .accessibilityIdentifier("workout.duo.discard")
                    .accessibilityHidden(tourTarget != nil)

                    CompactWorkoutStartOverButton(isDisabled: isStartOverDisabled) { startOverPrompt = true }

                    Button { parityRequestFinish() } label: {
                        Label("Finish workout", systemImage: "checkmark")
                            .frame(maxWidth: .infinity, minHeight: 42)
                    }
                    .buttonStyle(FWBSecondaryButtonStyle(accent: .fwbWorkoutAccent))
                    .disabled(isFinishWorkoutDisabled || tourTarget != nil)
                    .accessibilityIdentifier("workout.duo.finish")
                    .firstWorkoutTourAnchor(.finish)
                }
            }
            .padding(10)
        }
        .frame(width: width)
        .background(Color.fwbBackground)
        .overlay(alignment: .trailing) { Color.fwbLine.frame(width: 1) }
        .accessibilityIdentifier("workout.duo.sidebar")
    }

    private var waitsForSyncBeforeFinishing: Bool { coachAccountID != nil && isSyncing }

    private var isFinishWorkoutDisabled: Bool {
        let hasSessionWarmUp = coachAccountID == nil && sessionWarmUpExercises.contains(where: \.hasLoggedMetrics)
        return (exercises.isEmpty && !hasSessionWarmUp) || isWorkoutEntryLocked
            || waitsForSyncBeforeFinishing || logStore.state == .loading
    }

    private var finishValidationMessage: String? {
        WorkoutParityModel.finishValidationMessage(
            drafts: drafts, warmUpExercises: sessionWarmUpExercises, allowsWarmUpOnly: coachAccountID == nil
        )
    }

    private var finishWorkoutButton: some View {
        Button {
            parityRequestFinish()
        } label: {
            HStack(spacing: 10) {
                if activeSaveIntent == .finish {
                    ProgressView().tint(.black)
                } else {
                    Image(systemName: "checkmark")
                }
                Text(activeSaveIntent == .finish ? "Finishing…" : "Finish")
            }
        }
        .buttonStyle(FWBPrimaryButtonStyle())
        .disabled(isFinishWorkoutDisabled)
        .accessibilityIdentifier("workout.finish")
    }

    private var floatingWorkoutActionBar: some View {
        CompactWorkoutFooter(
            isFinishing: activeSaveIntent == .finish,
            isFinishDisabled: isFinishWorkoutDisabled,
            isDiscardDisabled: isDiscardWorkoutDisabled,
            isStartOverDisabled: isStartOverDisabled,
            onDiscard: { exitConfirmation = .discard },
            onStartOver: { startOverPrompt = true },
            onFinish: { parityRequestFinish() }
        )
        .disabled(isLeavingWorkout || isWorkoutEntryLocked || logStore.state == .loading)
        .padding(.horizontal, FWBLayout.pagePadding)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        .background {
            LinearGradient(
                colors: [Color.fwbBackground.opacity(0), Color.fwbBackground.opacity(0.96), Color.fwbBackground],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea(edges: .bottom)
        }
    }

    private var nextNumericField: WorkoutLogFocus? {
        guard let focusedField else { return nil }
        let isTimedSet: Bool
        switch focusedField {
        case .weight(let id):
            isTimedSet = entryStyle == .strength && drafts.first(where: { $0.id == id })?.setType == .timed
        default:
            isTimedSet = false
        }
        return WorkoutLogFocus.next(after: focusedField, isTimedSet: isTimedSet)
    }

    private func keyboardLogDraft(id: UUID?, grouped: Bool) -> WorkoutSetDraft? {
        guard coachAccountID == nil, !isWorkoutSetEntryLocked,
              let id, let draft = drafts.first(where: { $0.id == id }),
              !draft.isCompleted else { return nil }
        if grouped {
            guard !queuedParityLogIDs.contains(id),
                  keyboardLogGroup(for: draft) != nil else { return nil }
        } else {
            guard draft.containsEntry,
                  exercises.contains(where: { matches(draft, $0) }) else { return nil }
        }
        return draft
    }

    private func keyboardLogGroup(for draft: WorkoutSetDraft) -> WorkoutParityGroup? {
        parityGroups.first { group in
            group.exercises.contains { WorkoutSequencePlanner.matches(draft, $0) }
        }
    }

    private func logFocusedParitySet() {
        guard let source = parityFocusedField,
              let draft = keyboardLogDraft(id: source.draftID, grouped: true),
              let group = keyboardLogGroup(for: draft) else { return }
        parityLogSet(draft.id, in: group, keyboardFocus: source)
    }

    private func logFocusedStraightSet() {
        guard let draft = keyboardLogDraft(id: focusedField?.numericDraftID, grouped: false),
              let exercise = exercises.first(where: { matches(draft, $0) }) else { return }
        handleSetCompletion(for: exercise, draft: draft, isCompleted: true)
        if drafts.first(where: { $0.id == draft.id })?.isCompleted == true {
            guard entryStyle == .strength else {
                focusedField = nil
                return
            }
            focusedField = switch WorkoutParityModel.nextKeyboardSetField(after: draft.id, groups: parityGroups, drafts: drafts) {
            case .weight(let id): .weight(id)
            case .duration(let id): .duration(id)
            default: nil
            }
        }
    }

    private var straightKeyboardAdjustment: WorkoutParityMetric? {
        guard entryStyle == .strength else { return nil }
        return switch focusedField {
        case .weight: .weight
        case .reps: .reps
        default: nil
        }
    }

    private var parityKeyboardAdjustment: WorkoutParityMetric? {
        guard let field = parityFocusedField, !queuedParityLogIDs.contains(field.draftID),
              let draft = drafts.first(where: { $0.id == field.draftID }) else { return nil }
        return field.keyboardAdjustment(for: draft)
    }

    private func adjustKeyboardValue(_ increasing: Bool) {
        guard coachAccountID == nil, !isWorkoutSetEntryLocked,
              let id = parityFocusedField?.draftID ?? focusedField?.numericDraftID,
              let adjustment = parityFocusedField == nil ? straightKeyboardAdjustment : parityKeyboardAdjustment,
              let index = drafts.firstIndex(where: { $0.id == id }) else { return }
        adjustment.adjustKeyboardValue(in: &drafts[index], increasing: increasing)
        copiedDraftIDs.remove(id)
    }

    private func advanceAfterParityLog(_ loggedID: UUID) {
        guard let logged = drafts.first(where: { $0.id == loggedID && $0.isCompleted }) else { return }
        let next = WorkoutParityModel.nextKeyboardSetField(
            after: loggedID, groups: parityGroups, drafts: drafts, excluding: Set(queuedParityLogIDs)
        )
        guard let next, let draft = drafts.first(where: { $0.id == next.draftID }),
              let exercise = exercises.first(where: { WorkoutSequencePlanner.matches(draft, $0) }) else {
            parityFocusedField = nil
            return
        }
        if !WorkoutSequencePlanner.matches(logged, exercise) {
            pendingParityKeyboardFocus = next
            if usesDuoWorkoutLayout { duoSelectedExerciseID = exercise.id }
        } else {
            focusParityRow(next)
        }
    }

    private func focusParityRow(_ field: WorkoutParityField) {
        pendingParityKeyboardFocus = nil
        parityFocusedField = field
        scrollRequest = WorkoutScrollRequest(target: "workout.parity.draft.\(field.draftID)")
    }

    private func advanceNumericField() {
        guard let nextNumericField else { return }
        focusedField = nextNumericField
    }

    private var nextParityNumericField: WorkoutParityField? {
        guard let parityFocusedField else { return nil }
        let id = parityFocusedField.draftID
        let draft = drafts.first(where: { $0.id == id })
        return WorkoutParityField.next(
            after: parityFocusedField,
            isTimedSet: draft?.setType == .timed,
            canEditRIR: showsRepsInReserve && draft?.canEditRepsInReserve == true && !queuedParityLogIDs.contains(id)
        )
    }

    private func advanceParityNumericField() {
        parityFocusedField = nextParityNumericField
    }

    private var workoutWithReferenceData: some View {
        duoLayout.measuring(workoutContent)
        .onChange(of: exercises) { _, _ in
            refreshEntryReferenceData()
            refreshProgressionRecommendations()
        }
        .onChange(of: suggestedExercises) { _ in refreshEntryReferenceData() }
        .onChange(of: exerciseLibraryStore.exercises) { _ in refreshEntryReferenceData() }
        .onChange(of: suggestionStore.historyNames) { _ in refreshEntryReferenceData() }
        .onChange(of: achievementHistoryStore.sessions) { _, _ in
            refreshEntryReferenceData()
            refreshProgressionRecommendations()
        }
        .task(id: gymName) {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            refreshEntryReferenceData()
        }
        .onAppear {
            refreshEntryReferenceData()
            refreshProgressionRecommendations()
        }
        .onChange(of: didLoadSession) { _, _ in refreshProgressionRecommendations() }
        .onChange(of: gymName) { _, _ in refreshProgressionRecommendations() }
        .onChange(of: progressionReferenceRows) { _, _ in refreshProgressionRecommendations() }
        .onChange(of: fitnessGoals) { _, _ in refreshProgressionRecommendations() }
        .onChange(of: achievementHistoryStore.hasCompleteHistory) { _ in refreshProgressionRecommendations() }
    }

    private var keepsScreenAwake: Bool {
        workoutKeepScreenAwake && coachAccountID == nil && loggerIsVisible
            && clientNavigationTabIsSelected && scenePhase == .active
            && paritySessionStarted && parityFinishedAt == nil
    }

    private var simulatesSlowWorkoutRestore: Bool {
#if DEBUG
        previewMode && ProcessInfo.processInfo.arguments.contains("--workout-slow-restore-audit")
#else
        false
#endif
    }

    private var showsWorkoutBackButton: Bool {
#if DEBUG
        if previewMode && ProcessInfo.processInfo.arguments.contains("--audit-gym-check-in") {
            return coachAccountID == nil
        }
#endif
        return coachAccountID == nil && (!previewMode || simulatesSlowWorkoutRestore)
    }

    private var workoutWithLifecycle: some View {
        workoutWithReferenceData
        .overlay(alignment: .top) {
            if let praiseBanner {
                WorkoutPraiseBanner(item: praiseBanner)
                    .padding(.horizontal, 14)
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(10)
            }
        }
        .animation(.spring(response: 0.34, dampingFraction: 0.82), value: praiseBanner)
        .toolbarBackground(Color.fwbBackground, for: .navigationBar)
        .navigationBarBackButtonHidden(showsWorkoutBackButton)
        .toolbar {
            if showsWorkoutBackButton {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        if !didLoadSession {
                            dismiss()
                        } else if coachAccountID != nil || paritySessionStarted || shouldPersistDraft {
                            exitConfirmation = .leave
                        } else {
                            closeWorkout(returnToWorkouts: false)
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "chevron.left")
                            Text("Back")
                        }
                        .font(FWBFont.subheadline.weight(.semibold))
                        .foregroundStyle(Color.fwbLime)
                    }
                    .disabled(isWorkoutSaveInProgress || isLeavingWorkout)
                    .accessibilityIdentifier("workout.leave")
                }
            }
            if coachAccountID == nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { finishWorkoutLater() } label: {
                        Image(systemName: "tray.and.arrow.down")
                            .font(FWBFont.subheadline.weight(.semibold))
                            .foregroundStyle(Color.fwbLime)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .disabled(isSyncing || paritySavingGroup != nil || logStore.state == .loading || firstWorkoutTourStep != nil)
                    .accessibilityLabel("Finish Later")
                    .accessibilityIdentifier("workout.finishLater")
                    .accessibilityHidden(firstWorkoutTourStep != nil)
                }
            }
        }
        .sheet(item: $exitConfirmation, onDismiss: completeConfirmedExit, content: workoutExitConfirmation)
        .sheet(item: $compactSetupSection, onDismiss: openDeferredWorkoutOption, content: compactWorkoutSetupSheet)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if parityFocusedField != nil {
                WorkoutKeyboardActionBar(
                    adjustment: coachAccountID == nil && !isWorkoutSetEntryLocked ? parityKeyboardAdjustment : nil,
                    adjust: adjustKeyboardValue,
                    showsNext: nextParityNumericField != nil,
                    onNext: advanceParityNumericField,
                    onDone: dismissNumericKeyboard,
                    showsLog: coachAccountID == nil && parityFocusedField?.draftID != nil,
                    canLog: keyboardLogDraft(id: parityFocusedField?.draftID, grouped: true) != nil,
                    onLog: logFocusedParitySet,
                    restTimer: coachAccountID == nil ? restTimerStore : nil
                )
            } else if focusedField != nil {
                WorkoutKeyboardActionBar(
                    adjustment: coachAccountID == nil && !isWorkoutSetEntryLocked ? straightKeyboardAdjustment : nil,
                    adjust: adjustKeyboardValue,
                    showsNext: nextNumericField != nil,
                    onNext: advanceNumericField,
                    onDone: dismissNumericKeyboard,
                    showsLog: coachAccountID == nil && focusedField?.numericDraftID != nil,
                    canLog: keyboardLogDraft(id: focusedField?.numericDraftID, grouped: false) != nil,
                    onLog: logFocusedStraightSet,
                    restTimer: coachAccountID == nil ? restTimerStore : nil
                )
            } else if coachAccountID == nil && parityFinishedAt == nil && !gymNameFocused && !usesDuoWorkoutLayout {
                VStack(spacing: 0) {
                    floatingWorkoutActionBar
                        .accessibilityHidden(firstWorkoutTourStep != nil)
                        .allowsHitTesting(firstWorkoutTourStep == nil)
                    if canShowWorkoutRestTimer {
                        WorkoutRestTimerTray(store: restTimerStore)
                    }
                }
            }
        }
        .task(id: dateString) { await refreshAutoShareFinish() }
        .task(id: dateString) {
            didLoadSession = false
            canPrefillCheckInGym = false
            if seedSession == nil { didChooseWorkoutGym = false }
            collapsedCompletedGroups.removeAll()
            restoredPersistenceToken = nil
            restSecondsOverridesByExerciseCode = [:]
            sessionWarmUpExercises = []
#if DEBUG
            if simulatesSlowWorkoutRestore {
                do { try await Task.sleep(for: .seconds(15)) } catch { return }
            }
#endif
            let restoredActiveWorkout = restoreActiveWorkout()
            if !restoredActiveWorkout {
                if previewMode && seedSession == nil { canPrefillCheckInGym = true }
                else { await loadSavedSets() }
            }
            guard !Task.isCancelled else { return }
            prepareParitySession(addMissingWarmUps: !restoredActiveWorkout)
            prefillGymFromCheckIn()
            lastAutosavedPersistenceToken = draftPersistenceToken
            didLoadSession = true
            if opensExerciseLog && !didOpenInitialExerciseLog {
                didOpenInitialExerciseLog = true
                if let first = exercises.first {
                    duoSelectedExerciseID = first.id
                    requestedOpenExerciseCode = first.code
                    if inlineCardioGroups.contains(where: { $0.exercises.contains(first) }) {
                        scrollRequest = WorkoutScrollRequest(target: "workout.inlineCardio")
                    } else if let group = parityGroups.first(where: { $0.exercises.contains(first) }) {
                        scrollRequest = WorkoutScrollRequest(target: "workout.parity.\(group.id)")
                    }
                }
            }
            refreshEntryReferenceData()
            if !previewMode { publishWatchWorkout() }
        }
        .task(id: "resume|\(draftPersistenceTaskID)|\(customWorkoutFormat.rawValue)|\(parityEnergyBefore ?? -1)|\(parityEnergyAfter ?? -1)") {
            guard didLoadSession, paritySessionStarted else { return }
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            persistActiveWorkout()
        }
        .task(id: draftPersistenceTaskID) {
            guard !previewMode, didLoadSession else { return }
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            publishWatchWorkout()
        }
        .task(id: commentContext) {
            guard !previewMode, coachAccountID == nil else { return }
            await commentStore.refresh(context: commentContext)
        }
        .task(id: "\(isAutosaving)-\(isSyncing)-\(paritySavingGroup ?? "")") {
            guard !previewMode, didLoadSession, !isAutosaving, !isSyncing,
                  paritySavingGroup == nil else { return }
            publishWatchWorkout()
        }
        .task(id: draftPersistenceTaskID) {
            guard !previewMode, didLoadSession,
                  draftRecoveryToken != restoredPersistenceToken else { return }
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled, !isLeavingWorkout else { return }

            if shouldPersistDraft {
                await offlineSyncStore.persistDraft(
                    email: clientEmail,
                    sessionID: sessionID,
                    workoutTemplateID: workout.id,
                    workoutTitle: workout.title,
                    gymName: gymName,
                    gymWasChosen: didChooseWorkoutGym,
                    entryDate: dateString,
                    exercises: exercises,
                    drafts: drafts,
                    groupAssignments: groupAssignments,
                    restTimerOverrides: restSecondsOverridesByExerciseCode,
                    warmUpExercises: sessionWarmUpExercises,
                    baseRemoteUpdatedAt: baseRemoteUpdatedAt
                )
            } else {
                await offlineSyncStore.discardDraft(
                    email: clientEmail,
                    workoutTitle: workout.title,
                    entryDate: dateString
                )
            }
        }
        .onChange(of: draftPersistenceToken) { token in
            if didLoadSession, paritySessionStarted, parityFinishedAt == nil, coachAccountID == nil {
                activeWorkoutStore?.recordActivity(sessionID: sessionID)
            }
            guard seedSession != nil, didLoadSession,
                  let seedBaselineToken, token != seedBaselineToken else { return }
            seededCopyWasEdited = true
        }
        .task(id: autosaveTaskID) {
            guard !previewMode, didLoadSession,
                  shouldAutosaveProgress,
                  draftPersistenceToken != lastAutosavedPersistenceToken else { return }
            try? await Task.sleep(nanoseconds: 1_250_000_000)
            guard !Task.isCancelled,
                  shouldAutosaveProgress else { return }
            await autosaveProgress(expectedToken: draftPersistenceToken)
        }
        .task {
            guard !previewMode else { return }
            await suggestionStore.load(email: clientEmail)
        }
        .task {
            guard !previewMode else { return }
            await exerciseLibraryStore.loadIfNeeded()
        }
        .task {
            guard !previewMode else { return }
            await achievementHistoryStore.loadIfNeeded(email: clientEmail)
        }
        .onAppear {
            loggerIsVisible = true
            if didLoadSession { _ = restoreActiveWorkout() }
            if !previewMode, didLoadSession { publishWatchWorkout() }
            publishLoggerVisibility(true)
        }
        .onDisappear {
            loggerIsVisible = false
            entryReferenceRefresh?.cancel()
            progressionRefresh?.cancel()
            if !previewMode, coachAccountID == nil {
                WorkoutSystemFeatures.shared.endWorkoutActivity(sessionID: sessionID)
            }
            WorkoutScreenAwake.update(for: activeWorkoutOwner, isActive: false)
            persistActiveWorkout()
            if !previewMode { AppleCompanionCoordinator.shared.detachLogger(sessionID: sessionID.uuidString.lowercased()) }
            publishLoggerVisibility(false)
        }
        .onChange(of: keepsScreenAwake) { _, enabled in
            WorkoutScreenAwake.update(for: activeWorkoutOwner, isActive: enabled)
        }
        .onChange(of: clientNavigationTabIsSelected) { selected in
            if !selected { persistActiveWorkout() }
            if selected {
                _ = restoreActiveWorkout()
                if didLoadSession { prefillGymFromCheckIn() }
                if !previewMode, didLoadSession { publishWatchWorkout() }
                publishLoggerVisibility(true)
            }
        }
        .onChange(of: workoutGymCheckIn.todayVisit) { _, _ in
            if didLoadSession { prefillGymFromCheckIn() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .fwbWorkoutGymSelectedAtCheckIn), perform: applyWorkoutCheckIn)
        .onChange(of: scenePhase) { phase in
            if phase != .active { persistActiveWorkout() }
            guard phase == .active, !previewMode else { return }
            Task {
                await exerciseLibraryStore.reload()
                await offlineSyncStore.retryPending()
                if coachAccountID == nil { await commentStore.refresh(context: commentContext) }
            }
        }
        .onChange(of: achievementHistoryStore.state) { state in
            guard let exerciseID = pendingHistoryCopyExerciseID else { return }
            switch state {
            case .loaded:
                if let exercise = exercises.first(where: { $0.id == exerciseID }) {
                    scheduleHistoryCopyPrompt(for: exercise)
                } else {
                    pendingHistoryCopyExerciseID = nil
                }
            case .failed:
                pendingHistoryCopyExerciseID = nil
            case .idle, .loading:
                break
            }
        }
    }

    private var canShowFirstWorkoutTour: Bool {
        coachAccountID == nil && loggerIsVisible && clientNavigationTabIsSelected && didLoadSession
            && parityFinishedAt == nil && exerciseEditorRequest == nil
            && focusedField == nil && parityFocusedField == nil && !gymNameFocused
    }

    private var canOfferFirstWorkoutTour: Bool {
        guard canShowFirstWorkoutTour, !offeredFirstWorkoutTour, seedSession == nil, resumeSession == nil,
              isCustomWorkout || exercises.contains(where: { !$0.name.isEmpty }) else { return false }
#if DEBUG
        if isFirstWorkoutTourAudit { return true }
#endif
        return !previewMode && achievementHistoryStore.hasCompleteHistory && achievementHistoryStore.sessions.isEmpty
            && !drafts.contains(where: \.isCompleted)
    }

    private var isFirstWorkoutTourAudit: Bool {
#if DEBUG
        previewMode && ProcessInfo.processInfo.arguments.contains("--first-workout-tour-audit")
#else
        false
#endif
    }

    private var firstWorkoutTourKey: String {
        "firstWorkoutTour.seen.\(clientEmail.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())"
    }

    private var firstWorkoutTourSteps: [FirstWorkoutTourStep] {
        guard firstWorkoutTourIndex != nil else { return [] }
        return FirstWorkoutTourStep.steps(exercises: exercises, drafts: drafts, usesDuo: usesDuoWorkoutLayout,
                                          showsRepsInReserve: showsRepsInReserve)
    }

    private var firstWorkoutTourScrollTarget: FirstWorkoutTourScrollTarget? {
        firstWorkoutTourStep.map { FirstWorkoutTourScrollTarget(target: $0.target, usesDuo: usesDuoWorkoutLayout) }
    }

    private var firstWorkoutTourStep: FirstWorkoutTourStep? {
        guard canShowFirstWorkoutTour, let index = firstWorkoutTourIndex else { return nil }
        let steps = firstWorkoutTourSteps
        return steps.indices.contains(index) ? steps[index] : nil
    }

    private var workoutWithFirstWorkoutTour: some View {
        let step = firstWorkoutTourStep

        return workoutWithLifecycle
            .environment(\.firstWorkoutTourTarget, step?.target)
            .accessibilityHidden(step != nil)
            .overlayPreferenceValue(FirstWorkoutTourAnchorKey.self) { anchor in
                if let step, let index = firstWorkoutTourIndex {
                    FirstWorkoutTourOverlay(
                        step: step, number: index + 1, total: firstWorkoutTourSteps.count, anchor: anchor,
                        onBack: { firstWorkoutTourIndex = max(0, index - 1) },
                        onNext: { advanceFirstWorkoutTour(from: step, index: index) },
                        onSkip: { finishFirstWorkoutTour() }
                    )
                }
            }
            .task(id: canOfferFirstWorkoutTour) {
                guard canOfferFirstWorkoutTour else { return }
                offeredFirstWorkoutTour = true
                if isFirstWorkoutTourAudit || !UserDefaults.standard.bool(forKey: firstWorkoutTourKey) {
                    firstWorkoutTourIndex = 0
                }
            }
    }

    private func advanceFirstWorkoutTour(from step: FirstWorkoutTourStep, index: Int) {
        if step.target.opensExercisePicker {
            presentExercisePicker()
        } else if index + 1 < firstWorkoutTourSteps.count {
            firstWorkoutTourIndex = index + 1
        } else {
            finishFirstWorkoutTour(returnToStart: true)
        }
    }

    private func finishFirstWorkoutTour(returnToStart: Bool = false) {
        if returnToStart, let id = firstWorkoutTourSteps.first?.target.exerciseID(in: drafts) {
            if usesDuoWorkoutLayout { selectExerciseForFirstWorkoutTour(id) }
            scrollRequest = WorkoutScrollRequest(target: "workout.parity.exercise.\(id)")
        }
        if !isFirstWorkoutTourAudit { UserDefaults.standard.set(true, forKey: firstWorkoutTourKey) }
        firstWorkoutTourIndex = nil
    }

    private func selectExerciseForFirstWorkoutTour(_ id: String) {
        guard let exercise = exercises.first(where: { $0.id == id }) else { return }
        duoSelectedExerciseID = id
        requestedOpenExerciseCode = exercise.code
    }

    var body: some View {
        workoutWithFirstWorkoutTour
        .sheet(isPresented: $isEditingWorkoutTitle) {
            NavigationStack {
                Form {
                    TextField("Workout title", text: $titleDraft)
                        .textInputAutocapitalization(.words)
                        .autocorrectionDisabled(false)
                        .accessibilityIdentifier("workout.titleEditor.field")
                    Button("Use Muscle Based Title") {
                        customWorkoutTitle = nil
                        isEditingWorkoutTitle = false
                    }
                }
                .scrollContentBackground(.hidden)
                .background(Color.fwbBackground)
                .fwbInlinePageTitle(Text("Workout Title"))
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { isEditingWorkoutTitle = false }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") {
                            let cleaned = titleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !cleaned.isEmpty { customWorkoutTitle = String(cleaned.prefix(80)) }
                            isEditingWorkoutTitle = false
                        }
                        .disabled(titleDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
            .presentationDetents([.medium])
        }
        .sheet(item: $exerciseEditorRequest, onDismiss: { pendingSlotAssignment = nil }) { request in
            ExercisePickerSheet(
                request: request,
                suggestions: suggestionNames,
                suggestionMuscleLabels: entryReferenceData.suggestionMuscleLabels,
                approvedExercises: pickerApprovedExercises,
                recentNames: parityHistory.sorted { $0.entryDate > $1.entryDate }
                    .flatMap { session in
                        var seen: Set<String> = []
                        return session.exercises.map(\.name).filter {
                            shouldSuggestExercise($0) && seen.insert(ExerciseNameIdentity.key(for: $0)).inserted
                        }
                    },
                groupFormat: isCustomWorkout ? customWorkoutFormat : .single,
                existingGroupExercises: pendingSlotAssignment.map { assignment in
                    exercises.filter { groupAssignments[$0.id]?.id == assignment.id && !$0.name.isEmpty }
                        .map(\.name)
                } ?? [],
                minimumCount: pickerMinimumCount(for: request),
                allowsFormatChange: isCustomWorkout && coachAccountID != nil,
                prefersPopularExercises: coachAccountID == nil,
                onFormatChange: { format in
                    updateCustomWorkoutFormat(format)
                    pendingSlotAssignment = WorkoutSequencePlanner.firstIncompleteCustomGroup(
                        for: format, exercises: exercises, assignments: groupAssignments
                    )
                    return ExercisePickerGroupContext(
                        existingGroupExercises: pendingSlotAssignment.map { assignment in
                            exercises.filter { groupAssignments[$0.id]?.id == assignment.id && !$0.name.isEmpty }
                                .map(\.name)
                        } ?? [],
                        minimumCount: pickerMinimumCount(for: request)
                    )
                }
            ) { exerciseNames in
                applyExerciseEdits(request, exerciseNames: exerciseNames)
            }
        }
        .sheet(isPresented: $isPickingWarmUpExercises) {
            ExercisePickerSheet(
                request: ExerciseEditorRequest(mode: .add(.currentGroup)),
                suggestions: suggestionNames, suggestionMuscleLabels: entryReferenceData.suggestionMuscleLabels,
                approvedExercises: pickerApprovedExercises, recentNames: [],
                groupFormat: .single, existingGroupExercises: [], minimumCount: 1,
                allowsFormatChange: false, isForWarmUp: true,
                onFormatChange: { _ in ExercisePickerGroupContext(existingGroupExercises: [], minimumCount: 1) }
            ) { names in
                var existing = Set(sessionWarmUpExercises.map { ExerciseNameIdentity.key(for: $0.name) })
                for name in names where existing.insert(ExerciseNameIdentity.key(for: name)).inserted {
                    sessionWarmUpExercises.append(WorkoutWarmUpExercise(name: name))
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("fwbWorkoutExerciseListRequested"))) { _ in
            guard clientNavigationTabIsSelected, !exercises.isEmpty else { return }
            focusedField = nil
            exerciseNavigationRequest = ExerciseNavigationRequest()
        }
        .sheet(item: $exerciseNavigationRequest, onDismiss: {
            if pendingAddExerciseFromNavigation {
                pendingAddExerciseFromNavigation = false
                presentExercisePickerAfterSheetDismissal()
            }
            if pendingFinishWorkoutFromNavigation {
                pendingFinishWorkoutFromNavigation = false
                parityRequestFinish()
            }
            if let target = pendingNavigationTarget {
                pendingNavigationTarget = nil
                Task { @MainActor in
                    // Let the sheet finish closing before resolving the target's scroll position.
                    try? await Task.sleep(for: .milliseconds(150))
                    guard clientNavigationTabIsSelected else { return }
                    scrollRequest = WorkoutScrollRequest(target: target)
                }
            }
        }) { _ in
            WorkoutExerciseNavigationSheet(
                rows: exerciseNavigationRows,
                exercises: $exercises,
                assignments: $groupAssignments,
                onSelect: { row in
                    navigationTargetExerciseID = row.id
                    if usesDuoWorkoutLayout { duoSelectedExerciseID = row.id }
                    pendingNavigationTarget = row.target
                },
                onAddExercise: { pendingAddExerciseFromNavigation = true },
                onRename: { row, name in
                    guard let exercise = exercises.first(where: { $0.id == row.id }) else { return }
                    renameExercise(code: exercise.code, to: name.fwbTitleCased)
                },
                onFinishWorkout: { pendingFinishWorkoutFromNavigation = true },
                isFinishing: isWorkoutEntryLocked,
                canEdit: !isWorkoutEntryLocked && !previewMode
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $isReorderingExercises) {
            WorkoutExerciseReorderSheet(groups: parityGroups) { reordered in
                exercises = reordered
            }
        }
        .sheet(item: $sequenceEditorRequest, onDismiss: {
            if pendingAddExerciseFromSequence {
                pendingAddExerciseFromSequence = false
                presentExercisePickerAfterSheetDismissal()
            }
        }) { _ in
            WorkoutSequenceEditorView(
                exercises: $exercises,
                assignments: $groupAssignments,
                onAddExercise: { pendingAddExerciseFromSequence = true },
                onRemoveExercise: deleteExercise
            )
        }
        .sheet(item: $formCheckContext) { context in
            FormCheckSubmissionSheet(context: context, clientEmail: clientEmail)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: Binding(
            get: { completionCelebration != nil },
            set: { if !$0 { completionCelebration = nil } }
        )) {
            if let celebration = completionCelebration {
                WorkoutCelebrationView(celebration: celebration, showsAnalysis: coachAccountID == nil) {
                    if !embedded {
                        dismiss()
                    }
                }
                .presentationDetents([.large])
                .presentationDragIndicator(.hidden)
            }
        }
        .sheet(item: $historyCopyPrompt) { request in
            WorkoutHistoryCopyPromptView(request: request) { source in
                copyLastWorkout(source, to: request.exercise)
            }
            .presentationDetents([.large])
            .presentationDragIndicator(.hidden)
        }
        .sheet(item: $parityPRHistory) { request in
            WorkoutPRHistorySheet(request: request) { exercise, record in
                guard (request.gymName == nil) == (selectedRecordGym == nil),
                      WorkoutGym.matches(request.gymName, selectedGym: selectedRecordGym),
                      WorkoutGym.matches(record.gymName, selectedGym: selectedRecordGym) else { return }
                parityUseHistory(record, for: exercise, group: request.group, round: request.round)
            }
        }
        .sheet(item: $parityPRLoad) { request in
            WorkoutPRLoadSheet(request: request) { weight in applyPRWeight(weight, request: request) }
        }
        .sheet(item: $parityExercise) { exercise in parityExerciseDetails(exercise) }
        .sheet(item: $parityHistoryExercise) { exercise in
            NavigationStack {
                WorkoutExerciseHistoryScreen(exerciseName: exercise.name, sessions: loggerRecordHistory,
                    exerciseIdentity: entryReferenceData.exerciseIdentity)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Done") { parityHistoryExercise = nil }
                        }
                    }
            }
        }
        .sheet(item: $parityMediaRequest) { request in
            ExerciseMediaViewer(request: request)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(item: $progressionExercise) { exercise in
            WorkoutProgressionSettings(exercise: exercise,
                plannedSets: drafts.filter { matches($0, exercise) && $0.setType == .working }.count) { config in
                guard let index = exercises.firstIndex(where: { $0.id == exercise.id }) else { return }
                exercises[index] = Exercise(code: exercise.code, name: exercise.name,
                    prescription: "\(config.plannedSets) × \(config.repMin)–\(config.repMax)",
                    rest: exercise.rest, instructions: exercise.instructions, video: exercise.video,
                    progression: config)
                refreshProgressionRecommendations()
            }
        }
        .sheet(item: $parityCalculator) { kind in
            WorkoutCalculatorSheet(
                kind: kind,
                exerciseName: parityCalculatorExercise?.name ?? "Exercise",
                suggestedWorkingWeight: parityCalculatorSources.first?.weight ?? 0,
                suggestedReps: parityCalculatorSources.first?.reps ?? 0,
                oneRepMaxSources: parityCalculatorSources,
                recommendedRepRange: parityCalculatorExercise.flatMap {
                    WorkoutProgressionIntegration.recommendedRepRange(for: $0, drafts: drafts)
                },
                onUseRecommendedWeight: { weight, exerciseName in
                    applyRecommendedWeight(weight, toExerciseNamed: exerciseName)
                }
            ) { weights in
                if let exercise = parityCalculatorExercise { insertWarmUps(weights, for: exercise) }
            }
        }
        .alert("Reset this workout?", isPresented: $parityResetPrompt) {
            Button("Reset Workout", role: .destructive) { parityReset() }
                .accessibilityIdentifier("workout.confirmReset")
            Button("Cancel", role: .cancel) {}
        } message: { Text("This clears entered sets in the current draft. Saved workout history stays unchanged.") }
        .alert("Start this workout over?", isPresented: $startOverPrompt) {
            Button("Start Over", role: .destructive) { startOverWorkout() }
                .accessibilityIdentifier("workout.confirmStartOver")
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes warm-up, cardio, exercises, and set entries from this workout. Your gym stays selected.")
        }
        .alert(
            "Exercise Complete",
            isPresented: Binding(
                get: { completedExercisePrompt != nil },
                set: { if !$0 { completedExercisePrompt = nil } }
            ),
            presenting: completedExercisePrompt
        ) { prompt in
            Button("Add Another Set") { resolveCompletedExercise(prompt, addSet: true) }
                .accessibilityIdentifier("workout.addAnotherSet")
            Button("Finish Exercise") { resolveCompletedExercise(prompt, addSet: false) }
                .accessibilityIdentifier("workout.finishExercise")
        } message: { prompt in
            Text("All sets for \(prompt.exerciseName) are logged.")
        }
        .onChange(of: completedExercisePrompt) { _, prompt in
            if prompt == nil { logNextQueuedParitySet() }
        }
        .alert("Finish this workout?", isPresented: $parityFinishPrompt) {
            Button("Finish Workout") { parityRequestFinish(confirmed: true) }
                .accessibilityIdentifier("workout.confirmFinish")
            if autoShareFinishDecision != nil {
                Button("Finish privately") { parityRequestFinish(confirmed: true, keepPrivate: true) }
                    .accessibilityIdentifier("workout.finishPrivately")
            }
            Button("Keep Logging", role: .cancel) {}
        } message: {
            Text(autoShareFinishDecision == nil
                 ? "Save this workout to Logs and end the session?"
                 : "Save to Logs and share a generic completion, or finish privately without sharing.")
        }
        .sheet(isPresented: Binding(
            get: { parityEditingSet != nil },
            set: { if !$0 { parityEditingSet = nil } }
        )) {
            WorkoutLoggerActionSheet(title: "Set options", onCancel: { parityEditingSet = nil }) {
                if let id = parityEditingSet,
                   let row = drafts.first(where: { $0.id == id }),
                   let exercise = exercises.first(where: { $0.code == row.exerciseCode }) {
                    if exercise.code != "CARDIO" {
                        ForEach(WorkoutSetType.allCases, id: \.self) { type in
                            Button(type.title) {
                                updateSetType(type, for: id, in: exercise)
                                parityEditingSet = nil
                            }
                            .buttonStyle(WorkoutLoggerSheetButtonStyle())
                        }
                    }
                    Button(role: .destructive) {
                        deleteSet(id, from: exercise)
                        parityEditingSet = nil
                    } label: {
                        Label("Delete set", systemImage: "trash")
                    }
                    .buttonStyle(WorkoutLoggerSheetButtonStyle(kind: .destructive))
                    .accessibilityIdentifier("workout.deleteEditingSet")
                }
            }
            .presentationDetents([.large])
        }
        .confirmationDialog(
            "Replace entered set values?",
            isPresented: Binding(get: { pendingGroupedCopyID != nil }, set: { if !$0 { pendingGroupedCopyID = nil } }),
            titleVisibility: .visible
        ) {
            Button("Copy Previous Set") {
                if let id = pendingGroupedCopyID,
                   let draft = drafts.first(where: { $0.id == id }),
                   let exercise = exercises.first(where: { matches(draft, $0) }) {
                    copyPreviousSet(id, for: exercise)
                }
                pendingGroupedCopyID = nil
            }
            Button("Cancel", role: .cancel) { pendingGroupedCopyID = nil }
        } message: {
            Text("This set will use the previous set’s values and remain editable and incomplete.")
        }
        .confirmationDialog(
            pendingSwipedSetDeletion?.isWarmUp == true ? "Delete warm-up set?" : "Delete set?",
            isPresented: Binding(
                get: { pendingSwipedSetDeletion != nil },
                set: { if !$0 { pendingSwipedSetDeletion = nil } }
            ),
            titleVisibility: .visible,
            presenting: pendingSwipedSetDeletion
        ) { draft in
            Button(draft.isWarmUp ? "Delete Warm-Up Set" : "Delete Set", role: .destructive) {
                if !isWorkoutEntryLocked, !queuedParityLogIDs.contains(draft.id),
                   let exercise = exercises.first(where: { $0.code == draft.exerciseCode }) {
                    deleteSet(draft.id, from: exercise)
                }
                pendingSwipedSetDeletion = nil
            }
            Button("Cancel", role: .cancel) { pendingSwipedSetDeletion = nil }
        } message: { _ in
            Text("This removes the set from the current workout.")
        }
        .confirmationDialog(
            "Remove exercise?",
            isPresented: Binding(
                get: { pendingExerciseRemoval != nil },
                set: { isPresented in
                    if !isPresented {
                        pendingExerciseRemoval = nil
                    }
                }
            ),
            titleVisibility: .visible
        ) {
            Button("Remove Exercise", role: .destructive) {
                if let exercise = pendingExerciseRemoval {
                    deleteExercise(exercise)
                }
                pendingExerciseRemoval = nil
            }
            Button("Cancel", role: .cancel) {
                pendingExerciseRemoval = nil
            }
        } message: {
            Text("This removes the exercise and its current set entries from this workout only. The original program stays unchanged.")
        }
    }

    private func dismissNumericKeyboard() {
        pendingParityKeyboardFocus = nil
        focusedField = nil
        parityFocusedField = nil
        UIApplication.shared.sendAction(
            #selector(UIResponder.resignFirstResponder),
            to: nil,
            from: nil,
            for: nil
        )
    }

    private var workoutDateCard: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 14) {
                    workoutDatePicker
                    webSyncLabel
                }
            } else {
                HStack(spacing: 14) {
                    workoutDatePicker
                    Spacer(minLength: 8)
                    webSyncLabel
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color.fwbCard, in: RoundedRectangle(cornerRadius: FWBLayout.controlRadius))
        .overlay { RoundedRectangle(cornerRadius: FWBLayout.controlRadius).stroke(Color.fwbLine, lineWidth: 1) }
    }

    private var workoutDatePicker: some View {
        HStack(spacing: 8) {
            Image(systemName: "calendar")
                .font(FWBFont.headline)
                .foregroundStyle(Color.fwbMuted)
                .frame(width: 30, height: 40)

            VStack(alignment: .leading, spacing: 3) {
                Text("Date")
                    .font(FWBFont.footnote.bold())
                    .tracking(0.8)
                    .foregroundStyle(Color.fwbMuted)
                DatePicker("Date", selection: workoutDateBinding, in: ...Date(), displayedComponents: .date)
                    .labelsHidden()
                    .tint(Color.fwbLime)
            }
        }
    }

    private var workoutDateBinding: Binding<Date> {
        Binding(get: { entryDate }, set: { date in
            persistActiveWorkout()
            paritySessionStarted = false
            parityFinishedAt = nil
            entryDate = date
        })
    }

    private var webSyncLabel: some View {
        VStack(alignment: .trailing, spacing: 3) {
            Label(
                seedSession != nil && !seededCopyWasEdited ? "DRAFT READY" : (isAutosaving ? "AUTOSAVING…" : "AUTOSAVE ON"),
                systemImage: isAutosaving ? "arrow.triangle.2.circlepath" : "checkmark.circle.fill"
            )
            .font(FWBFont.footnote.bold())
            .foregroundStyle(Color.fwbLime)

            Text(seedSession != nil && !seededCopyWasEdited ? "EDIT TO AUTOSAVE" : "WEB + IPHONE")
                .font(FWBFont.caption2.weight(.semibold))
                .foregroundStyle(Color.fwbMuted)
        }
        .accessibilityElement(children: .combine)
    }

    private var paritySessionSummary: some View {
        let working = drafts.filter { !$0.isWarmUp && !$0.exerciseName.isEmpty }
        let completed = working.filter(\.isCompleted)
        let reps: Double = completed.filter { $0.setType.countsTowardWorkingMetrics }.reduce(0.0) { $0 + $1.repsValue }
        let volume: Double = completed.reduce(0.0) { $0 + $1.volume }
        let seconds: Double = completed.filter { $0.setType == .timed }.reduce(0.0) { $0 + $1.durationValue }
        return WorkoutSessionSummary(entryStyle: entryStyle, exerciseCount: exercises.filter { !$0.name.isEmpty }.count,
            completedSets: completed.count, totalSets: working.count, totalReps: reps, totalVolume: volume, totalTimedSeconds: seconds)
    }

    private var parityGroups: [WorkoutParityGroup] {
        WorkoutParityModel.groups(exercises: exercises, assignments: groupAssignments)
    }

    private var inlineCardioGroups: [WorkoutParityGroup] {
        guard coachAccountID == nil else { return [] }
        return parityGroups.filter { group in
            group.exercises.count == 1 && group.exercises.first?.code.uppercased() == "CARDIO"
        }
    }

    @ViewBuilder
    private func clientWorkoutSupplementalSections(cardioGroups: [WorkoutParityGroup]) -> some View {
        if coachAccountID == nil {
            if !sessionWarmUpExercises.isEmpty {
                WorkoutWarmUpSection(exercises: $sessionWarmUpExercises,
                    canEdit: canAddWorkoutWarmUp, addExercises: openWarmUpPicker)
            }
            if !cardioGroups.isEmpty {
                WorkoutInlineCardioSection(hasCardio: true, canEdit: false, summary: inlineCardioSummary, onLog: { _ in }) {
                    ForEach(cardioGroups) { group in
                        parityGroupView(group).id("workout.parity.\(group.id)")
                    }
                }
                .id("workout.inlineCardio")
            }
        }
    }

    private var hasCardioExercise: Bool {
        exercises.contains { $0.code.uppercased() == "CARDIO" }
    }

    private var inlineCardioSummary: String? {
        guard let exercise = inlineCardioGroups.first?.exercises.first else { return nil }
        let seconds = drafts.filter { matches($0, exercise) && $0.isCompleted }.reduce(0) { $0 + $1.durationValue }
        guard seconds > 0 else { return exercise.name }
        let time = Duration.seconds(seconds).formatted(.units(allowed: [.minutes, .seconds], width: .abbreviated))
        return "\(exercise.name) · \(time)"
    }

    private var canLogInlineCardio: Bool {
        coachAccountID == nil && !hasCardioExercise && !isWorkoutEntryLocked
            && !isLeavingWorkout && parityFinishedAt == nil && logStore.completedAt == nil
    }

    private func logInlineCardio(_ entry: WorkoutInlineCardioEntry, draft: WorkoutSetDraft) -> Bool {
        guard canLogInlineCardio, WorkoutParityModel.validationMessage(for: draft) == nil else { return false }
        let exercise = entry.exercise
        let group = WorkoutParityModel.groups(exercises: [exercise], assignments: [:]).first
        guard let group, parityStart() else { return false }
        exercises.append(exercise)
        drafts.append(draft)
        parityLogSet(draft.id, in: group)
        return true
    }

    private var usesCompactWorkoutSetup: Bool {
        coachAccountID == nil
    }

    private var isHistoryCopy: Bool {
        !hasStartedOver && (seedSession != nil || workout.focus.hasPrefix(WorkoutHistoryCopyPlan.focusPrefix))
    }

    private var usesWorkoutRestDefault: Bool {
        usesCompactWorkoutSetup
    }

    private func effectiveRestSeconds(for exerciseCode: String) -> Int? {
        var defaultSeconds = usesWorkoutRestDefault ? workoutDefaultRestSeconds : 0
        if ExploreRoutinePrograms.sportRoutineIDs.contains(workout.id),
           let prescription = exercises.first(where: { $0.code == exerciseCode })?.rest,
           !prescription.isEmpty {
            defaultSeconds = RestDurationParser.seconds(from: prescription, defaultSeconds: defaultSeconds)
        }
        return WorkoutRestTimerPreference.effectiveSeconds(
            override: restSecondsOverridesByExerciseCode[exerciseCode],
            currentDefault: defaultSeconds
        )
    }

    private var workoutShareFormat: WorkoutShareFormat {
        if isCustomWorkout {
            switch customWorkoutFormat {
            case .single: return .straightSets
            case .superset: return .superset
            case .circuit: return .circuit
            }
        }
        switch workout.format.lowercased() {
        case "superset": return .superset
        case "circuit": return .circuit
        case "mobility": return .mobility
        default: return .straightSets
        }
    }

    private var compactWorkoutFormatTitle: String { workoutShareFormat.title }

    private var clientWorkoutHeading: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(compactWorkoutFormatTitle.uppercased())
                .font(FWBFont.caption.weight(.bold))
                .tracking(1)
                .foregroundStyle(Color.fwbWorkoutAccent)
            if !embedded {
                Text(workoutLogTitle.fwbWorkoutDisplayTitle.fwbTitleCased)
                    .fwbPageTitleHighlight()
                    .font(FWBFont.title.weight(.bold))
                    .foregroundStyle(Color.fwbWarmWhite)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var compactWorkoutSetupBar: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            compactSetupButton(WorkoutGym.cleaned(gymName) ?? "Set Gym", icon: "mappin", section: .gym)
            compactSetupButton("Workout Options", icon: "slider.horizontal.3", section: .options)
        }
        .frame(maxWidth: .infinity)
        .accessibilityIdentifier("workout.compactSetup")
    }

    private func compactWorkoutSetupSheet(_ section: CompactSetupSection) -> some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    switch section {
                    case .gym: workoutGymCard
                    case .options: workoutOptionsContent
                    }
                }
                .padding(FWBLayout.pagePadding)
            }
            .background(Color.fwbBackground)
            .fwbInlinePageTitle(Text(section.title))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { compactSetupSection = nil }
                }
            }
        }
        .presentationDetents([.large])
    }

    private var workoutOptionsContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            if isCustomWorkout {
                compactWorkoutFormatChoices
            } else {
                Label(compactWorkoutFormatTitle, systemImage: "square.stack.3d.up")
                    .font(FWBFont.subheadline.weight(.semibold))
                    .foregroundStyle(Color.fwbWarmWhite)
                    .accessibilityLabel("Workout format: \(compactWorkoutFormatTitle), set by trainer")
            }
            FWBRule()
            Button {
                deferredWorkoutOption = .warmUp
                compactSetupSection = nil
            } label: {
                workoutOptionLabel("Add Warm-Up", symbol: "flame")
            }
            .disabled(!canAddWorkoutWarmUp)
            .accessibilityIdentifier("workout.options.addWarmUp")
            if hasCardioExercise {
                Button {
                    compactSetupSection = nil
                    scrollToWorkoutCardio()
                } label: {
                    workoutOptionLabel("View Cardio", symbol: "figure.run")
                }
                .accessibilityIdentifier("workout.options.viewCardio")
            } else {
                NavigationLink {
                    WorkoutOptionsCardioView(canEdit: canLogInlineCardio) { entry, draft in
                        guard logInlineCardio(entry, draft: draft) else { return false }
                        compactSetupSection = nil
                        return true
                    }
                } label: {
                    workoutOptionLabel("Add Cardio", symbol: "figure.run")
                }
                .disabled(!canLogInlineCardio)
                .accessibilityIdentifier("workout.options.addCardio")
            }
            if canRepeatPreviousWorkout,
               let previous = WorkoutHistoryCopyPlan.mostRecentCompleted(in: repeatWorkoutHistory) {
                Button {
                    deferredWorkoutOption = .repeatWorkout(previous)
                    compactSetupSection = nil
                } label: {
                    workoutOptionLabel("Repeat Previous Workout", symbol: "arrow.clockwise")
                }
                .accessibilityIdentifier("workout.options.repeatPrevious")
            }
            NavigationLink {
                WorkoutSettingsView(showsReminders: false, showsMusic: true, showsAutoCollapse: true)
                    .withoutClientTabDock()
            } label: {
                workoutOptionLabel("Workout Settings", symbol: "gearshape")
            }
            .accessibilityIdentifier("workout.compactSetup.settings")
        }
        .buttonStyle(.plain)
    }

    private func workoutOptionLabel(_ title: String, symbol: String) -> some View {
        Label(title, systemImage: symbol)
            .font(FWBFont.subheadline.weight(.semibold))
            .foregroundStyle(Color.fwbWorkoutAccent)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
    }

    private var canAddWorkoutWarmUp: Bool {
        !isWorkoutSetEntryLocked && !isLeavingWorkout && parityFinishedAt == nil
    }

    private var canRepeatPreviousWorkout: Bool {
        openClientWorkout != nil && isQuickWorkout && seedSession == nil && resumeSession == nil
            && exercises.isEmpty && drafts.isEmpty && sessionWarmUpExercises.isEmpty
            && customWorkoutTitle == nil && canAddWorkoutWarmUp && !paritySessionStarted
            && activeWorkoutStore?.session == nil && activeWorkoutStore?.storageError == nil
    }

    private var repeatWorkoutHistory: [WorkoutHistorySession] {
#if DEBUG
        if previewMode && ProcessInfo.processInfo.arguments.contains("--ui-audit") {
            return WorkoutHistoryAudit.sessions
        }
#endif
        return achievementHistoryStore.sessions
    }

    private func openDeferredWorkoutOption() {
        guard let option = deferredWorkoutOption else { return }
        deferredWorkoutOption = nil
        switch option {
        case .warmUp:
            openWarmUpPicker()
        case .repeatWorkout(let session):
            guard canRepeatPreviousWorkout else { return }
            let plan = WorkoutHistoryCopyPlan(session: session, confirmedGym: WorkoutGym.cleaned(gymName))
            openClientWorkout?(.copy(plan, opensExerciseLog: true))
        }
    }

    private func openWarmUpPicker() {
        guard canAddWorkoutWarmUp else { return }
        focusedField = nil
        parityFocusedField = nil
        isPickingWarmUpExercises = true
    }

    private func scrollToWorkoutCardio() {
        guard let exercise = exercises.first(where: { $0.code.uppercased() == "CARDIO" }),
              let row = exerciseNavigationRows.first(where: { $0.id == exercise.id }) else { return }
        if usesDuoWorkoutLayout {
            duoSelectedExerciseID = exercise.id
            requestedOpenExerciseCode = exercise.code
        }
        Task { @MainActor in
            await Task.yield()
            scrollRequest = WorkoutScrollRequest(target: row.target)
        }
    }

    private var compactWorkoutFormatChoices: some View {
        ForEach(CustomWorkoutFormat.allCases) { format in
            Button {
                customWorkoutFormatBinding.wrappedValue = format
                compactSetupSection = nil
            } label: {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(format.title)
                            .font(FWBFont.subheadline.weight(.semibold))
                            .foregroundStyle(Color.fwbWarmWhite)
                        Text(format.guide)
                            .font(FWBFont.footnote)
                            .foregroundStyle(Color.fwbMuted)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if customWorkoutFormat == format {
                        Image(systemName: "checkmark")
                            .foregroundStyle(Color.fwbLime)
                            .accessibilityHidden(true)
                    }
                }
                .padding(.vertical, 10)
                .frame(minHeight: 44)
                .padding(.horizontal, 14)
                .background(Color.fwbCard, in: RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(customWorkoutFormat == format ? .isSelected : [])
            .accessibilityIdentifier("workout.compactFormat.\(format.rawValue)")
        }
    }

    private func compactSetupButton(_ title: String, icon: String, section: CompactSetupSection) -> some View {
        Button { compactSetupSection = section } label: {
            compactSetupChip(title, icon: icon)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(section == .gym ? "Change workout gym" : "Workout Options")
        .accessibilityIdentifier("workout.compactSetup.\(section.rawValue)")
    }

    private func compactSetupChip(_ title: String, icon: String) -> some View {
        Label {
            Text(title)
                .foregroundStyle(Color.fwbActionTint)
        } icon: {
            Image(systemName: icon)
                .foregroundStyle(colorScheme == .dark ? Color.fwbWarmWhite : Color.fwbLightControlIcon)
        }
        .font(FWBFont.caption.weight(.semibold))
        .lineLimit(2)
        .multilineTextAlignment(.center)
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, minHeight: 44)
        .background(Color.fwbSurfaceSoft, in: Capsule())
    }

    private var compactWorkoutStartControls: some View {
        HStack(spacing: 10) {
            Menu {
                Button("Reset Workout", role: .destructive) { parityResetPrompt = true }
            } label: {
                Image(systemName: "ellipsis")
                    .font(FWBFont.title3.weight(.bold))
                    .foregroundStyle(Color.fwbWarmWhite)
                    .frame(width: 54, height: 54)
                    .background(Color.fwbCard, in: RoundedRectangle(cornerRadius: 15))
                    .overlay { RoundedRectangle(cornerRadius: 15).strokeBorder(Color.fwbLine) }
            }
            .accessibilityIdentifier("workout.parity.reset")
            if !paritySessionStarted {
                Button("Start Workout") { parityStart() }
                    .buttonStyle(FWBPrimaryButtonStyle())
                    .accessibilityIdentifier("workout.start")
            }
        }
    }

    @ViewBuilder
    private var firstExerciseCard: some View {
        if coachAccountID == nil {
            Button { presentExercisePicker() } label: {
                Label("Add Your First Exercise", systemImage: "plus")
                    .frame(maxWidth: .infinity, minHeight: 48)
            }
            .buttonStyle(FWBPrimaryButtonStyle())
            .firstWorkoutTourAnchor(.addExercise)
            .accessibilityIdentifier("workout.addFirstExercise")
        } else {
            coachFirstExerciseCard
        }
    }

    private var coachFirstExerciseCard: some View {
        Button { presentExercisePicker() } label: {
            VStack(spacing: 14) {
                Image(systemName: "plus")
                    .font(FWBFont.sized(38).weight(.medium))
                    .foregroundStyle(Color.black)
                    .frame(width: 82, height: 82)
                    .background(Color.fwbAccentFill, in: Circle())
                    .shadow(color: Color.fwbAccentFill.opacity(0.4), radius: 18)
                Text("Add Your First Exercise")
                    .font(FWBFont.title3.weight(.bold))
                    .foregroundStyle(Color.fwbWarmWhite)
                Text("Build your workout as you go")
                    .font(FWBFont.subheadline)
                    .foregroundStyle(Color.fwbMuted)
            }
            .multilineTextAlignment(.center)
            .firstWorkoutTourAnchor(.addExercise)
            .frame(maxWidth: .infinity, minHeight: 390)
        }
        .buttonStyle(.plain)
        .background {
            if coachAccountID != nil {
                RoundedRectangle(cornerRadius: FWBLayout.cardRadius)
                    .fill(LinearGradient(colors: [Color.fwbCard, Color.fwbBackground], startPoint: .top, endPoint: .bottom))
                    .overlay { RoundedRectangle(cornerRadius: FWBLayout.cardRadius).strokeBorder(Color.fwbLine) }
            }
        }
        .accessibilityIdentifier("workout.addFirstExercise")
    }

    private var parityHistory: [WorkoutHistorySession] {
#if DEBUG
        if previewMode && ProcessInfo.processInfo.arguments.contains("--workout-progression-audit") {
            return WorkoutProgressionAudit.history(exercises: exercises)
        }
        if previewMode { return WorkoutParityAuditData.history }
#endif
        return achievementHistoryStore.sessions
    }

    private var entryHistory: [WorkoutHistorySession] {
        WorkoutHistoryCopyPlan.referenceHistory(parityHistory, including: seedSession)
    }

    private var paritySessionControls: some View {
        HStack(spacing: 6) {
            if paritySessionStarted {
                paritySessionTimer
                Spacer(minLength: 0)
            }
            Button("Reset") { parityResetPrompt = true }
                .font(FWBFont.subheadline.weight(.bold))
                .foregroundStyle(Color.fwbLime)
                .frame(minWidth: 72, minHeight: 52)
                .padding(.horizontal, 10)
                .background(Color.fwbCard, in: RoundedRectangle(cornerRadius: FWBLayout.controlRadius))
                .overlay { RoundedRectangle(cornerRadius: FWBLayout.controlRadius).stroke(Color.fwbLime.opacity(0.6), lineWidth: 1) }
                .accessibilityIdentifier("workout.parity.reset")
            if !paritySessionStarted || coachAccountID != nil {
                Button {
                    if paritySessionStarted { parityRequestFinish() }
                    else { _ = parityStart() }
                } label: {
                    Text(paritySessionStarted ? "Finish Workout" : "Start Workout")
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .buttonStyle(FWBPrimaryButtonStyle())
                .disabled(isWorkoutEntryLocked || logStore.state == .loading
                          || (paritySessionStarted ? waitsForSyncBeforeFinishing : isSyncing))
                .accessibilityIdentifier("workout.start")
            }
        }
        .foregroundStyle(Color.fwbWarmWhite)
    }

    private var paritySessionTimer: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let elapsed = max(0, Int((parityFinishedAt ?? context.date).timeIntervalSince(startedAt)))
            Label(String(format: "%02d:%02d", elapsed / 60, elapsed % 60), systemImage: "stopwatch")
                .monospacedDigit()
                .font(FWBFont.headline.weight(.bold))
                .accessibilityLabel("Workout time \(elapsed / 60) minutes \(elapsed % 60) seconds")
        }
        .foregroundStyle(Color.fwbWarmWhite)
    }

    private var restTimerControl: some View {
        Menu {
            if restTimerStore.isVisible {
                Button(restTimerStore.phase == .paused ? "Resume rest timer" : "Pause rest timer") {
                    restTimerStore.togglePause()
                }
                Button("Stop rest timer", role: .destructive) { restTimerStore.dismiss() }
            }
            ForEach([30, 60, 90, 120, 180], id: \.self) { seconds in
                Button("Start \(seconds.isMultiple(of: 60) ? "\(seconds / 60) minute\(seconds == 60 ? "" : "s")" : "\(seconds) seconds")") {
                    clientRestExerciseCode = nil
                    restTimerStore.start(seconds: seconds, exerciseName: "Manual rest", hapticsEnabled: restTimerHapticsEnabled)
                }
            }
        } label: {
            Text("🕒 Rest timer")
                .font(FWBFont.subheadline.weight(.semibold))
                .foregroundStyle(Color.fwbLime)
                .frame(minHeight: 44)
        }
        .accessibilityLabel("Rest timer")
        .accessibilityHint("Off until you choose a rest duration")
        .accessibilityIdentifier("workout.restTimer")
    }

    private var workoutGymCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Gym location (optional)")
                .font(FWBFont.subheadline.weight(.bold))
                .foregroundStyle(Color.fwbWarmWhite)
            Text("The location appears in your workout log. The logger uses it for exercise history and PRs. Set a default to prefill new workouts.")
                .font(FWBFont.footnote)
                .foregroundStyle(Color.fwbMuted)
            HStack(spacing: 8) {
                TextField("Gym, Home, or Outdoors", text: Binding(get: { gymName }, set: selectWorkoutGym))
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .focused($gymNameFocused)
                    .submitLabel(.done)
                    .onSubmit { gymName = WorkoutGym.cleaned(gymName) ?? "" }
                    .font(FWBFont.body)
                    .foregroundStyle(Color.fwbWarmWhite)
                    .padding(.horizontal, 12)
                    .frame(minWidth: 0, minHeight: 44)
                    .background(Color.fwbSurface, in: RoundedRectangle(cornerRadius: 12))
                    .overlay { RoundedRectangle(cornerRadius: 12).stroke(Color.fwbLine, lineWidth: 1) }
                    .accessibilityIdentifier("workout.gymName")
            }

            if let selectedGym = WorkoutGym.cleaned(gymName) {
                let isDefault = defaultGymName.map { WorkoutGym.matches($0, selectedGym: selectedGym) } ?? false
                Button {
                    let newDefault = isDefault ? nil : selectedGym
                    defaultGymName = newDefault
                    if !previewMode {
                        WorkoutGym.setDefault(newDefault, for: clientEmail)
                        if newDefault != nil {
                            WorkoutGym.remember(selectedGym, for: clientEmail)
                            recentGymNames = WorkoutGym.recent(for: clientEmail)
                            hiddenGymNames = WorkoutGym.hidden(for: clientEmail)
                        }
                    }
                } label: {
                    Label(isDefault ? "Default gym · tap to remove" : "Set as default gym",
                          systemImage: isDefault ? "star.fill" : "star")
                        .font(FWBFont.footnote.weight(.semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.fwbLime)
                .frame(minHeight: 44, alignment: .leading)
                .accessibilityIdentifier("workout.defaultGym")
            }

            if !gymHistory.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Your gyms")
                        .font(FWBFont.footnote.weight(.semibold))
                        .foregroundStyle(Color.fwbMuted)
                    ForEach(gymHistory, id: \.self) { name in
                        HStack(spacing: 8) {
                            Button {
                                selectWorkoutGym(name)
                                gymNameFocused = false
                            } label: {
                                HStack {
                                    Text(name)
                                    Spacer(minLength: 8)
                                    if defaultGymName.map({ WorkoutGym.matches($0, selectedGym: name) }) ?? false {
                                        Image(systemName: "star.fill")
                                            .accessibilityHidden(true)
                                    }
                                }
                                .font(FWBFont.subheadline)
                                .foregroundStyle(Color.fwbWarmWhite)
                                .frame(minHeight: 44)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(defaultGymName.map({ WorkoutGym.matches($0, selectedGym: name) }) ?? false
                                                ? "\(name), default gym" : name)
                            .accessibilityIdentifier("workout.recentGym.\(name)")

                            Button(role: .destructive) {
                                if !previewMode {
                                    WorkoutGym.forget(name, for: clientEmail)
                                    recentGymNames = WorkoutGym.recent(for: clientEmail)
                                    hiddenGymNames = WorkoutGym.hidden(for: clientEmail)
                                    defaultGymName = WorkoutGym.defaultName(for: clientEmail)
                                } else {
                                    hiddenGymNames.append(name)
                                }
                                if WorkoutGym.matches(gymName, selectedGym: name) { selectWorkoutGym("") }
                            } label: {
                                Image(systemName: "trash")
                                    .frame(width: 44, height: 44)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Remove \(name) from gym history")
                            .accessibilityIdentifier("workout.removeGym.\(name)")
                        }
                    }
                }
            }
        }
        .task { await workoutGymCheckIn.loadRecentGymNames?() }
        .disabled(coachAccountID == nil && !didLoadSession)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 2)
    }

    private var gymHistory: [String] {
        WorkoutGym.history(recent: [defaultGymName].compactMap { $0 } + recentGymNames,
                           sessionGyms: workoutGymCheckIn.recentGymNames.map(Optional.some)
                            + achievementHistoryStore.sessions.map(\.gymName), hidden: hiddenGymNames)
    }

    private func selectWorkoutGym(_ name: String) {
        didChooseWorkoutGym = true
        gymName = name
    }

    private func prefillGymFromCheckIn() {
        guard coachAccountID == nil, clientNavigationTabIsSelected, canPrefillCheckInGym,
              resumeSession == nil, !paritySessionStarted, !didChooseWorkoutGym,
              let gym = WorkoutGymCheckInContext.gymName(for: workoutGymCheckIn.todayVisit,
                                                        email: clientEmail, workoutDate: entryDate) else { return }
        gymName = gym
        if seedSession != nil, !seededCopyWasEdited { seedBaselineToken = draftPersistenceToken }
    }

    private func applyWorkoutCheckIn(_ notification: Notification) {
        let isCurrentLogger = activeWorkoutStore?.isCurrentLogger(activeWorkoutOwner, for: sessionID) == true
        guard coachAccountID == nil, didLoadSession, (loggerIsVisible && clientNavigationTabIsSelected) || isCurrentLogger,
              parityFinishedAt == nil, logStore.completedAt == nil, activeSaveIntent != .finish, !isLeavingWorkout,
              !didChooseWorkoutGym, WorkoutGymCheckInContext.isInheritedGym(gymName, defaultGym: defaultGymName),
              let selection = notification.userInfo?["selection"] as? WorkoutGymCheckInSelection,
              let gym = selection.gymName(accountID: workoutGymCheckIn.accountID, loggerID: activeWorkoutOwner,
                                          sessionID: sessionID, email: clientEmail, workoutDate: entryDate) else { return }
        selectWorkoutGym(gym)
        persistActiveWorkout()
    }

    private func publishLoggerVisibility(_ isVisible: Bool) {
        var details: [String: Any] = ["available": isVisible, "tab": clientNavigationTabID]
        if !isVisible || loggerIsVisible { details["loggerID"] = activeWorkoutOwner }
        NotificationCenter.default.post(name: Notification.Name("fwbWorkoutExerciseListAvailabilityChanged"), object: nil,
                                        userInfo: details)
    }

    private func parityGroupView(_ group: WorkoutParityGroup) -> some View {
        WorkoutParityGroupView(
            group: group, drafts: $drafts,
            focusedField: $parityFocusedField,
            labels: Dictionary(group.exercises.map { ($0.code, displayExerciseLabel($0)) }, uniquingKeysWith: { first, _ in first }),
            mediaByCode: Dictionary(group.exercises.map { ($0.code, media(for: $0)) }, uniquingKeysWith: { first, _ in first }),
            isCustom: isCustomWorkout,
            suggestions: suggestionNames,
            suggestionMuscleLabels: entryReferenceData.suggestionMuscleLabels,
            isSaving: isWorkoutSetEntryLocked,
            validationMessage: parityValidation[group.id],
            validationDraftID: parityValidationDraftIDs[group.id],
            queuedLogIDs: Set(queuedParityLogIDs),
            requestedOpenExerciseCode: requestedOpenExerciseCode,
            keyboardFocusRequest: pendingParityKeyboardFocus,
            focusMountedRow: { field in
                if pendingParityKeyboardFocus == field { focusParityRow(field) }
            },
            exerciseMinimizeRequest: exerciseMinimizeRequest,
            restTimer: restTimerStore,
            restingRound: coachAccountID != nil && parityRestGroup == group.id ? parityRestRound : nil,
            actions: WorkoutParityActions(
                deleteExercise: { exercise in
                    guard !isWorkoutEntryLocked else { return }
                    focusedField = nil
                    parityFocusedField = nil
                    pendingExerciseRemoval = exercise
                },
                deleteDraft: { id in
                    guard !isWorkoutEntryLocked, !queuedParityLogIDs.contains(id) else { return }
                    pendingSwipedSetDeletion = drafts.first { $0.id == id }
                },
                changeFormat: { parityChangeGroup(group, to: $0) },
                addRound: { group.exercises.forEach { addSet(to: $0) } },
                removeRound: { parityRemoveRound(group) },
                setWarmUpCount: { paritySetGroupCount($0, warmUp: true, in: group) },
                setWorkingSetCount: { paritySetGroupCount($0, warmUp: false, in: group) },
                logSet: { parityLogSet($0, in: group) },
                estimateOneRepMax: { round, usePR in parityOpenOneRepMax(group, round: round, usePR: usePR) },
                showPR: { parityShowPR(group, round: $0) },
                showPRLoads: { showPRLoads(draftID: $0, record: $1) },
                showCalculators: parityOpenCalculators,
                useNextSetWeight: { id, weight in
                    guard let index = drafts.firstIndex(where: { $0.id == id }),
                          !drafts[index].isCompleted, drafts[index].setType == .working else { return }
                    drafts[index].weight = WorkoutProgressionIntegration.number(weight)
                },
                browseLibrary: { exercise, search in
                    exerciseEditorRequest = ExerciseEditorRequest(mode: .chooseName(exercise, search: search))
                },
                editDraft: { parityEditingSet = $0 },
                reopenDraft: { id in
                    if let index = drafts.firstIndex(where: { $0.id == id }) {
                        drafts[index].isCompleted = false
                        parityFinishedAt = nil
                        parityValidation[group.id] = nil
                        if clientRestExerciseCode == drafts[index].exerciseCode || parityRestGroup == group.id {
                            restTimerStore.dismiss()
                        }
                    }
                },
                showExercise: { selectedExerciseDetailTab = 0; parityExercise = exerciseWithGoalTargets($0) },
                showHistory: { parityHistoryExercise = $0 },
                showMedia: { exercise in
                    let exerciseMedia = media(for: exercise)
                    parityMediaRequest = ExerciseMediaViewerRequest(exerciseName: exercise.name, media: exerciseMedia)
                },
                setRestSeconds: { exercise, seconds in
                    restSecondsOverridesByExerciseCode[exercise.code] = seconds
                    persistActiveWorkout()
                    if effectiveRestSeconds(for: exercise.code) == nil,
                       clientRestExerciseCode == exercise.code || parityRestGroup == group.id {
                        restTimerStore.dismiss()
                    }
                },
                reorderExercises: {
                    parityFocusedField = nil
                    isReorderingExercises = true
                },
                replaceExercise: { exercise in
                    guard !isWorkoutEntryLocked else { return }
                    focusedField = nil
                    parityFocusedField = nil
                    let mode: ExerciseEditorRequest.Mode = isCustomWorkout
                        ? .chooseName(exercise, search: "") : .substitute(exercise)
                    exerciseEditorRequest = ExerciseEditorRequest(mode: mode)
                },
                switchToAssisted: { exercise, name in
                    _ = applyAssistanceTransition(from: exercise, to: name)
                },
                switchWorkoutFormat: updateCustomWorkoutFormat
            ),
            canCopyPR: group.exercises.contains { parityRecord(for: $0) != nil },
            showInlineGrouping: isCustomWorkout && customWorkoutFormat == .single,
            workoutFormat: customWorkoutFormat,
            progressionRecommendations: progressionRecommendations,
            goalRepRanges: Dictionary(group.exercises.compactMap { exercise in
                let plan = exerciseWithGoalTargets(exercise)
                guard exercise.progression == nil, plan.progression != nil,
                      let range = WorkoutProgressionIntegration.recommendedRepRange(for: plan, drafts: drafts) else { return nil }
                return (exercise.code, range)
            }, uniquingKeysWith: { first, _ in first }),
            applyProgression: applyProgressionTargets,
            canEditProgression: isCustomWorkout && !paritySessionStarted && drafts.allSatisfy { $0.progressionTarget == nil },
            editProgression: { progressionExercise = $0 },
            personalRecordSummaries: Dictionary(group.exercises.compactMap { exercise -> (String, String)? in
                guard let record = parityRecord(for: exercise) else { return nil }
                let metrics = record.resolvedSetType == .timed
                    ? "\(Self.numberString(record.durationSeconds ?? 0)) sec"
                    : "\(Self.numberString(record.weightUsed)) lb × \(Self.numberString(record.reps ?? 0))"
                return (exercise.code, "\(metrics) · \(record.entryDate)")
            }, uniquingKeysWith: { first, _ in first }),
            previousRecords: Dictionary(group.exercises.map { exercise in
                (exercise.code, entryReferenceData.displayedPreviousRecords(for: exercise, selectedGym: selectedRecordGym))
            }, uniquingKeysWith: { first, _ in first }),
            restSecondsByCode: group.exercises.reduce(into: [String: Int]()) { values, exercise in
                values[exercise.code] = effectiveRestSeconds(for: exercise.code)
            },
            restOverrideCodes: usesWorkoutRestDefault ? Set(restSecondsOverridesByExerciseCode.keys) : [],
            canReorder: coachAccountID != nil && exercises.count > group.exercises.count && !isWorkoutEntryLocked,
            isClientLogger: coachAccountID == nil,
            canReorderExercises: exercises.count > 1 && !isWorkoutEntryLocked,
            canEditExercise: !isWorkoutEntryLocked,
            showsSetSuggestions: !isHistoryCopy && (!isQuickWorkout || didLoadSession),
            showsRepsInReserve: showsRepsInReserve,
            selectedWideIPadExerciseID: showsRepsInReserve && usesDuoWorkoutLayout ? duoEffectiveExerciseID : nil,
            workingRecords: Dictionary(group.exercises.compactMap { exercise in
                displayedPersonalRecord(for: exercise, setType: .working).map { (exercise.code, $0) }
            }, uniquingKeysWith: { first, _ in first })
        )
    }

    private func moveParityGroup(from sourceID: String, to targetID: String) -> Bool {
        guard !isWorkoutEntryLocked,
              let reordered = WorkoutParityModel.movingGroup(
                in: exercises, assignments: groupAssignments,
                from: sourceID, to: targetID
              ) else { return false }
        focusedField = nil
        parityFocusedField = nil
        reorderTargetGroupID = nil
        withAnimation(.easeOut(duration: 0.2)) { exercises = reordered }
        return true
    }

    private func prepareParitySession(addMissingWarmUps: Bool = true) {
        if isCustomWorkout && groupAssignments.isEmpty {
            groupAssignments = customWorkoutFormat == .circuit
                ? WorkoutRoundLayout.circuitAssignments(exercises: exercises)
                : WorkoutSequencePlanner.customAssignments(for: customWorkoutFormat, exercises: exercises)
        }
        let desiredWarmUps = isGeneratedWorkout ? (generatedWarmUpCount ?? 1) : (addsAutomaticWarmUp ? 1 : 0)
        if addMissingWarmUps, desiredWarmUps > 0 {
            for exercise in exercises {
                let existing = drafts.filter { matches($0, exercise) && $0.isWarmUp }
                guard existing.count < desiredWarmUps else { continue }
                let lastNumber = max(existing.map(\.setNumber).max() ?? WorkoutSetNumber.warmUpBase,
                                     WorkoutSetNumber.warmUpBase)
                for offset in 1...(desiredWarmUps - existing.count) {
                    drafts.append(WorkoutSetDraft(exercise: exercise, setNumber: lastNumber + offset, setType: .warmUp))
                }
            }
        }
        restTimerStore.dismiss()
        parityValidation = [:]
        parityValidationDraftIDs = [:]
        queuedParityLogIDs = []
        queuedParityKeyboardFocus = [:]
        pendingParityKeyboardFocus = nil
        parityCopies = [:]
        parityRestGroup = nil
        parityRestRound = nil
        clientRestExerciseCode = nil
    }

    private func presentExercisePickerAfterSheetDismissal() {
        Task { @MainActor in
            // Give the closing sheet time to release its presentation before
            // showing the picker. Presenting both in the same update can drop it.
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            presentExercisePicker()
        }
    }

    private func presentExercisePicker() {
        if isCustomWorkout, let emptySlot = exercises.first(where: {
            $0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }) {
            exerciseEditorRequest = ExerciseEditorRequest(mode: .chooseName(emptySlot, search: ""))
        } else {
            pendingSlotAssignment = isCustomWorkout
                ? WorkoutSequencePlanner.firstIncompleteCustomGroup(
                    for: customWorkoutFormat, exercises: exercises, assignments: groupAssignments
                ) : nil
            exerciseEditorRequest = ExerciseEditorRequest(mode: .add(
                isCustomWorkout && pendingSlotAssignment == nil ? .newCircuit : .currentGroup
            ))
        }
    }

    private func parityChangeGroup(_ group: WorkoutParityGroup, to format: CustomWorkoutFormat) {
        guard isCustomWorkout else { return }
        if group.exercises.count == 1 || (format == .single && customWorkoutFormat != .single) {
            updateCustomWorkoutFormat(format)
            return
        }
        for exercise in group.exercises { groupAssignments.removeValue(forKey: exercise.id) }
        guard format != .single else { return }
        let assignment = WorkoutGroupAssignment(id: "CUSTOM_\(format.rawValue.uppercased())_\(UUID().uuidString)", kind: format == .superset ? .superset : .circuit, label: "\(format.title) \(group.number)")
        for exercise in group.exercises { groupAssignments[exercise.id] = assignment }
    }

    private func parityRemoveRound(_ group: WorkoutParityGroup) {
        let count = WorkoutParityModel.roundCount(group: group, drafts: drafts)
        guard count > 1 else { return }
        let rows = WorkoutParityModel.roundDrafts(group: group, round: count, drafts: drafts)
        guard !rows.contains(where: { $0.isCompleted || $0.containsEntry }) else {
            parityValidation[group.id] = "This round has entries. Reopen or clear those sets before removing the round."
            return
        }
        let ids = Set(rows.map(\.id))
        drafts.removeAll { ids.contains($0.id) }
        parityValidation[group.id] = nil
    }

    private func paritySetGroupCount(_ count: Int, warmUp: Bool, in group: WorkoutParityGroup) {
        guard let resized = WorkoutParityModel.resizedGroupSetDrafts(
            group: group, warmUp: warmUp, count: count, drafts: drafts
        ) else {
            parityValidation[group.id] = warmUp
                ? "Those warm-up sets have entries. Clear them before reducing the warm-up count."
                : "Those sets have entries. Clear them before reducing the set count."
            return
        }
        focusedField = nil
        parityFocusedField = nil
        withAnimation(.easeOut(duration: 0.18)) { drafts = resized }
        parityValidation[group.id] = nil
    }


    private var selectedRecordGym: String? {
        coachAccountID == nil ? WorkoutGym.cleaned(gymName) : nil
    }

    private var loggerRecordHistory: [WorkoutHistorySession] {
        entryReferenceData.historyForDisplay(selectedGym: selectedRecordGym)
    }

    private func displayedPersonalRecord(for exercise: Exercise, setType: WorkoutSetType) -> WorkoutHistoryRecord? {
        entryReferenceData.displayedPersonalRecord(for: exercise, setType: setType, selectedGym: selectedRecordGym)
    }

    private func parityRecord(for exercise: Exercise) -> WorkoutHistoryRecord? {
        let type = drafts.first { $0.exerciseCode == exercise.code && !$0.isWarmUp }?.setType ?? .working
        return displayedPersonalRecord(for: exercise, setType: type)
    }

    private func showPRLoads(draftID: UUID, record: WorkoutHistoryRecord) {
        guard let draft = drafts.first(where: { $0.id == draftID }), draft.setType != .timed else { return }
        parityFocusedField = nil
        parityPRLoad = WorkoutPRLoadRequest(
            sessionID: sessionID, draftID: draftID, exerciseCode: draft.exerciseCode, exerciseName: draft.exerciseName,
            record: record, selectedGym: selectedRecordGym,
            canApply: !draft.isCompleted && !queuedParityLogIDs.contains(draftID) && !isWorkoutSetEntryLocked && parityFinishedAt == nil
        )
    }

    private func applyPRWeight(_ weight: Double, request: WorkoutPRLoadRequest) -> Bool {
        guard request.canApply, weight.isFinite, weight > 0, sessionID == request.sessionID,
              parityFinishedAt == nil, !isWorkoutSetEntryLocked, !queuedParityLogIDs.contains(request.draftID),
              selectedRecordGym == request.selectedGym,
              let index = drafts.firstIndex(where: { $0.id == request.draftID }),
              drafts[index].exerciseCode == request.exerciseCode, drafts[index].exerciseName == request.exerciseName,
              !drafts[index].isCompleted, drafts[index].setType != .timed else { return false }
        drafts[index].weight = WorkoutProgressionIntegration.number(weight)
        return true
    }

    private func parityShowPR(_ group: WorkoutParityGroup, round: Int) {
        let selectedGym = selectedRecordGym
        let history = WorkoutParityModel.history(atGym: selectedGym, sessions: entryHistory)
        parityPRHistory = WorkoutPRHistoryRequest(group: group, round: round,
            history: group.exercises.map { exercise in
                (exercise, WorkoutParityModel.recentHistory(for: exercise, sessions: history,
                    through: dateString, excluding: sessionID,
                    exerciseIdentity: entryReferenceData.exerciseIdentity))
            }, sessions: history,
            exerciseIdentity: entryReferenceData.exerciseIdentity,
            editableExerciseCodes: Set(WorkoutParityModel.roundDrafts(group: group, round: round, drafts: drafts)
                .filter { !$0.isCompleted }.map(\.exerciseCode)),
            gymName: selectedGym)
    }

    private func parityUseHistory(_ record: WorkoutHistoryRecord, for exercise: Exercise,
                                  group: WorkoutParityGroup, round: Int) {
        guard let target = WorkoutParityModel.roundDrafts(group: group, round: round, drafts: drafts)
            .first(where: { $0.exerciseCode == exercise.code && $0.exerciseName == exercise.name }) else { return }
        let result = WorkoutParityModel.copyHistoryRecord(record, to: target.id, drafts: drafts,
            exerciseIdentity: entryReferenceData.exerciseIdentity)
        guard !result.changes.isEmpty else { return }
        drafts = result.drafts
        rememberCopiedChanges(result, groupID: group.id, round: round)
        parityValidation[group.id] = nil
    }

    private func rememberCopiedChanges(_ result: WorkoutParityCopyResult, groupID: String, round: Int) {
        let key = "\(groupID)|\(round)"
        let previous = parityCopies[key]?.changes ?? []
        var changes = previous
        for change in result.changes {
            if let index = changes.firstIndex(where: { $0.draftID == change.draftID && $0.field == change.field }) {
                changes[index] = WorkoutParityCopyChange(draftID: change.draftID, field: change.field,
                    previousValue: changes[index].previousValue, copiedValue: change.copiedValue)
            } else {
                changes.append(change)
            }
        }
        parityCopies[key] = WorkoutParityCopyResult(drafts: result.drafts, changes: changes)
    }

    private func parityOpenCalculators(_ exercise: Exercise) {
        let workingSet = drafts.first {
            matches($0, exercise) && !$0.isWarmUp && $0.setType != .timed
                && $0.weightValue.isFinite && $0.weightValue > 0
                && $0.repsValue.isFinite && $0.repsValue > 0
        }
        let record = workingSet == nil ? parityRecord(for: exercise) : nil
        let weight = workingSet?.weightValue ?? record?.weightUsed ?? 0
        let reps = Int(exactly: (workingSet?.repsValue ?? record?.reps ?? 0).rounded()) ?? 0
        parityCalculatorExercise = exercise
        parityCalculatorSources = weight.isFinite && weight > 0 && reps > 0
            ? [OneRepMaxSource(exerciseName: exercise.name, weight: weight, reps: reps)]
            : []
        parityCalculator = .exerciseTools
    }

    private func parityOpenOneRepMax(_ group: WorkoutParityGroup, round: Int, usePR: Bool) {
        let sources: [OneRepMaxSource]
        if usePR {
            sources = group.exercises.compactMap { exercise in
                guard let record = parityRecord(for: exercise),
                      record.weightUsed > 0,
                      let reps = record.reps.map({ Int($0.rounded()) }), reps > 0 else { return nil }
                return OneRepMaxSource(
                    exerciseName: exercise.name,
                    weight: record.weightUsed,
                    reps: reps,
                    recommendedRepRange: WorkoutProgressionIntegration.recommendedRepRange(
                        for: exercise,
                        drafts: drafts
                    )
                )
            }
        } else {
            sources = WorkoutParityModel.roundDrafts(group: group, round: round, drafts: drafts).compactMap { draft in
                guard draft.weightValue > 0, draft.repsValue > 0,
                      let exercise = group.exercises.first(where: {
                          $0.code == draft.exerciseCode && $0.name == draft.exerciseName
                      }) else { return nil }
                return OneRepMaxSource(
                    exerciseName: draft.exerciseName,
                    weight: draft.weightValue,
                    reps: Int(draft.repsValue.rounded()),
                    recommendedRepRange: WorkoutProgressionIntegration.recommendedRepRange(
                        for: exercise,
                        drafts: drafts
                    )
                )
            }
        }
        parityCalculatorSources = sources
        parityCalculatorExercise = group.exercises.first
        Task { @MainActor in
            await Task.yield()
            parityCalculator = .oneRepMax
        }
    }

    private func applyRecommendedWeight(_ weight: Double, toExerciseNamed exerciseName: String) {
        let value = PlateCalculator.formatted(weight)
        for index in drafts.indices where drafts[index].exerciseName == exerciseName
            && drafts[index].setType == .working
            && !drafts[index].isCompleted
            && drafts[index].weight.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            drafts[index].weight = value
            copiedDraftIDs.remove(drafts[index].id)
        }
    }

    private func parityLogSet(_ id: UUID, in group: WorkoutParityGroup, keyboardFocus: WorkoutParityField? = nil) {
        guard let row = drafts.first(where: { $0.id == id && !$0.isCompleted }),
              group.exercises.contains(where: { WorkoutSequencePlanner.matches(row, $0) }) else { return }
        if paritySavingGroup != nil || completedExercisePrompt != nil {
            if !queuedParityLogIDs.contains(id) { queuedParityLogIDs.append(id) }
            queuedParityKeyboardFocus[id] = keyboardFocus
            return
        }
        parityLogRows([row], in: group, round: row.isWarmUp ? 0 : row.setNumber, keyboardFocus: keyboardFocus)
    }

    private func logNextQueuedParitySet() {
        guard paritySavingGroup == nil, completedExercisePrompt == nil else { return }
        while !queuedParityLogIDs.isEmpty {
            let id = queuedParityLogIDs.removeFirst()
            let keyboardFocus = queuedParityKeyboardFocus.removeValue(forKey: id)
            guard let row = drafts.first(where: { $0.id == id && !$0.isCompleted }),
                  let group = parityGroups.first(where: { group in
                      group.exercises.contains(where: { WorkoutSequencePlanner.matches(row, $0) })
                  }) else { continue }
            parityLogSet(id, in: group, keyboardFocus: keyboardFocus)
            if paritySavingGroup != nil { return }
        }
    }

    private func parityLogRows(
        _ incomingRows: [WorkoutSetDraft], in group: WorkoutParityGroup, round: Int, keyboardFocus: WorkoutParityField?
    ) {
        // A previous set can still be syncing to the web. This set is queued on
        // the iPhone first, so network latency must not block its Log action.
        guard didLoadSession, paritySavingGroup == nil else { return }
        guard !incomingRows.isEmpty else {
            parityValidation[group.id] = round == 0 ? "Enter a warm-up weight and reps, or continue to your working sets." : nil
            return
        }
        let rows = incomingRows.map { row -> WorkoutSetDraft in
            guard row.exerciseCode.uppercased() != "CARDIO", !isHistoryCopy, WorkoutAssistance.kind(row.exerciseName) == nil,
                  let exercise = group.exercises.first(where: { WorkoutSequencePlanner.matches(row, $0) })
            else { return row }
            let guidance = WorkoutSetFieldGuidance.make(
                for: exercise, draft: row, drafts: drafts,
                previousRecords: entryReferenceData.displayedPreviousRecords(for: exercise, selectedGym: selectedRecordGym)
            )
            return guidance.applyingToBlankFields(of: row)
        }
        for row in rows {
            if row.isWarmUp && [row.weight, row.reps, row.duration].allSatisfy({
                $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }) {
                parityValidation[group.id] = "Enter warm-up weight and reps before logging it."
                parityValidationDraftIDs[group.id] = row.id
                return
            }
            guard !row.exerciseName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                parityValidation[group.id] = "Name each exercise before logging this round."
                parityValidationDraftIDs[group.id] = row.id
                return
            }
            if let message = WorkoutParityModel.validationMessage(for: row) {
                parityValidation[group.id] = "\(row.exerciseName): \(message)"
                parityValidationDraftIDs[group.id] = row.id
                return
            }
        }
        parityValidation[group.id] = nil
        parityValidationDraftIDs[group.id] = nil
        guard parityStart() else { return }
        let ids = Set(rows.map(\.id))
        for row in rows {
            guard let index = drafts.firstIndex(where: { $0.id == row.id }) else { continue }
            drafts[index].weight = row.weight
            drafts[index].reps = row.reps
            drafts[index].isCompleted = true
        }
        paritySavingGroup = group.id
        let savedToken = draftPersistenceToken
        let savedExercises = exercises
        let savedDrafts = drafts
        let promptRow = coachAccountID == nil && entryStyle == .strength && rows.count == 1
            && WorkoutParityModel.canPromptForAnotherSet(after: rows[0].id, drafts: savedDrafts) ? rows[0] : nil
        let savedAssignments = groupAssignments
        let savedDate = dateString
        let savedSessionID = sessionID
        let savedGymName = gymName
        let savedGymWasChosen = didChooseWorkoutGym
        let assistancePRs: [String] = rows.compactMap { row in
            guard !row.isWarmUp, row.setType == .working,
                  WorkoutAssistance.kind(row.exerciseName) != nil,
                  let exercise = group.exercises.first(where: { WorkoutSequencePlanner.matches(row, $0) }),
                  let baseline = displayedPersonalRecord(for: exercise, setType: .working),
                  let load = Double(row.weight.trimmingCharacters(in: .whitespacesAndNewlines)),
                  let reps = Double(row.reps.trimmingCharacters(in: .whitespacesAndNewlines)),
                  WorkoutAssistance.improves(assistance: load, reps: reps, over: baseline) else { return nil }
            // Do not repeat the same PR on another set in the active workout.
            guard !savedDrafts.contains(where: { other in
                guard other.id != row.id, !ids.contains(other.id), other.isCompleted, !other.isWarmUp,
                      other.setType == .working, other.exerciseCode == row.exerciseCode,
                      let previousLoad = Double(other.weight), let previousReps = Double(other.reps) else { return false }
                return previousLoad <= load && previousReps >= reps
            }) else { return nil }
            return row.exerciseName
        }
        Task { @MainActor in
            let result: OfflineWorkoutSaveResult
            if previewMode {
#if DEBUG
                if ProcessInfo.processInfo.arguments.contains("--workout-group-slow-save-audit") {
                    try? await Task.sleep(for: .seconds(30))
                }
#endif
                result = .synced
            } else {
                result = await offlineSyncStore.save(
                    email: clientEmail, sessionID: savedSessionID, workoutTemplateID: workout.id,
                    workoutTitle: workoutLogTitle, gymName: savedGymName, gymWasChosen: savedGymWasChosen,
                    entryDate: savedDate, exercises: savedExercises,
                    drafts: savedDrafts, groupAssignments: savedAssignments, warmUpExercises: sessionWarmUpExercises,
                    baseRemoteUpdatedAt: baseRemoteUpdatedAt, isFinished: false,
                    loggedSetsOnly: true, deferNetworkSync: true
                )
            }
            paritySavingGroup = nil
            guard sessionID == savedSessionID, dateString == savedDate else {
                queuedParityLogIDs.removeAll()
                queuedParityKeyboardFocus.removeAll()
                return
            }
            defer { logNextQueuedParitySet() }
            guard result == .synced || result == .queued else {
                for index in drafts.indices where ids.contains(drafts[index].id) { drafts[index].isCompleted = false }
                if case .invalid(let message) = result {
                    parityValidation[group.id] = message
                } else {
                    parityValidation[group.id] = "This set could not be saved. Your entries are still here; try logging again."
                }
                parityValidationDraftIDs[group.id] = rows.first?.id
                return
            }
            lastSuccessfulSave = .progress
            lastAutosavedPersistenceToken = savedToken
            for row in rows {
                let nextSet = WorkoutParityModel.copyNextSet(after: row.id, drafts: drafts)
                if !nextSet.changes.isEmpty {
                    drafts = nextSet.drafts
                    rememberCopiedChanges(nextSet, groupID: group.id, round: row.setNumber + 1)
                }
            }
            let roundRows = WorkoutParityModel.roundDrafts(group: group, round: round, drafts: drafts)
                .filter { !$0.exerciseName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            let roundComplete = !roundRows.isEmpty && roundRows.allSatisfy(\.isCompleted)
            if roundComplete { parityCopies.removeValue(forKey: "\(group.id)|\(round)") }
            if !previewMode, coachAccountID == nil, WorkoutGym.cleaned(gymName) == WorkoutGym.cleaned(savedGymName),
               let name = assistancePRs.first {
                parityMessage = "New assistance PR: \(name)"
            } else {
                parityMessage = previewMode ? "Preview: set saved locally for this test." : nil
            }
            if exerciseCompletionPopupEnabled, let promptRow,
               WorkoutParityModel.canPromptForAnotherSet(after: promptRow.id, drafts: drafts) {
                let advanceKeyboard = keyboardFocus != nil && parityFocusedField == keyboardFocus
                parityFocusedField = nil
                pendingParityKeyboardFocus = nil
                if clientRestExerciseCode == promptRow.exerciseCode { restTimerStore.dismiss() }
                completedExercisePrompt = CompletedExercisePrompt(
                    draftID: promptRow.id, exerciseName: promptRow.exerciseName, advanceKeyboard: advanceKeyboard
                )
                return
            }
            if promptRow != nil, let keyboardFocus, parityFocusedField == keyboardFocus {
                advanceAfterParityLog(keyboardFocus.draftID)
            }
            let nextExercise = rows.count == 1
                ? openNextParityGroupExercise(after: rows[0], in: group)
                : nil
            if coachAccountID == nil {
                if autoCollapseCompletedExercises {
                    let loggedExerciseCodes = Set(rows.lazy.filter { !$0.isWarmUp }.map(\.exerciseCode))
                    let completedExerciseCodes = loggedExerciseCodes.filter { code in
                        let workingSets = drafts.filter { $0.exerciseCode == code && !$0.isWarmUp }
                        return !workingSets.isEmpty && workingSets.allSatisfy(\.isCompleted)
                    }
                    if !completedExerciseCodes.isEmpty {
                        exerciseMinimizeRequest = WorkoutExerciseMinimizeRequest(exerciseCodes: completedExerciseCodes)
                    }
                }
                if let row = rows.last(where: {
                    $0.exerciseCode.uppercased() != "CARDIO" && effectiveRestSeconds(for: $0.exerciseCode) != nil
                }) {
                    startClientRest(after: row)
                }
                return
            }
            guard roundComplete else { return }
            parityRestGroup = group.id
            parityRestRound = round
            let remaining = drafts.contains { !$0.isWarmUp && !$0.isCompleted && !$0.exerciseName.isEmpty }
            let groupIsReady = !isCustomWorkout || group.exercises.allSatisfy { exercise in
                guard let assignment = groupAssignments[exercise.id] else { return true }
                return WorkoutSequencePlanner.customGroupIsComplete(
                    assignment, exercises: exercises, assignments: groupAssignments
                )
            }
            let selectedRest = group.exercises.compactMap { effectiveRestSeconds(for: $0.code) }.max()
            if remaining && groupIsReady, let selectedRest {
                restTimerStore.start(seconds: selectedRest, exerciseName: group.title, hapticsEnabled: restTimerHapticsEnabled)
            } else if restTimerStore.exerciseName != "Manual rest" {
                restTimerStore.dismiss()
            }
            if restTimerStore.isVisible && nextExercise == nil {
                scrollRequest = WorkoutScrollRequest(target: "workout.rest.\(group.id)")
            }
        }
        if promptRow == nil, let keyboardFocus, parityFocusedField == keyboardFocus {
            advanceAfterParityLog(keyboardFocus.draftID)
        }
    }

    private struct CompletedExercisePrompt: Equatable {
        let draftID: UUID
        let exerciseName: String
        let advanceKeyboard: Bool
    }

    private func resolveCompletedExercise(_ prompt: CompletedExercisePrompt, addSet: Bool) {
        guard WorkoutParityModel.canPromptForAnotherSet(after: prompt.draftID, drafts: drafts),
              let row = drafts.first(where: { $0.id == prompt.draftID }),
              let exercise = exercises.first(where: { matches(row, $0) }) else { return }
        if addSet {
            let added = appendSet(to: exercise, after: row)
            pendingParityKeyboardFocus = .weight(added.id)
            if usesDuoWorkoutLayout { duoSelectedExerciseID = exercise.id }
            startClientRest(after: row)
            persistActiveWorkout()
        } else {
            if autoCollapseCompletedExercises {
                exerciseMinimizeRequest = WorkoutExerciseMinimizeRequest(exerciseCodes: [exercise.code])
            }
            if prompt.advanceKeyboard { advanceAfterParityLog(row.id) }
            if let group = keyboardLogGroup(for: row) { _ = openNextParityGroupExercise(after: row, in: group) }
        }
    }

    private func startClientRest(after row: WorkoutSetDraft) {
        guard let seconds = effectiveRestSeconds(for: row.exerciseCode) else { return }
        clientRestExerciseCode = row.exerciseCode
        restTimerStore.start(seconds: seconds, exerciseName: row.exerciseName, hapticsEnabled: restTimerHapticsEnabled)
    }

    private func openNextParityGroupExercise(after row: WorkoutSetDraft, in group: WorkoutParityGroup) -> Exercise? {
        let remainingDrafts = coachAccountID == nil && !row.isWarmUp ? drafts.filter { !$0.isWarmUp } : drafts
        let nextExercise = WorkoutParityModel.nextExerciseToLog(after: row.id, group: group, drafts: remainingDrafts)
        if let nextExercise, queuedParityLogIDs.isEmpty, parityFocusedField == nil, pendingParityKeyboardFocus == nil {
            requestedOpenExerciseCode = nextExercise.code
            if usesDuoWorkoutLayout { duoSelectedExerciseID = nextExercise.id }
            let savedSessionID = sessionID
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(100))
                guard sessionID == savedSessionID, completedExercisePrompt == nil,
                      parityFocusedField == nil, pendingParityKeyboardFocus == nil else { return }
                scrollRequest = WorkoutScrollRequest(target: "workout.parity.exercise.\(nextExercise.id)")
            }
        }
        return nextExercise
    }

    private var activeWorkoutSnapshot: ActiveWorkoutSession {
        ActiveWorkoutSession(
            snapshot: OfflineWorkoutSession(
                clientEmail: clientEmail, sessionID: sessionID, workoutTemplateID: workout.id,
                entryDate: dateString, workoutTitle: workoutLogTitle, gymName: gymName,
                gymWasChosen: didChooseWorkoutGym, exercises: exercises, drafts: drafts,
                groupAssignments: groupAssignments,
                restTimerOverrides: restSecondsOverridesByExerciseCode,
                warmUpExercises: sessionWarmUpExercises,
                baseRemoteUpdatedAt: baseRemoteUpdatedAt
            ),
            startedAt: startedAt, entryDate: entryDate, workoutID: workout.id,
            workoutFocus: hasStartedOver ? WorkoutLibraryView.customWorkout.focus : workout.focus,
            workoutFormat: hasStartedOver ? WorkoutLibraryView.customWorkout.format : workout.format,
            isGeneratedWorkout: isGeneratedWorkout, customWorkoutFormatRaw: customWorkoutFormat.rawValue,
            energyBefore: parityEnergyBefore, energyAfter: parityEnergyAfter
        )
    }

    private func persistActiveWorkout() {
        guard coachAccountID == nil, didLoadSession, paritySessionStarted, parityFinishedAt == nil else { return }
        activeWorkoutStore?.update(activeWorkoutSnapshot, owner: activeWorkoutOwner)
    }

    @discardableResult
    private func restoreActiveWorkout() -> Bool {
        guard coachAccountID == nil, clientNavigationTabIsSelected,
              let store = activeWorkoutStore else { return false }
        guard let active = store.session,
              active.workoutID == workout.id,
              active.snapshot.entryDate == dateString,
              resumeSession == nil || active.id == resumeSession?.id else {
            // Another tab may have finished or reset this retained logger's session.
            if didLoadSession, paritySessionStarted, parityFinishedAt == nil { parityReset() }
            return false
        }
        sessionID = active.id
        startedAt = active.startedAt
        paritySessionStarted = true
        parityFinishedAt = nil
        gymName = active.snapshot.gymName ?? ""
        didChooseWorkoutGym = active.snapshot.gymWasChosen ?? false
        restoreWorkoutExercisesAndDrafts(from: active.snapshot)
        groupAssignments = active.snapshot.restoredGroupAssignments
        restSecondsOverridesByExerciseCode = active.snapshot.restoredRestTimerOverrides
        let restoredTitle = active.snapshot.workoutTitle
        customWorkoutTitle = restoredTitle == generatedQuickWorkoutTitle || restoredTitle == workout.title
            ? nil : restoredTitle
        customWorkoutFormat = WorkoutSequencePlanner.restoredCustomFormat(
            exercises: exercises,
            assignments: groupAssignments,
            fallback: CustomWorkoutFormat(rawValue: active.customWorkoutFormatRaw) ?? .single
        )
        baseRemoteUpdatedAt = active.snapshot.baseRemoteUpdatedAt
        parityEnergyBefore = active.energyBefore
        parityEnergyAfter = active.energyAfter
        restoredPersistenceToken = draftRecoveryToken
        store.claim(owner: activeWorkoutOwner)
        return true
    }

    private func restoreWorkoutExercisesAndDrafts(from snapshot: OfflineWorkoutSession) {
        sessionWarmUpExercises = snapshot.warmUpExercises ?? []
        let restoredExercises = snapshot.restoredExercisesIncludingLoggedSets
        let restoredDrafts = snapshot.restoredDrafts
        if isQuickWorkout {
            let restored = WorkoutProgressionIntegration.removingLegacyQuickWorkoutTargets(
                exercises: restoredExercises, drafts: restoredDrafts
            )
            exercises = restored.exercises
            drafts = restored.drafts
        } else {
            exercises = restoredExercises
            drafts = restoredDrafts
        }
    }

    @discardableResult
    private func parityStart() -> Bool {
        guard didLoadSession else { return false }
        if coachAccountID == nil, let store = activeWorkoutStore,
           let active = store.session, active.id != sessionID,
           store.hasAdoptedWatchWorkout(active.id) {
            parityMessage = "Resume your Apple Watch workout before starting another workout."
            return false
        }
        if let squadTemplateOwner, !hasStartedOver, !paritySessionStarted {
            guard AppConfiguration.supabase.auth.currentSession?.user.id == squadTemplateOwner,
                  let activeWorkoutStore, activeWorkoutStore.session == nil,
                  activeWorkoutStore.storageError == nil else {
                parityMessage = "Finish or discard your active workout before starting a shared workout."
                return false
            }
        }
        normalizeOptionalGymName()
        drafts = WorkoutProgressionIntegration.freeze(exercises: exercises.map(exerciseWithGoalTargets), drafts: drafts)
        guard !paritySessionStarted else { return true }
        startedAt = Date()
        paritySessionStarted = true
        parityFinishedAt = nil
        if coachAccountID == nil {
            WorkoutGym.remember(gymName, for: clientEmail)
            recentGymNames = WorkoutGym.recent(for: clientEmail)
            hiddenGymNames = WorkoutGym.hidden(for: clientEmail)
        }
        refreshEntryReferenceData()
        if coachAccountID == nil, let activeWorkoutStore {
            activeWorkoutStore.start(activeWorkoutSnapshot)
            activeWorkoutStore.claim(owner: activeWorkoutOwner)
            if !previewMode { refreshWorkoutLogActivity() }
        }
        return true
    }

    private func normalizeOptionalGymName() {
        gymName = WorkoutGym.cleaned(gymName) ?? ""
    }

    private func finishWorkoutLater() {
        if sessionWarmUpExercises.isEmpty,
           exercises.allSatisfy({ $0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            closeWorkout(returnToWorkouts: true)
            return
        }
        guard parityStart() else { return }
        leaveWorkout(returnToWorkouts: true)
    }

    private func workoutExitConfirmation(_ action: ExitAction) -> some View {
        let discarding = action == .discard
        let leaveMessage = paritySessionStarted
            ? "Your workout will be available from Resume workout."
            : "Your entered sets will be saved as a draft."
        return WorkoutLoggerActionSheet(
            title: discarding ? "Discard this workout?" : "Leave this workout?",
            message: discarding ? "This removes the current workout draft." : leaveMessage,
            onCancel: { exitConfirmation = nil }
        ) {
            Button(discarding ? "Discard Workout" : "Save and leave", role: discarding ? .destructive : nil) {
                confirmedExit = action
                exitConfirmation = nil
            }
            .buttonStyle(WorkoutLoggerSheetButtonStyle(kind: discarding ? .destructive : .primary))
            .accessibilityIdentifier(discarding ? "workout.confirmDiscard" : "workout.confirmLeave")
        }
        .presentationDetents([.medium, .large])
    }

    private func completeConfirmedExit() {
        guard let action = confirmedExit else { return }
        confirmedExit = nil
        switch action {
        case .leave: leaveWorkout()
        case .discard: discardWorkout()
        }
    }

    private var isDiscardWorkoutDisabled: Bool {
        isLeavingWorkout || isWorkoutEntryLocked || logStore.state == .loading || parityFinishedAt != nil
            || isSyncing
    }

    private var isStartOverDisabled: Bool {
        isDiscardWorkoutDisabled || isAutosaving || logStore.completedAt != nil
            || (exercises.isEmpty && sessionWarmUpExercises.isEmpty)
    }

    private func startOverWorkout() {
        guard !isStartOverDisabled else { return }
        focusedField = nil
        parityFocusedField = nil
        gymNameFocused = false
        let setIDs = Set(drafts.map(\.id))
        let snapshot = OfflineWorkoutSession(
            clientEmail: clientEmail, sessionID: sessionID, workoutTemplateID: workout.id,
            entryDate: dateString, workoutTitle: workout.title, gymName: gymName,
            gymWasChosen: didChooseWorkoutGym, exercises: [], drafts: [],
            baseRemoteUpdatedAt: baseRemoteUpdatedAt, loggedSetsOnly: true
        )

        isStartingOver = true
        Task { @MainActor in
            defer { isStartingOver = false }
            if !previewMode {
                let result = await offlineSyncStore.clearWorkoutProgress(snapshot, setIDs: setIDs)
                guard result == .synced || result == .queued else {
                    parityMessage = "The workout couldn’t be restarted. Try again."
                    return
                }
            }
            hasStartedOver = true
            seedSession = nil
            exercises.removeAll()
            drafts.removeAll()
            groupAssignments.removeAll()
            sessionWarmUpExercises.removeAll()
            restSecondsOverridesByExerciseCode.removeAll()
            substitutionOriginals.removeAll()
            pendingSlotAssignment = nil
            duoSelectedExerciseID = nil
            customWorkoutTitle = nil
            customWorkoutFormat = .single
            parityEnergyBefore = nil
            parityEnergyAfter = nil
            startedAt = Date()
            lastSuccessfulSave = nil
            lastSavedExerciseID = nil
            copiedDraftIDs.removeAll()
            collapsedCompletedGroups.removeAll()
            completedExercisePrompt = nil
            praiseBanner = nil
            parityMessage = nil
            prepareParitySession(addMissingWarmUps: false)
            restoredPersistenceToken = draftRecoveryToken
            if !previewMode { persistActiveWorkout() }
        }
    }

    private func discardWorkout() {
        guard !isDiscardWorkoutDisabled else {
            if isSyncing { parityMessage = "Wait for the workout sync to finish, then try discarding again." }
            return
        }
        focusedField = nil
        parityFocusedField = nil
        gymNameFocused = false
        restTimerStore.dismiss()
        isLeavingWorkout = true
        Task {
            defer { isLeavingWorkout = false }
            if !previewMode {
                await offlineSyncStore.discardDraft(
                    email: clientEmail,
                    workoutTitle: workout.title,
                    entryDate: dateString
                )
                if case .failed(let error) = offlineSyncStore.state {
                    parityMessage = error
                    return
                }
            }
            activeWorkoutStore?.clear(sessionID: sessionID)
            paritySessionStarted = false
            closeWorkout(returnToWorkouts: true)
        }
    }

    private func closeWorkout(returnToWorkouts: Bool) {
        if !previewMode, coachAccountID == nil {
            WorkoutSystemFeatures.shared.endWorkoutActivity(sessionID: sessionID)
        }
        dismiss()
        if returnToWorkouts { openClientWorkouts?() }
    }

    private func leaveWorkout(returnToWorkouts: Bool = false) {
        guard !isLeavingWorkout else { return }
        focusedField = nil
        parityFocusedField = nil
        gymNameFocused = false

        if paritySessionStarted, let activeWorkoutStore {
            persistActiveWorkout()
            if let error = activeWorkoutStore.storageError {
                parityMessage = error
                return
            }
            closeWorkout(returnToWorkouts: returnToWorkouts)
            return
        }

        guard !previewMode, coachAccountID == nil, shouldPersistDraft else {
            closeWorkout(returnToWorkouts: returnToWorkouts)
            return
        }
        isLeavingWorkout = true
        Task {
            await offlineSyncStore.persistDraft(
                email: clientEmail,
                sessionID: sessionID,
                workoutTemplateID: workout.id,
                workoutTitle: workout.title,
                gymName: gymName,
                gymWasChosen: didChooseWorkoutGym,
                entryDate: dateString,
                exercises: exercises,
                drafts: drafts,
                groupAssignments: groupAssignments,
                restTimerOverrides: restSecondsOverridesByExerciseCode,
                warmUpExercises: sessionWarmUpExercises,
                baseRemoteUpdatedAt: baseRemoteUpdatedAt
            )
            isLeavingWorkout = false
            if case .failed(let error) = offlineSyncStore.state {
                parityMessage = error
                return
            }
            closeWorkout(returnToWorkouts: returnToWorkouts)
        }
    }

    private func parityRequestFinish(confirmed: Bool = false, keepPrivate: Bool = false) {
        guard !isWorkoutEntryLocked, !waitsForSyncBeforeFinishing, logStore.state != .loading else { return }
        normalizeOptionalGymName()
        if let message = finishValidationMessage {
            parityMessage = message
            if let invalid = WorkoutParityModel.finishWorkingDrafts(drafts).first(where: { !$0.isCompleted || $0.exerciseName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || WorkoutParityModel.validationMessage(for: $0) != nil }),
               let group = parityGroups.first(where: { $0.exercises.contains(where: { $0.code == invalid.exerciseCode }) }) {
                parityValidation[group.id] = message
                if usesDuoWorkoutLayout,
                   let exercise = group.exercises.first(where: { $0.code == invalid.exerciseCode }) {
                    duoSelectedExerciseID = exercise.id
                    requestedOpenExerciseCode = exercise.code
                }
                scrollRequest = WorkoutScrollRequest(target: "workout.parity.\(group.id)")
            }
            return
        }
        if coachAccountID == nil && !confirmed {
            let candidate: (owner: UUID, timestamp: String)? = autoShareFinishDecision
            autoShareFinishDecision = canOfferAutoShare ? candidate : nil
            parityFinishPrompt = true
            return
        }
        if !paritySessionStarted && !parityStart() { return }
        saveWorkout(intent: .finish, keepPrivate: keepPrivate)
    }

    private var canOfferAutoShare: Bool {
        !previewMode && coachAccountID == nil && parityFinishedAt == nil
            && seedSession == nil && dateString == WorkoutEntryDateFormatter.day.string(from: Date())
    }

    private func refreshAutoShareFinish() async {
        autoShareFinishDecision = nil
        guard canOfferAutoShare,
              let user = AppConfiguration.supabase.auth.currentSession?.user,
              user.email?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                == clientEmail.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              let record = try? await SupabaseAutoWorkoutSharing().read(owner: user.id),
              record.enabled, let timestamp = record.decidedAt, !Task.isCancelled else { return }
        autoShareFinishDecision = (user.id, timestamp)
    }

    private func parityFinishPreview() {
        restTimerStore.dismiss()
        let finishedAt = Date()
        parityFinishedAt = finishedAt
        activeWorkoutStore?.clear(sessionID: sessionID)
        parityMessage = "Preview workout finished. No account or workout history was changed."
        let completedDrafts = drafts + WorkoutWarmUpExercise.loggedDrafts(sessionWarmUpExercises)
        let analysis = WorkoutAnalysis.fromSavedDrafts(workoutTitle: workoutLogTitle, entryDate: dateString, sessionID: sessionID,
            drafts: completedDrafts, durationSeconds: max(1, Int(finishedAt.timeIntervalSince(startedAt))), gymName: gymName,
            completedAt: finishedAt, history: parityHistory, historyComplete: true, exerciseIdentity: entryReferenceData.exerciseIdentity)
        completionCelebration = WorkoutPraiseEvaluator.strength(clientEmail: clientEmail, workoutTitle: workoutLogTitle,
            entryDate: dateString, startedAt: startedAt, drafts: completedDrafts, history: parityHistory, weeklyGoal: weeklyWorkoutGoal,
            sessionID: sessionID, recordAwards: false, analysis: analysis, gymName: gymName, shareFormat: workoutShareFormat)
    }

    private func parityReset() {
        if !previewMode, coachAccountID == nil {
            WorkoutSystemFeatures.shared.endWorkoutActivity(sessionID: sessionID)
        }
        activeWorkoutStore?.clear(sessionID: sessionID)
        completedExercisePrompt = nil
        queuedParityLogIDs.removeAll()
        queuedParityKeyboardFocus.removeAll()
        restTimerStore.dismiss()
        restSecondsOverridesByExerciseCode.removeAll()
        sessionWarmUpExercises.removeAll()
        sessionID = UUID()
        baseRemoteUpdatedAt = nil
        paritySessionStarted = false
        parityFinishedAt = nil
        parityMessage = nil
        exercises = isCustomWorkout && !isGeneratedWorkout ? [] : workout.exercises
        customWorkoutTitle = nil
        drafts = initialDrafts(for: exercises)
        groupAssignments = isCustomWorkout && !isGeneratedWorkout ? [:] : WorkoutSequencePlanner.inferredAssignments(for: workout)
        prepareParitySession()
    }

    private func parityExerciseDetails(_ exercise: Exercise) -> some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    ForEach(Array(["Summary", "History", "How to"].enumerated()), id: \.offset) { index, title in
                        Button {
                            selectedExerciseDetailTab = index
                        } label: {
                            VStack(spacing: 8) {
                                Text(title)
                                    .font(FWBFont.sized(12).weight(.semibold))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.75)
                                    .frame(maxWidth: .infinity)
                                Rectangle()
                                    .fill(selectedExerciseDetailTab == index ? Color.fwbLime : .clear)
                                    .frame(height: 3)
                            }
                            .foregroundStyle(selectedExerciseDetailTab == index ? Color.fwbLime : Color.fwbMuted)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
                .accessibilityIdentifier("workout.exerciseDetails.tabs")

                if selectedExerciseDetailTab == 0 {
                    WorkoutExerciseHistoryScreen(
                        exerciseName: exercise.name, sessions: loggerRecordHistory,
                        showsProgress: true, showsSessions: false, heroMedia: media(for: exercise),
                        exerciseIdentity: entryReferenceData.exerciseIdentity
                    )
                } else if selectedExerciseDetailTab == 1 {
                    WorkoutExerciseHistoryScreen(
                        exerciseName: exercise.name, sessions: loggerRecordHistory,
                        showsProgress: false, showsSessions: true, exerciseIdentity: entryReferenceData.exerciseIdentity
                    )
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {
                            let exerciseMedia = media(for: exercise)
                            if exerciseMedia.hasVisual {
                                ExerciseGuideArtwork(media: exerciseMedia)
                            }
                            Text(exercise.name.fwbTitleCased)
                                .font(FWBFont.title2.weight(.bold))
                                .foregroundStyle(Color.fwbWarmWhite)
                            ExerciseDemoLink(exercise: exercise, demoURL: exerciseMedia.fallbackDemoURL)
                            if exercise.instructionSteps.isEmpty {
                                Text("Instructions are not available for this exercise yet.")
                                    .foregroundStyle(Color.fwbMuted)
                            } else {
                                ForEach(Array(exercise.instructionSteps.enumerated()), id: \.offset) { index, step in
                                    HStack(alignment: .top, spacing: 12) {
                                        Text("\(index + 1).")
                                            .font(FWBFont.body.weight(.bold))
                                        Text(step).font(FWBFont.body)
                                    }
                                    .foregroundStyle(Color.fwbWarmWhite)
                                    .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(20)
                    }
                }
            }
            .background(Color.fwbBackground)
            .fwbInlinePageTitle(Text(exercise.name.fwbTitleCased))
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { parityExercise = nil } } }
        }
    }

    private var isCustomWorkout: Bool {
        hasStartedOver || workout.format.lowercased() == "custom"
    }

    private var isGeneratedWorkout: Bool {
        openedGeneratedWorkout && !hasStartedOver
    }

    private var usesSingleSetCustomDefaults: Bool {
        coachAccountID == nil && isCustomWorkout && !isGeneratedWorkout
    }

    private var isQuickWorkout: Bool {
        usesSingleSetCustomDefaults && (hasStartedOver || workout.focus == "Build your own")
    }

    private var addsAutomaticWarmUp: Bool {
        !usesSingleSetCustomDefaults && (!isCustomWorkout || isGeneratedWorkout || customWorkoutFormat != .single)
    }

    private var generatedQuickWorkoutTitle: String {
        var muscles: [String] = []
        for exercise in exercises {
            let catalogCategory = ExerciseLibrary.category(for: exercise.name)
            guard let raw = (entryReferenceData.suggestionMuscleLabels[ExerciseNameIdentity.key(for: exercise.name)]?
                .components(separatedBy: " · ").first
                ?? (catalogCategory?.lowercased() == "other" ? nil : catalogCategory)
                ?? Self.muscleHint(in: exercise.name))?.lowercased() else { continue }
            let muscle: String
            switch raw {
            case let value where value.contains("glute"): muscle = "Glutes"
            case let value where value.contains("quad") || value.contains("hamstring") || value.contains("calf") || value.contains("leg"): muscle = "Legs"
            case let value where value.contains("chest") || value.contains("pectoral"): muscle = "Chest"
            case let value where value.contains("back") || value.contains("lat"): muscle = "Back"
            case let value where value.contains("shoulder") || value.contains("delt"): muscle = "Shoulders"
            case let value where value.contains("bicep") || value.contains("tricep") || value.contains("arm") || value.contains("forearm"): muscle = "Arms"
            case let value where value.contains("ab") || value.contains("core"): muscle = "Core"
            default: muscle = raw.trimmingCharacters(in: .whitespacesAndNewlines).capitalized
            }
            if !muscle.isEmpty && !muscles.contains(muscle) { muscles.append(muscle) }
        }
        guard !muscles.isEmpty else {
            guard let first = exercises.first(where: { !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
                return hasStartedOver ? WorkoutLibraryView.customWorkout.title : workout.title
            }
            return String(first.name.fwbTitleCased.prefix(70)) + " Workout"
        }
        if muscles.count > 3 { return "Full Body Workout" }
        return muscles.joined(separator: " & ") + " Workout"
    }

    private var workoutLogTitle: String {
        guard isCustomWorkout else { return workout.title }
        return customWorkoutTitle ?? generatedQuickWorkoutTitle
    }

    private static func muscleHint(in name: String) -> String? {
        let lower = name.lowercased()
        if lower.contains("glute") || lower.contains("hip thrust") { return "Glutes" }
        if lower.contains("quad") || lower.contains("hamstring") || lower.contains("leg") || lower.contains("squat") { return "Legs" }
        if lower.contains("chest") || lower.contains("bench press") { return "Chest" }
        if lower.contains("shoulder") || lower.contains("delt") { return "Shoulders" }
        if lower.contains("bicep") || lower.contains("tricep") { return "Arms" }
        if lower.contains("back") || lower.contains("row") || lower.contains("pulldown") { return "Back" }
        if lower.contains("ab ") || lower.contains("crunch") || lower.contains("plank") { return "Core" }
        return nil
    }

    private var quickWorkoutTitleControl: some View {
        Button {
            titleDraft = workoutLogTitle
            isEditingWorkoutTitle = true
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "pencil.line")
                    .foregroundStyle(Color.fwbLime)
                Text(workoutLogTitle.fwbWorkoutDisplayTitle.fwbTitleCased)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .foregroundStyle(Color.fwbMuted)
            }
            .font(FWBFont.subheadline.weight(.semibold))
            .foregroundStyle(Color.fwbWarmWhite)
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .background(Color.fwbCard, in: RoundedRectangle(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Color.fwbLine) }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Change workout title, currently \(workoutLogTitle)")
        .accessibilityIdentifier("workout.quickTitle")
    }

    private var pickerApprovedExercises: [ApprovedExercise] {
#if DEBUG
        let entries = previewMode ? WorkoutGeneratorAuditRootView.library : exerciseLibraryStore.exercises
#else
        let entries = exerciseLibraryStore.exercises
#endif
        return entries.filter { shouldSuggestExercise($0.name) }
    }

    private var customWorkoutFormatBinding: Binding<CustomWorkoutFormat> {
        Binding(
            get: { customWorkoutFormat },
            set: { updateCustomWorkoutFormat($0) }
        )
    }

    @ViewBuilder
    private var customExerciseActions: some View {
        if isCustomWorkout && customWorkoutFormat != .single {
            Button {
                pendingSlotAssignment = nil
                exerciseEditorRequest = ExerciseEditorRequest(mode: .add(.newCircuit))
            } label: {
                Label(customWorkoutFormat == .superset ? "ADD SUPERSET EXERCISES" : "ADD CIRCUIT EXERCISES",
                      systemImage: "plus")
            }
            .buttonStyle(FWBSecondaryButtonStyle())
            .accessibilityIdentifier("workout.addGroupedExercises")
        } else if isCustomWorkout {
            CustomExerciseNameComposer(
                suggestions: suggestionNames,
                suggestionMuscleLabels: entryReferenceData.suggestionMuscleLabels,
                approvedExercises: exerciseLibraryStore.exercises,
                format: customWorkoutFormat
            ) { exerciseName, placement in
                applyExerciseEdits(ExerciseEditorRequest(mode: .add(placement)), exerciseNames: [exerciseName])
            }
        } else {
            Button {
                exerciseEditorRequest = ExerciseEditorRequest(mode: .add(.currentGroup))
            } label: {
                Label("ADD EXERCISE", systemImage: "plus")
            }
            .buttonStyle(FWBSecondaryButtonStyle())
            .accessibilityIdentifier("workout.addExercise")
        }
    }

    private var entryStyle: WorkoutEntryStyle {
        workout.format.lowercased() == "mobility" ? .mobility : .strength
    }

    private var suggestionNames: [String] {
        entryReferenceData.suggestionNames.filter(shouldSuggestExercise)
    }

    private func shouldSuggestExercise(_ name: String) -> Bool {
        coachAccountID != nil || !retiredClientPickerLabels.contains(ExerciseNameIdentity.key(for: name))
    }

    private func refreshEntryReferenceData() {
        entryReferenceRefresh?.cancel()
        let exercises = exercises
        let suggestions = suggestedExercises
        let approved = exerciseLibraryStore.exercises
        let historyNames = suggestionStore.historyNames
        let history = entryHistory
        let gym = selectedRecordGym
        let date = dateString
        let session = sessionID
        entryReferenceRefresh = Task {
            // The first render can receive saved sets, history, and catalog updates together.
            do { try await Task.sleep(for: .milliseconds(32)) } catch { return }
            let worker = Task.detached(priority: .userInitiated) {
                WorkoutEntryReferenceData.make(exercises: exercises, suggestedExercises: suggestions,
                    approvedExercises: approved, historyNames: historyNames, history: history,
                    gymName: gym, before: date, excluding: session)
            }
            let data = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
            guard !Task.isCancelled else { return }
            entryReferenceData = data
        }
    }

    private struct ProgressionReferenceRow: Equatable {
        let code: String
        let name: String
        let number: Int
        let type: WorkoutSetType
        let target: WorkoutProgressionConfig?
        let isCompleted: Bool
    }

    private var progressionReferenceRows: [ProgressionReferenceRow] {
        drafts.map { draft in
            ProgressionReferenceRow(code: draft.exerciseCode, name: draft.exerciseName, number: draft.setNumber,
                                    type: draft.setType, target: draft.progressionTarget, isCompleted: draft.isCompleted)
        }
    }

    private func exerciseWithGoalTargets(_ exercise: Exercise) -> Exercise {
        WorkoutProgressionIntegration.withGoalTargets(exercise, drafts: drafts,
                                                     goals: usesSingleSetCustomDefaults ? fitnessGoals : nil)
    }

    private func refreshProgressionRecommendations() {
        progressionRefresh?.cancel()
        // Clear stale suggestions while the snapshot for the new plan or gym loads.
        if !progressionRecommendations.isEmpty { progressionRecommendations = [:] }
        guard didLoadSession, !exercises.isEmpty else { return }

        let exercises = exercises
        let drafts = drafts
        let sessions = parityHistory
        let gym = coachAccountID == nil ? gymName : nil
        let goals = usesSingleSetCustomDefaults ? fitnessGoals : nil
        let historyComplete = previewMode || achievementHistoryStore.hasCompleteHistory
        let sessionID = sessionID
        progressionRefresh = Task {
            do { try await Task.sleep(for: .milliseconds(32)) } catch { return }
            let worker = Task.detached(priority: .userInitiated) {
                WorkoutProgressionIntegration.loggerRecommendations(exercises: exercises, drafts: drafts,
                    sessions: sessions, gym: gym, goals: goals, sessionID: sessionID, historyComplete: historyComplete)
            }
            let recommendations = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
            guard !Task.isCancelled else { return }
            progressionRecommendations = recommendations
        }
    }

    private func applyProgressionTargets(_ exercise: Exercise) {
        guard didLoadSession, let suggestion = progressionRecommendations[exercise.code], !suggestion.targets.isEmpty else { return }
        drafts = WorkoutProgressionIntegration.freeze(exercises: [exerciseWithGoalTargets(exercise)], drafts: drafts)
        drafts = WorkoutProgressionIntegration.applying(suggestion.targets, to: exercise, drafts: drafts)
        parityMessage = "Suggested targets filled the empty working-set fields. Adjust any value before logging."
        refreshProgressionRecommendations()
        persistActiveWorkout()
    }

    private var sequenceSections: [WorkoutSequenceSection] {
        WorkoutRoundLayout.sections(exercises: exercises, assignments: groupAssignments, preserveSingleGroups: isCustomWorkout)
    }

    private var exerciseNavigationRows: [WorkoutExerciseNavigationRow] {
        let orderedSections = isCustomWorkout && customWorkoutFormat != .single
            ? WorkoutRoundLayout.groupSlots(sections: sequenceSections, format: customWorkoutFormat).compactMap(\.section)
            : sequenceSections
        let inlineCardioIDs = Set(inlineCardioGroups.flatMap(\.exercises).map(\.id))
        return orderedSections.flatMap { section in
            section.exercises.map { exercise in
                let sets = drafts.filter { matches($0, exercise) && !$0.isWarmUp }
                let nextSet = sets.first(where: { !$0.isCompleted }) ?? sets.first
                let target = inlineCardioIDs.contains(exercise.id) ? "workout.inlineCardio"
                    : nextSet.map { "workout.parity.draft.\($0.id)" }
                        ?? "workout.parity.\(parityGroups.first(where: { $0.exercises.contains(where: { $0.id == exercise.id }) })?.id ?? "")"
                return WorkoutExerciseNavigationRow(
                    id: exercise.id,
                    label: displayExerciseLabel(exercise),
                    title: exercise.name.isEmpty ? "Exercise" : exercise.name,
                    group: section.assignment.map(displayGroupLabel),
                    completed: sets.filter(\.isCompleted).count,
                    total: sets.count,
                    target: target
                )
            }
        }
    }

    private func publishWatchWorkout() {
        guard !previewMode, didLoadSession, paritySavingGroup == nil,
              let account = AppleCompanionCoordinator.shared.account,
              account.email.lowercased() == clientEmail.lowercased() else { return }
        if let active = activeWorkoutStore?.session, active.id != sessionID { return }
        let session = sessionID.uuidString.lowercased()
        if coachAccountID == nil { refreshWorkoutLogActivity() }
        restTimerStore.companionSessionID = session
        AppleCompanionCoordinator.shared.attachLogger(sessionID: session, tabID: clientNavigationTabID,
            refresh: { publishWatchWorkout() }, logSet: { command in await saveWatchSet(command) },
            finishWorkout: { command in await finishWatchWorkout(command) })
        guard parityFinishedAt == nil, let (exercise, draft, round) = watchCurrentSet else {
            WatchCompanionBridge.shared.publish(workout: nil)
            return
        }
        func makeSnapshot(for exercise: Exercise, draft: WorkoutSetDraft, round: FWBWatchWorkoutRound?) -> FWBWatchWorkoutSnapshot {
            FWBWatchWorkoutSnapshot(
                accountID: account.id.uuidString.lowercased(), sessionID: session,
                title: String(workoutLogTitle.prefix(160)), exerciseID: exercise.id,
                exerciseName: String(exercise.name.prefix(160)),
                setID: draft.id.uuidString.lowercased(), setNumber: draft.setNumber,
                totalSets: drafts.filter { matches($0, exercise) && !$0.isWarmUp }.count,
                suggestedWeight: Double(draft.weight), suggestedReps: Int(draft.reps), weightUnit: "lb",
                setType: draft.setType.rawValue, suggestedDurationSeconds: Double(draft.duration),
                round: round
            )
        }
        var snapshot = makeSnapshot(for: exercise, draft: draft, round: round)
        var projectedDrafts = drafts
        var upcoming: [FWBWatchWorkoutSnapshot] = []
        var currentSetID = draft.id
        // Leave room in WatchConnectivity's context for receipts and rest timers.
        while upcoming.count < 48, let index = projectedDrafts.firstIndex(where: { $0.id == currentSetID }) {
            projectedDrafts[index].isCompleted = true
            guard let (nextExercise, nextDraft, nextRound) = watchSet(in: projectedDrafts) else { break }
            upcoming.append(makeSnapshot(for: nextExercise, draft: nextDraft, round: nextRound))
            currentSetID = nextDraft.id
        }
        snapshot.upcomingSets = upcoming
        WatchCompanionBridge.shared.publish(workout: snapshot)
        WorkoutSystemFeatures.shared.updateAssignedWorkout(title: workout.title, scheduledDate: entryDate)
    }

    private var watchCurrentSet: (exercise: Exercise, draft: WorkoutSetDraft, round: FWBWatchWorkoutRound?)? {
        watchSet(in: drafts)
    }

    private func watchSet(in workoutDrafts: [WorkoutSetDraft])
        -> (exercise: Exercise, draft: WorkoutSetDraft, round: FWBWatchWorkoutRound?)? {
        let workingDrafts = workoutDrafts.filter { !$0.isWarmUp }
        let remaining = workingDrafts.filter { !$0.isCompleted }
        if let step = WorkoutSequencePlanner.guidedStep(sections: sequenceSections, drafts: workingDrafts),
           let exercise = exercises.first(where: { $0.id == step.exerciseID }),
           let draft = remaining.first(where: { matches($0, exercise) && $0.setNumber == step.round }) {
            let round = FWBWatchWorkoutRound(
                title: groupAssignments[exercise.id]?.kind.title ?? step.groupLabel,
                number: step.round, total: step.roundCount,
                exercisePosition: step.position, exerciseCount: step.exerciseCount
            )
            return (exercise, draft, round)
        }
        for section in sequenceSections {
            for exercise in section.exercises where !exercise.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if let draft = remaining.filter({ matches($0, exercise) }).min(by: { $0.setNumber < $1.setNumber }) {
                    return (exercise, draft, nil)
                }
            }
        }
        return nil
    }

    private func refreshWorkoutLogActivity() {
        let features = WorkoutSystemFeatures.shared
        guard loggerIsVisible, paritySessionStarted, parityFinishedAt == nil,
              AppleCompanionCoordinator.shared.account?.email.lowercased() == clientEmail.lowercased(),
              activeWorkoutStore?.storageError == nil,
              activeWorkoutStore?.session?.id == sessionID else {
            features.endWorkoutActivity(sessionID: sessionID)
            return
        }
        var summary: FWBWorkoutLogActivityAttributes.SetSummary?
        if !isWorkoutEntryLocked, !isSyncing, paritySavingGroup == nil,
           let step = guidedStep,
           let exercise = exercises.first(where: { $0.id == step.exerciseID }),
           let draft = drafts.first(where: { matches($0, exercise) && !$0.isWarmUp
                                             && !$0.isCompleted && $0.setNumber == step.round }) {
            let title = String(exercise.name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
            if !title.isEmpty {
                var load: String?
                if draft.setType != .timed, let weight = Double(draft.weight), weight.isFinite, weight >= 0,
                   let reps = Int(draft.reps), reps > 0 {
                    load = "\(weight.formatted(.number.precision(.fractionLength(0...2)))) lb × \(reps)"
                }
                let ordered = drafts.filter { matches($0, exercise) && !$0.isWarmUp }
                    .sorted { $0.setNumber < $1.setNumber }
                if let index = ordered.firstIndex(where: { $0.id == draft.id }) {
                    summary = .init(exercise: title, number: index + 1, total: ordered.count, load: load)
                }
            }
        }
        features.updateWorkoutActivity(sessionID: sessionID, set: summary)
    }

    private func saveWatchSet(_ command: FWBWatchCommand) async -> FWBWatchCommandOutcome {
        guard !previewMode, didLoadSession, parityFinishedAt == nil,
              sessionID.uuidString.lowercased() == command.sessionID else { return .rejected("This workout is no longer open.") }
        if let active = activeWorkoutStore?.session, active.id != sessionID {
            return .rejected("Another workout is now active. Refresh your Watch.")
        }
        guard !isWorkoutSetEntryLocked, !isSyncing, !isAutosaving, paritySavingGroup == nil else {
            return .deferred("Finishing an earlier save. Keep this workout open on iPhone.")
        }
        guard let index = drafts.firstIndex(where: { $0.id.uuidString.lowercased() == command.setID }),
              let exercise = exercises.first(where: { $0.id == command.exerciseID }),
              matches(drafts[index], exercise), !drafts[index].isWarmUp else { return .rejected("This set changed on iPhone.") }
        if drafts[index].isCompleted { return .accepted }
        guard watchCurrentSet?.draft.id == drafts[index].id else {
            return .rejected("A different set is now active. Refresh your Watch.")
        }
        var edited = drafts[index]
        edited.weight = Self.numberString(command.weight ?? 0)
        if edited.setType == .timed {
            guard let seconds = command.durationSeconds, seconds.isFinite, seconds > 0, seconds <= 86_400 else { return .rejected("Enter a valid duration.") }
            edited.duration = Self.numberString(seconds)
            edited.reps = ""
        } else {
            guard let reps = command.reps, reps > 0, let weight = command.weight, weight.isFinite, weight >= 0 else { return .rejected("Enter a valid weight and rep count.") }
            edited.reps = String(reps)
        }
        if let message = WorkoutParityModel.validationMessage(for: edited) { return .rejected(message) }
        guard parityStart() else { return .rejected("The workout is still loading on iPhone. Try again shortly.") }
        edited.progressionTarget = drafts[index].progressionTarget
        edited.isCompleted = true
        drafts[index] = edited
        paritySavingGroup = "watch"
        let savedSessionID = sessionID
        let token = draftPersistenceToken
        let result = await offlineSyncStore.save(email: clientEmail, sessionID: savedSessionID,
            workoutTemplateID: workout.id, workoutTitle: workoutLogTitle, gymName: gymName,
            gymWasChosen: didChooseWorkoutGym, entryDate: dateString,
            exercises: exercises, drafts: drafts, groupAssignments: groupAssignments,
            warmUpExercises: sessionWarmUpExercises,
            baseRemoteUpdatedAt: baseRemoteUpdatedAt, isFinished: false, loggedSetsOnly: true)
        paritySavingGroup = nil
        guard result == .synced || result == .queued else {
            if let current = drafts.firstIndex(where: { $0.id == edited.id }) { drafts[current].isCompleted = false }
            return .deferred("Your set could not be saved yet. Open \(FWBBrand.productName) on iPhone to retry.")
        }
        guard sessionID == savedSessionID else { return .accepted }
        lastAutosavedPersistenceToken = token
        lastSuccessfulSave = .progress
        handleSetCompletion(for: exercise, draft: edited, isCompleted: true)
        persistActiveWorkout()
        publishWatchWorkout()
        return .accepted
    }

    private func finishWatchWorkout(_ command: FWBWatchCommand) async -> FWBWatchCommandOutcome {
        guard !previewMode, didLoadSession, coachAccountID == nil, paritySessionStarted,
              sessionID.uuidString.lowercased() == command.sessionID else {
            return .deferred("Open this workout in GRUNTR on your iPhone to finish syncing.")
        }
        if parityFinishedAt != nil { return .accepted }
        guard !isWorkoutEntryLocked, logStore.state != .loading else {
            return .deferred("Finishing an earlier save. Keep this workout open on iPhone.")
        }
        if let message = finishValidationMessage {
            return .rejected(message)
        }
        let result: OfflineWorkoutSaveResult = await withCheckedContinuation { continuation in
            saveWorkout(intent: .finish, keepPrivate: true, onSaveResult: { continuation.resume(returning: $0) })
        }
        switch result {
        case .synced, .queued: return .accepted
        case .invalid: return .deferred("Your workout couldn’t be saved yet. Open GRUNTR on iPhone to retry.")
        }
    }

    private var guidedStep: GuidedWorkoutStep? {
        WorkoutSequencePlanner.guidedStep(sections: sequenceSections, drafts: drafts.filter { !$0.isWarmUp })
    }

    private func media(for exercise: Exercise) -> ExerciseMedia {
        let approved = ExerciseMedia.approvedMatch(for: exercise.name, in: exerciseLibraryStore.exercises)

        func url(_ value: String?) -> URL? {
            guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !value.isEmpty else { return nil }
            return URL(string: value)
        }

        let imageURL = url(approved?.imageURL)
        return ExerciseMedia(
            imageURL: imageURL,
            thumbnailURL: ExerciseMediaURL.thumbnail(for: imageURL),
            instructions: (approved?.instructions.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap {
                $0.isEmpty ? nil : $0
            } ?? exercise.instructionSteps.joined(separator: "\n"),
            primaryMuscle: approved?.primaryMuscle.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
            equipment: approved?.equipment.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
            fallbackDemoURL: ExerciseMediaURL.preferredDemoURL(
                for: exercise,
                approvedDemoURL: approved?.demoURL,
                approvedMotionURL: approved?.motionURL
            ),
            motionURL: ExerciseMediaURL.approvedMotionURL(approved?.motionURL),
            anatomyAssetName: BundledExerciseAnatomy.assetName(for: exercise.name, approvedID: approved?.id)
        )
    }

    @ViewBuilder
    private func exerciseCard(for exercise: Exercise, initiallyExpanded: Bool? = nil, groupedSummary: Bool = false) -> some View {
        let index = exercises.firstIndex(where: { $0.id == exercise.id }) ?? 0
        let step = guidedStep
        VStack(spacing: 10) {
        WorkoutExerciseLogCard(
            exercise: exercise,
            groupedSummary: groupedSummary,
            exerciseLabel: displayExerciseLabel(exercise),
            drafts: $drafts,
            focusedField: $focusedField,
            entryStyle: entryStyle,
            preferredEffortScale: preferredEffortScale,
            demoURL: media(for: exercise).fallbackDemoURL,
            previousSets: PreviousWorkoutResults.sets(
                for: exercise,
                before: dateString,
                in: entryHistory,
                gymName: coachAccountID == nil ? gymName : nil,
                exerciseIdentity: entryReferenceData.exerciseIdentity
            ),
            historySessions: loggerRecordHistory,
            personalBestWeight: displayedPersonalRecord(for: exercise, setType: .working)?.weightUsed,
            isPreviousHistoryLoading: achievementHistoryStore.state == .idle
                || achievementHistoryStore.state == .loading,
            editableName: isCustomWorkout ? nameBinding(for: exercise) : nil,
            suggestions: suggestionNames,
            suggestionMuscleLabels: entryReferenceData.suggestionMuscleLabels,
            approvedExercises: exerciseLibraryStore.exercises,
            substitutedFromName: substitutionOriginals[exercise.code]?.name,
            copySource: copySource(for: exercise),
            isCopyHistoryLoading: achievementHistoryStore.state == .idle
                || achievementHistoryStore.state == .loading,
            copiedDraftIDs: copiedDraftIDs,
            initiallyExpanded: initiallyExpanded
                ?? (isCustomWorkout || index == 0 || step?.exerciseID == exercise.id),
            guidedRoundText: step?.exerciseID == exercise.id
                ? "Round \(step?.round ?? 1) · exercise \(step?.position ?? 1) of \(step?.exerciseCount ?? 1)"
                : nil,
            isGuidedCurrent: step?.exerciseID == exercise.id,
            isNavigationTarget: navigationTargetExerciseID == exercise.id,
            isSavingProgress: isSyncing && activeExerciseSaveID == exercise.id,
            didSaveProgress: lastSavedExerciseID == exercise.id,
            saveProgressDisabled: isSyncing || logStore.state == .loading,
            onAddSet: { addSet(to: exercise) },
            onDeleteSet: { deleteSet($0, from: exercise) },
            onCopyLastWorkout: { source in
                copyLastWorkout(source, to: exercise)
            },
            onCopyPreviousSet: { draftID in
                copyPreviousSet(draftID, for: exercise)
            },
            onDraftEdited: { copiedDraftIDs.remove($0) },
            onSetCompletionChanged: { draft, isCompleted in
                handleSetCompletion(
                    for: exercise,
                    draft: draft,
                    isCompleted: isCompleted
                )
            },
            onInsertWarmUps: { plans in
                insertWarmUps(plans, for: exercise)
            },
            onSetTypeChanged: { draftID, setType in
                updateSetType(setType, for: draftID, in: exercise)
            },
            onSetLabelChanged: { draftID, label in
                updateSetLabel(label, for: draftID, in: exercise)
            },
            onExerciseNameSuggestionSelected: {
                if let renamedExercise = exercises.first(where: { $0.code == exercise.code }) {
                    offerHistoryCopy(for: renamedExercise)
                }
            },
            onSubstituteExercise: {
                exerciseEditorRequest = ExerciseEditorRequest(mode: .substitute(exercise))
            },
            onRevertSubstitution: {
                revertSubstitution(for: exercise)
            },
            onDeleteExercise: {
                pendingExerciseRemoval = exercise
            },
            onSaveProgress: {
                saveExerciseProgress(for: exercise)
            },
            onSendFormCheck: {
                guard coachAccountID == nil else { return }
                formCheckContext = FormCheckContext(
                    exerciseCode: exercise.code,
                    exerciseName: exercise.name,
                    workoutTitle: workoutLogTitle
                )
            },
            allowsClientActions: coachAccountID == nil
        )
            exerciseNavigationButton(after: exercise)
        }
        .id("workout.exercise.\(exercise.id)")
    }

    @ViewBuilder
    private func exerciseNavigationButton(after exercise: Exercise) -> some View {
        if let index = exercises.firstIndex(where: { $0.id == exercise.id }),
           exercises.indices.contains(index + 1) {
            let nextExercise = exercises[index + 1]
            Button {
                focusedField = nil
                navigationTargetExerciseID = nextExercise.id
                scrollRequest = WorkoutScrollRequest(target: "workout.exercise.\(nextExercise.id)")
            } label: {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("GO TO NEXT EXERCISE")
                            .font(FWBFont.sized(13).weight(.bold))
                            .tracking(0.5)
                        Text(nextExercise.name.isEmpty ? "Exercise \(index + 2)" : nextExercise.name.fwbTitleCased)
                            .font(FWBFont.sized(11).weight(.medium))
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "arrow.down")
                        .font(FWBFont.sized(15).weight(.bold))
                }
            }
            .buttonStyle(FWBPrimaryButtonStyle())
            .accessibilityLabel("Go to next exercise, \(nextExercise.name.isEmpty ? "Exercise \(index + 2)" : nextExercise.name)")
            .accessibilityIdentifier("workout.nextExercise.\(exercise.id)")
        } else {
            Button {
                focusedField = nil
                navigationTargetExerciseID = nil
                scrollRequest = WorkoutScrollRequest(target: "workout.summary")
            } label: {
                HStack(spacing: 12) {
                    Text("REVIEW & FINISH")
                        .tracking(0.5)
                    Spacer(minLength: 8)
                    Image(systemName: "arrow.down")
                }
            }
            .buttonStyle(FWBSecondaryButtonStyle())
            .accessibilityLabel("Review workout and finish")
            .accessibilityIdentifier("workout.reviewAndFinish")
        }
    }

    @ViewBuilder
    private func groupedSection(_ section: WorkoutSequenceSection, assignment: WorkoutGroupAssignment) -> some View {
        let groupIsComplete = isGroupedSectionComplete(section, assignment: assignment)
        let isCollapsed = collapsedCompletedGroups.contains(section.id)
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.easeOut(duration: 0.18)) {
                    if isCollapsed { collapsedCompletedGroups.remove(section.id) }
                    else { collapsedCompletedGroups.insert(section.id) }
                }
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(displayGroupLabel(assignment))
                        .font(FWBFont.sized(21).weight(.bold))
                        .foregroundStyle(Color.fwbWarmWhite)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Spacer(minLength: 8)
                    Text("\(section.exercises.reduce(0) { $0 + completedRounds(for: section)[$1.id, default: 0] }) / \(section.exercises.reduce(0) { $0 + roundTargets(for: section)[$1.id, default: 0] }) complete")
                        .font(FWBFont.sized(11).weight(.semibold))
                        .foregroundStyle(Color.fwbLime)
                        .lineLimit(1)
                    Image(systemName: isCollapsed ? "chevron.down" : "chevron.up")
                        .font(FWBFont.footnote.bold())
                        .foregroundStyle(Color.fwbMuted)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(displayGroupLabel(assignment)), \(isCollapsed ? "expand" : "collapse")")
            .padding(.vertical, 4)

            if isCollapsed {
                Text(section.exercises.map(\.name).joined(separator: " · "))
                    .font(FWBFont.footnote)
                    .foregroundStyle(Color.fwbMuted)
                    .lineLimit(1)
            } else {
            ForEach(section.exercises) { exercise in
                exerciseCard(for: exercise, initiallyExpanded: false, groupedSummary: true)
            }

            if isCustomWorkout {
                let target = assignment.kind == .superset ? 2 : 3
                if section.exercises.count < target {
                    Button {
                        pendingSlotAssignment = assignment
                        exerciseEditorRequest = ExerciseEditorRequest(mode: .add(.currentGroup))
                    } label: {
                        Label("Input exercise name here", systemImage: "plus")
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(LoggerCompactButtonStyle())
                }
            }

            HStack(spacing: 12) {
                Button {
                    let lastRoundIDs = WorkoutRoundLayout.lastRoundSetIDs(exercises: section.exercises, drafts: drafts)
                    for exercise in section.exercises {
                        for draft in drafts.filter({ matches($0, exercise) && lastRoundIDs.contains($0.id) }) {
                            deleteSet(draft.id, from: exercise)
                        }
                    }
                } label: { Image(systemName: "minus").frame(width: 44) }
                .buttonStyle(LoggerCompactButtonStyle())
                .accessibilityLabel("Remove last round")
                .disabled(roundCount(for: section) <= 1)
                Text("Rounds  \(roundCount(for: section))")
                    .font(FWBFont.sized(13).weight(.semibold))
                    .frame(maxWidth: .infinity)
                Button {
                    for exercise in section.exercises { addSet(to: exercise) }
                } label: { Image(systemName: "plus").frame(width: 44) }
                .buttonStyle(LoggerCompactButtonStyle())
                .accessibilityLabel("Add round")
            }

            let warmUps = drafts.filter { draft in draft.isWarmUp && section.exercises.contains { matches(draft, $0) } }
            if !warmUps.isEmpty {
                Text("Warm-up")
                    .font(FWBFont.sized(13).weight(.semibold))
                LoggerTableHeadings(entryStyle: entryStyle, firstTitle: "Exercise")
                ForEach(warmUps) { draft in
                    if let exercise = section.exercises.first(where: { matches(draft, $0) }) {
                        groupedSetRow(draft, exercise: exercise, section: section)
                    }
                }
            }

            ForEach(1...max(roundCount(for: section), 1), id: \.self) { round in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Round \(round)")
                            .font(FWBFont.sized(13).weight(.semibold))
                        Spacer(minLength: 6)
                        if round > 1 {
                            Button {
                                for exercise in section.exercises {
                                    if let draft = drafts.first(where: { matches($0, exercise) && !$0.isWarmUp && $0.setNumber == round }), !draft.containsEntry {
                                        copyPreviousSet(draft.id, for: exercise)
                                    }
                                }
                            } label: {
                                Label("Copy previous", systemImage: "doc.on.doc")
                            }
                            .buttonStyle(LoggerCompactButtonStyle())
                            .accessibilityHint("Copies the previous round into empty sets only")
                        }
                    }
                    LoggerTableHeadings(entryStyle: entryStyle, firstTitle: "Exercise")
                    ForEach(section.exercises) { exercise in
                        if let draft = drafts.first(where: { matches($0, exercise) && !$0.isWarmUp && $0.setNumber == round }) {
                            groupedSetRow(draft, exercise: exercise, section: section)
                        }
                    }
                    let roundDrafts = drafts.filter { draft in !draft.isWarmUp && draft.setNumber == round && section.exercises.contains { matches(draft, $0) } }
                    let completed = !roundDrafts.isEmpty && roundDrafts.allSatisfy(\.isCompleted)
                    Button {
                        for exercise in section.exercises {
                            if let draft = drafts.first(where: { matches($0, exercise) && !$0.isWarmUp && $0.setNumber == round }) {
                                handleSetCompletion(for: exercise, draft: draft, isCompleted: !completed)
                            }
                        }
                    } label: {
                        Label(completed ? "Round complete" : "Log round", systemImage: completed ? "checkmark.circle.fill" : "checkmark")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(LoggerCompactButtonStyle(accented: true))
                    .disabled(!completed && (roundDrafts.isEmpty || !roundDrafts.allSatisfy(WorkoutRoundLayout.canComplete)))
                    .accessibilityIdentifier("workout.group.logRound.\(section.id).\(round)")
                }
                .padding(.vertical, 8)
            }

            if let status = roundRestStatus(for: section) {
                WorkoutRoundRestCallout(status: status, restText: roundRestText(for: section), firstExerciseCode: section.exercises.first.map(displayExerciseLabel) ?? "1")
            }
            HStack {
                Label(groupSaveStatus.title.capitalized, systemImage: groupSaveStatus.systemImage)
                Spacer(minLength: 4)
                if !roundRestText(for: section).isEmpty {
                    Label(roundRestText(for: section), systemImage: "timer")
                }
            }
            .font(FWBFont.sized(11).weight(.medium))
            .foregroundStyle(Color.fwbMuted)
            }
        }
        .padding(10)
        .background(Color.fwbCard, in: RoundedRectangle(cornerRadius: 20))
        .overlay { RoundedRectangle(cornerRadius: 20).stroke(Color.fwbLine, lineWidth: 1) }
        .id("workout.group.\(section.id)")
        .accessibilityIdentifier("workout.group.\(section.id)")
        .onAppear {
            if groupIsComplete { collapsedCompletedGroups.insert(section.id) }
        }
        .onChange(of: groupIsComplete) { _, isComplete in
            withAnimation(.easeOut(duration: 0.18)) {
                if isComplete { collapsedCompletedGroups.insert(section.id) }
                else { collapsedCompletedGroups.remove(section.id) }
            }
        }
    }

    private func isGroupedSectionComplete(_ section: WorkoutSequenceSection, assignment: WorkoutGroupAssignment) -> Bool {
        if isCustomWorkout && !WorkoutSequencePlanner.customGroupIsComplete(
            assignment, exercises: exercises, assignments: groupAssignments
        ) { return false }
        return !section.exercises.isEmpty && section.exercises.allSatisfy { exercise in
            let sets = drafts.filter { matches($0, exercise) && !$0.isWarmUp }
            return !sets.isEmpty && sets.allSatisfy(\.isCompleted)
        }
    }

    private func supersetLetter(_ number: Int) -> String {
        var number = max(number, 1)
        var letter = ""
        while number > 0 {
            number -= 1
            letter = String(UnicodeScalar(65 + number % 26)!) + letter
            number /= 26
        }
        return letter
    }

    private func preferredSupersetPrefix(_ assignment: WorkoutGroupAssignment) -> String? {
        let identifier = assignment.id.uppercased()
        if identifier.hasPrefix("CUSTOM_SUPERSET_"),
           let number = Int(identifier.dropFirst("CUSTOM_SUPERSET_".count)), number > 0 {
            return supersetLetter(number)
        }
        guard !identifier.isEmpty,
              identifier.unicodeScalars.allSatisfy({ (65...90).contains($0.value) }) else { return nil }
        return identifier
    }

    private var supersetDisplayPrefixes: [String: String] {
        var candidates: [(id: String, preferred: String?)] = []
        if isCustomWorkout && customWorkoutFormat == .superset {
            for slot in WorkoutRoundLayout.groupSlots(sections: sequenceSections, format: .superset) {
                if let section = slot.section {
                    guard let assignment = section.assignment, assignment.kind == .superset else { continue }
                    candidates.append((assignment.id, preferredSupersetPrefix(assignment)))
                } else {
                    // Reserve empty slots too, so filling slot 4 continues to display D1.
                    candidates.append((slot.id, supersetLetter(slot.number)))
                }
            }
        } else {
            candidates = sequenceSections.compactMap { section in
                guard let assignment = section.assignment, assignment.kind == .superset else { return nil }
                return (assignment.id, preferredSupersetPrefix(assignment))
            }
        }

        let reserved = Set(candidates.compactMap(\.preferred))
        var used = Set<String>()
        var prefixes: [String: String] = [:]
        var nextNumber = 1
        for candidate in candidates {
            guard prefixes[candidate.id] == nil else { continue }
            let prefix: String
            if let preferred = candidate.preferred, !used.contains(preferred) {
                prefix = preferred
            } else {
                while reserved.contains(supersetLetter(nextNumber)) || used.contains(supersetLetter(nextNumber)) {
                    nextNumber += 1
                }
                prefix = supersetLetter(nextNumber)
                nextNumber += 1
            }
            prefixes[candidate.id] = prefix
            used.insert(prefix)
        }
        return prefixes
    }

    private func displayGroupLabel(_ assignment: WorkoutGroupAssignment) -> String {
        guard assignment.kind == .superset,
              let prefix = supersetDisplayPrefixes[assignment.id] else { return assignment.label }
        return "Superset \(prefix)"
    }

    private func displayExerciseLabel(_ exercise: Exercise) -> String {
        if isCustomWorkout {
            return WorkoutSequencePlanner.customExerciseLabels(
                exercises: exercises,
                assignments: groupAssignments,
                preferredPrefixes: supersetDisplayPrefixes
            )[exercise.id] ?? "A1"
        }
        guard let section = sequenceSections.first(where: { $0.exercises.contains(where: { $0.id == exercise.id }) }),
              let assignment = section.assignment, assignment.kind == .superset,
              let position = section.exercises.firstIndex(where: { $0.id == exercise.id }),
              let prefix = supersetDisplayPrefixes[assignment.id] else {
            return String(displayExerciseNumber(exercise))
        }
        return "\(prefix)\(position + 1)"
    }

    private func displayExerciseNumber(_ exercise: Exercise) -> Int {
        if isCustomWorkout, let assignment = groupAssignments[exercise.id],
           assignment.id.hasPrefix("CUSTOM_"),
           let number = Int(assignment.label.split(separator: " ").last ?? "") {
            let members = exercises.filter { groupAssignments[$0.id]?.id == assignment.id }
            let position = members.firstIndex(where: { $0.id == exercise.id }) ?? 0
            let count = assignment.kind == .superset ? 2 : 3
            return (number - 1) * count + position + 1
        }
        return (exercises.firstIndex(where: { $0.id == exercise.id }) ?? 0) + 1
    }

    private func groupedSetRow(_ draft: WorkoutSetDraft, exercise: Exercise, section: WorkoutSequenceSection) -> some View {
        return WorkoutSetLogRow(
            draft: Binding(
                get: { drafts.first(where: { $0.id == draft.id }) ?? draft },
                set: { updated in
                    guard let index = drafts.firstIndex(where: { $0.id == draft.id }) else { return }
                    copiedDraftIDs.remove(draft.id)
                    drafts[index] = updated
                }
            ),
            focusedField: $focusedField,
            entryStyle: entryStyle,
            preferredEffortScale: preferredEffortScale,
            recommendedRepsPlaceholder: WorkoutProgressionIntegration.recommendedRepsPlaceholder(
                for: exerciseWithGoalTargets(exercise),
                drafts: drafts,
                setNumber: draft.setNumber
            ),
            personalBestWeight: displayedPersonalRecord(for: exercise, setType: .working)?.weightUsed,
            previousResult: PreviousWorkoutResults.sets(for: exercise, before: dateString,
                in: entryHistory, gymName: coachAccountID == nil ? gymName : nil,
                exerciseIdentity: entryReferenceData.exerciseIdentity)[draft.setNumber],
            isPreviousHistoryLoading: false,
            canCopyPreviousSet: draft.setNumber > 1,
            wasCopied: copiedDraftIDs.contains(draft.id),
            groupCode: displayExerciseLabel(exercise),
            onCompletionChanged: { handleSetCompletion(for: exercise, draft: draft, isCompleted: $0) },
            onSetTypeChanged: { updateSetType($0, for: draft.id, in: exercise) },
            onSetLabelChanged: { updateSetLabel($0, for: draft.id, in: exercise) },
            onCopyPreviousSet: {
                if draft.containsEntry { pendingGroupedCopyID = draft.id }
                else { copyPreviousSet(draft.id, for: exercise) }
            },
            onDelete: { deleteSet(draft.id, from: exercise) }
        )
    }

    @ViewBuilder
    private var customBlankSlots: some View {
        if isCustomWorkout && customWorkoutFormat == .single {
            ForEach(exercises.count..<max(exercises.count, 6), id: \.self) { index in
                CustomBlankExerciseSlot(number: index + 1) {
                    pendingSlotAssignment = nil
                    exerciseEditorRequest = ExerciseEditorRequest(mode: .add(.currentGroup))
                }
            }
        }
    }

    private func blankCustomGroup(number: Int) -> some View {
        let kind: WorkoutGroupKind = customWorkoutFormat == .superset ? .superset : .circuit
        let count = kind == .superset ? 2 : 3
        let assignment = WorkoutGroupAssignment(id: "CUSTOM_\(kind.rawValue.uppercased())_\(number)", kind: kind, label: "\(kind.title) \(number)")
        let labels = (0..<count).map { position in
            kind == .superset
                ? "\(supersetDisplayPrefixes[assignment.id] ?? supersetLetter(number))\(position + 1)"
                : String((number - 1) * count + position + 1)
        }
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(displayGroupLabel(assignment)).font(FWBFont.sized(19).weight(.bold))
                Spacer()
                Text("0 / 0 complete").font(FWBFont.sized(11).weight(.semibold)).foregroundStyle(Color.fwbMuted)
            }
            ForEach(0..<count, id: \.self) { slot in
                CustomBlankExerciseSlot(number: (number - 1) * count + slot + 1, showsSetGrid: false, displayLabel: labels[slot]) {
                    pendingSlotAssignment = assignment
                    exerciseEditorRequest = ExerciseEditorRequest(mode: .add(.currentGroup))
                }
            }
            Text("3 rounds")
                .font(FWBFont.sized(12).weight(.semibold))
                .foregroundStyle(Color.fwbMuted)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
            ForEach(1...3, id: \.self) { round in
                VStack(alignment: .leading, spacing: 4) {
                    Text("Round \(round)").font(FWBFont.sized(12).weight(.semibold))
                    EmptyWorkoutSetGrid(labels: labels, firstTitle: "Exercise")
                }
            }
            Text("Choose exercise names above to enter your rounds.")
                .font(FWBFont.sized(11))
                .foregroundStyle(Color.fwbMuted)
        }
        .padding(12)
        .background(Color.fwbCard, in: RoundedRectangle(cornerRadius: 20))
        .overlay { RoundedRectangle(cornerRadius: 20).stroke(Color.fwbLine, lineWidth: 1) }
        .accessibilityIdentifier("customWorkout.blankGroup.\(number)")
    }

    private func roundCount(for section: WorkoutSequenceSection) -> Int {
        WorkoutRoundLayout.roundCount(exercises: section.exercises, drafts: drafts)
    }

    private func completedRounds(for section: WorkoutSequenceSection) -> [String: Int] {
        Dictionary(uniqueKeysWithValues: section.exercises.map { exercise in
            let completed = drafts.filter {
                matches($0, exercise) && !$0.isWarmUp && $0.isCompleted
            }.count
            return (exercise.id, completed)
        })
    }

    private func roundTargets(for section: WorkoutSequenceSection) -> [String: Int] {
        Dictionary(uniqueKeysWithValues: section.exercises.map { exercise in
            let target = drafts.filter {
                matches($0, exercise) && !$0.isWarmUp
            }.map(\.setNumber).max() ?? 0
            return (exercise.id, target)
        })
    }

    private var groupSaveStatus: WorkoutGroupSaveStatus {
        if isAutosaving || isSyncing { return .saving }
        if lastAutosavedPersistenceToken == draftPersistenceToken { return .saved }
        return .pending
    }

    private func roundRestStatus(for section: WorkoutSequenceSection) -> String? {
        guard restTimerStore.isVisible,
              restTimerStore.exerciseName == "\(section.label) · between rounds" else { return nil }
        if restTimerStore.phase == .complete { return "REST COMPLETE" }
        return "REST \(restTimerStore.timeLabel)"
    }

    private func canLogGuidedSet(in section: WorkoutSequenceSection) -> Bool {
        guard let step = guidedStep,
              step.sectionID == section.id,
              roundRestStatus(for: section) == nil,
              let exercise = section.exercises.first(where: { $0.id == step.exerciseID }),
              let draft = drafts.first(where: {
                  matches($0, exercise) && !$0.isWarmUp && $0.setNumber == step.round
              }) else { return false }
        return draft.containsEntry && draft.effortValidationMessage == nil
    }

    private func logGuidedSet(_ step: GuidedWorkoutStep) {
        guard let exercise = exercises.first(where: { $0.id == step.exerciseID }),
              let index = drafts.firstIndex(where: {
                  matches($0, exercise) && !$0.isWarmUp && $0.setNumber == step.round
              }),
              drafts[index].containsEntry,
              drafts[index].effortValidationMessage == nil else { return }

        focusedField = nil
        guard parityStart() else { return }
        drafts[index].isCompleted = true
        let completedDraft = drafts[index]
        handleSetCompletion(for: exercise, draft: completedDraft, isCompleted: true)
    }

    private func copySource(for exercise: Exercise) -> WorkoutExerciseCopySource? {
        WorkoutCopyHistory.previousExercise(
            for: exercise,
            workoutTitle: workoutLogTitle,
            before: dateString,
            sessions: entryHistory,
            gymName: selectedRecordGym,
            exerciseIdentity: entryReferenceData.exerciseIdentity
        )
    }

    private func copyLastWorkout(_ source: WorkoutExerciseCopySource, to exercise: Exercise) {
        guard WorkoutGym.matches(source.gymName, selectedGym: selectedRecordGym) else { return }
        focusedField = nil
        let result = WorkoutDraftCopy.lastWorkout(source, to: exercise, in: drafts)
        withAnimation(.easeOut(duration: 0.18)) {
            drafts = result.drafts
            copiedDraftIDs.formUnion(result.copiedDraftIDs)
        }
    }

    private func copyPreviousSet(_ draftID: UUID, for exercise: Exercise) {
        focusedField = nil
        let result = WorkoutDraftCopy.previousSet(draftID, for: exercise, in: drafts)
        withAnimation(.easeOut(duration: 0.18)) {
            drafts = result.drafts
            copiedDraftIDs.formUnion(result.copiedDraftIDs)
        }
    }

    private func roundRestText(for section: WorkoutSequenceSection) -> String {
        section.exercises.reversed().first {
            !$0.rest.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }?.rest ?? "60 sec"
    }

    @ViewBuilder
    private var statusMessage: some View {
        switch offlineSyncStore.state {
        case .restoring:
            LoggerStatusBanner(text: "Checking for a recovered workout…", icon: "arrow.clockwise", color: .fwbMuted)
        case .restored:
            LoggerStatusBanner(text: "Recovered your unsaved workout from this iPhone.", icon: "clock.arrow.circlepath", color: .fwbLime)
        case .restoredFromWeb:
            LoggerStatusBanner(text: "Workout draft restored.", icon: "laptopcomputer.and.iphone", color: .fwbLime)
        case .draftSaved:
            LoggerStatusBanner(text: "Draft saved on this iPhone.", icon: "iphone.and.arrow.forward", color: .fwbMuted)
        case .syncing:
            LoggerStatusBanner(text: "Syncing workout with the web app…", icon: "arrow.triangle.2.circlepath", color: .fwbLime)
        case .synced:
            LoggerStatusBanner(
                text: lastSuccessfulSave == .progress
                    ? "Progress saved. Keep training when you’re ready."
                    : "Workout saved and synced with the web app.",
                icon: "checkmark.circle.fill",
                color: .fwbLime
            )
        case .conflictResolved(let count):
            LoggerStatusBanner(
                text: count == 1
                    ? "A newer web change was kept while your other workout updates synced."
                    : "\(count) newer web changes were kept while your other workout updates synced.",
                icon: "arrow.triangle.branch",
                color: .fwbLime
            )
        case .queued(let count):
            LoggerStatusBanner(
                text: count == 1
                    ? "Saved on this iPhone. It will sync automatically when you’re back online."
                    : "Saved on this iPhone. \(count) workouts will sync automatically when you’re back online.",
                icon: "icloud.slash",
                color: .fwbLime
            )
        case .failed(let message):
            LoggerStatusBanner(text: message, icon: "exclamationmark.triangle.fill", color: .fwbRed)
        case .idle:
            switch logStore.state {
            case .loading where coachAccountID != nil:
                LoggerStatusBanner(text: "Loading saved sets…", icon: "arrow.clockwise", color: .fwbMuted)
            case .failed(let message):
                LoggerStatusBanner(text: message, icon: "exclamationmark.triangle.fill", color: .fwbRed)
            case .idle, .loading, .ready, .saving, .saved:
                EmptyView()
            }
        }
    }

    private var isWorkoutSaveInProgress: Bool {
        paritySavingGroup != nil || activeSaveIntent != nil || activeExerciseSaveID != nil || isStartingOver
    }

    /// Initial restoration and explicit saves lock edits. Background autosave owns an immutable
    /// snapshot and must not interrupt typing while it waits for the network.
    private var isWorkoutEntryLocked: Bool { !didLoadSession || isWorkoutSaveInProgress }

    private var isWorkoutSetEntryLocked: Bool {
        !didLoadSession || activeSaveIntent != nil || activeExerciseSaveID != nil || isStartingOver
    }

    private var isSyncing: Bool {
#if DEBUG
        // Exercise the production input-lock policy without any backend writes.
        if previewMode && ProcessInfo.processInfo.arguments.contains("--parity-background-sync") { return true }
#endif
        return offlineSyncStore.state == .syncing
    }

    private var dateString: String { WorkoutEntryDateFormatter.day.string(from: entryDate) }

    private var commentContext: WorkoutCommentContext {
        WorkoutCommentContext(
            clientEmail: clientEmail,
            entryDate: dateString,
            workoutTitle: workout.title
        )
    }

    private var draftPersistenceTaskID: String {
        "\(didLoadSession)|\(dateString)|\(draftRecoveryToken)"
    }

    private var autosaveTaskID: String {
        "autosave|\(didLoadSession)|\(seededCopyWasEdited)|\(dateString)|\(draftPersistenceToken)"
    }

    private var isAutosaving: Bool {
        activeAutosaveToken != nil
    }

    private var draftPersistenceToken: String {
        let exercisePart = exercises.map {
            [
                $0.code,
                $0.name,
                $0.prescription,
                $0.rest,
                $0.instructions.joined(separator: "\u{1C}"),
                $0.video,
                WorkoutProgressionIntegration.token($0.progression)
            ].joined(separator: "\u{1F}")
        }.joined(separator: "\u{1E}")
        let setPart = drafts.map {
            [
                $0.exerciseCode,
                $0.exerciseName,
                String($0.setNumber),
                $0.weight,
                $0.reps,
                $0.duration,
                $0.notes,
                $0.effortScale?.rawValue ?? "",
                $0.effort,
                String($0.isCompleted),
                $0.setType.rawValue,
                WorkoutProgressionIntegration.token($0.progressionTarget)
            ].joined(separator: "\u{1F}")
        }.joined(separator: "\u{1E}")
        let groupPart = groupAssignments
            .sorted { $0.key < $1.key }
            .map { key, assignment in
                [key, assignment.id, assignment.kind.rawValue, assignment.label]
                    .joined(separator: "\u{1F}")
            }
            .joined(separator: "\u{1E}")
        return (WorkoutGym.cleaned(gymName) ?? "") + "\u{1D}" + workoutLogTitle + "\u{1D}" + exercisePart + "\u{1D}" + setPart + "\u{1D}" + groupPart
    }

    private var draftRecoveryToken: String {
        let timerPart = restSecondsOverridesByExerciseCode
            .sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value)" }
            .joined(separator: "\u{1E}")
        let warmUpPart = sessionWarmUpExercises.map {
            [$0.id.uuidString, $0.name, $0.summary].joined(separator: "\u{1F}")
        }.joined(separator: "\u{1E}")
        return draftPersistenceToken + "\u{1D}" + timerPart + "\u{1D}" + warmUpPart + "\u{1D}" + String(didChooseWorkoutGym)
    }

    private var shouldPersistDraft: Bool {
        let defaultDrafts = initialDrafts(for: exercises)
        return !sessionWarmUpExercises.isEmpty || !restSecondsOverridesByExerciseCode.isEmpty ||
            didChooseWorkoutGym || WorkoutGym.cleaned(gymName) != nil ||
            drafts.contains { $0.containsEntry || $0.isCompleted } ||
            exercises != workout.exercises ||
            groupAssignments != WorkoutSequencePlanner.inferredAssignments(for: workout) ||
            !WorkoutParityModel.matchesSetLayout(drafts, baseline: defaultDrafts)
    }

    private var shouldAutosaveProgress: Bool {
        guard !previewMode, paritySavingGroup == nil, (seedSession == nil || seededCopyWasEdited),
              activeSaveIntent == nil,
              activeExerciseSaveID == nil,
              drafts.contains(where: { $0.isCompleted && $0.containsEntry }),
              !drafts.contains(where: { $0.effortValidationMessage != nil }) else { return false }

        return !drafts.contains {
            $0.setType == .timed &&
                $0.containsEntry &&
                (Double($0.duration) ?? 0) <= 0
        }
    }

    private func autosaveProgress(expectedToken: String) async {
        guard expectedToken == draftPersistenceToken,
              shouldAutosaveProgress else { return }

        activeAutosaveToken = expectedToken
        defer {
            if activeAutosaveToken == expectedToken {
                activeAutosaveToken = nil
            }
        }

        let result = await offlineSyncStore.save(
            email: clientEmail,
            sessionID: sessionID,
            workoutTemplateID: workout.id,
            workoutTitle: workoutLogTitle,
            gymName: gymName,
            gymWasChosen: didChooseWorkoutGym,
            entryDate: dateString,
            exercises: exercises,
            drafts: drafts,
            groupAssignments: groupAssignments,
            warmUpExercises: sessionWarmUpExercises,
            baseRemoteUpdatedAt: baseRemoteUpdatedAt,
            isFinished: false,
            loggedSetsOnly: true
        )

        guard !Task.isCancelled else { return }
        if result == .synced || result == .queued {
            lastAutosavedPersistenceToken = expectedToken
            lastSuccessfulSave = .progress
        }
    }

    private func saveWorkout(
        intent: WorkoutSaveIntent,
        exerciseID: String? = nil,
        difficultyRating: Int? = nil,
        keepPrivate: Bool = false,
        onSaveResult: ((OfflineWorkoutSaveResult) -> Void)? = nil
    ) {
        focusedField = nil
        normalizeOptionalGymName()
        if previewMode {
            if intent == .finish { parityFinishPreview() }
            onSaveResult?(.invalid("Preview workouts aren’t saved."))
            return
        }
        let persistenceTokenAtSave = draftPersistenceToken
        let sharing = intent == .finish && canOfferAutoShare ? autoShareFinishDecision : nil
        let finishingSessionID = sessionID
        let savedTitle = workoutLogTitle
        let savedDate = dateString
        let savedEntryDate = entryDate
        let savedDrafts = drafts
        let savedWarmUpExercises = sessionWarmUpExercises
        let completedDrafts = intent == .finish
            ? savedDrafts + WorkoutWarmUpExercise.loggedDrafts(savedWarmUpExercises) : savedDrafts
        let savedGym = gymName
        let savedShareFormat = workoutShareFormat
        let savedGymWasChosen = didChooseWorkoutGym
        let savedStartedAt = startedAt
        let finishingAt = Date()
        let savedDuration = intent == .finish ? max(1, Int(finishingAt.timeIntervalSince(savedStartedAt))) : nil
        let finishHistory = intent == .finish ? achievementHistoryStore.sessions : []
        let finishHistoryComplete = achievementHistoryStore.hasCompleteHistory
        let analysisIdentity = entryReferenceData.exerciseIdentity
        let finishesInBackground = intent == .finish && coachAccountID == nil
        let finishOwner = finishesInBackground ? AppConfiguration.supabase.auth.currentSession?.user.id : nil
        var uploadedFinish = false
        var analysis: WorkoutAnalysis?
        activeSaveIntent = exerciseID == nil ? intent : nil
        activeExerciseSaveID = exerciseID
        Task {
            @MainActor func makeCelebration(syncPending: Bool) -> WorkoutCelebration {
                WorkoutPraiseEvaluator.strength(
                    clientEmail: clientEmail, workoutTitle: savedTitle, entryDate: savedDate,
                    startedAt: savedStartedAt, drafts: completedDrafts, history: finishHistory,
                    weeklyGoal: weeklyWorkoutGoal, sessionID: finishingSessionID,
                    historyIsComplete: finishHistoryComplete
                        && (uploadedFinish || offlineSyncStore.state == .synced),
                    syncPending: syncPending, analysis: analysis, gymName: savedGym, shareFormat: savedShareFormat
                )
            }

            let onBackgroundSync: (@MainActor () -> Void)?
            if finishesInBackground {
                onBackgroundSync = {
                    guard let finishOwner, AppConfiguration.supabase.auth.currentSession?.user.id == finishOwner else { return }
                    uploadedFinish = true
                    if sessionID == finishingSessionID, completionCelebration != nil {
                        completionCelebration = makeCelebration(syncPending: false)
                    }
                    if let sharing {
                        Task {
                            try? await SupabaseAutoWorkoutSharing().recordCompletion(
                                sessionID: finishingSessionID, keepPrivate: keepPrivate,
                                owner: sharing.owner, expectedDecisionAt: sharing.timestamp
                            )
                        }
                    }
                }
            } else {
                onBackgroundSync = nil
            }

            let result = await offlineSyncStore.save(
                email: clientEmail,
                sessionID: finishingSessionID,
                workoutTemplateID: workout.id,
                workoutTitle: savedTitle,
                gymName: savedGym,
                gymWasChosen: savedGymWasChosen,
                entryDate: savedDate,
                exercises: exercises,
                drafts: savedDrafts,
                groupAssignments: groupAssignments,
                warmUpExercises: savedWarmUpExercises,
                baseRemoteUpdatedAt: baseRemoteUpdatedAt,
                isFinished: intent == .finish,
                workoutDurationSeconds: savedDuration,
                difficultyRating: difficultyRating,
                energyBefore: parityEnergyBefore,
                energyAfter: parityEnergyAfter,
                loggedSetsOnly: true,
                deferNetworkSync: finishesInBackground,
                onBackgroundSync: onBackgroundSync
            )
            activeSaveIntent = nil
            activeExerciseSaveID = nil

            guard result == .synced || result == .queued else {
                onSaveResult?(result)
                return
            }
            lastSuccessfulSave = intent
            lastSavedExerciseID = exerciseID
            lastAutosavedPersistenceToken = persistenceTokenAtSave

            if intent == .finish {
                if !hasStartedOver, let scheduledWorkoutID {
                    try? CalendarWorkoutStorage.markCompleted(id: scheduledWorkoutID, clientEmail: clientEmail)
                } else {
                    try? CalendarWorkoutStorage.markMatchingCompleted(
                        workoutID: workout.id, date: dateString, clientEmail: clientEmail
                    )
                }
                if coachAccountID == nil {
                    Task { try? await WorkoutCloudSync.shared.syncSchedule(email: clientEmail) }
                }
                restTimerStore.dismiss()
                parityFinishedAt = Date()
                WorkoutSystemFeatures.shared.endWorkoutActivity(sessionID: finishingSessionID)
                activeWorkoutStore?.clear(sessionID: finishingSessionID, finished: true)
                NotificationCenter.default.post(name: .fwbWorkoutHistoryDidChange, object: nil)
                WatchCompanionBridge.shared.publish(workout: nil)
                analysis = coachAccountID == nil ? WorkoutAnalysis.fromSavedDrafts(
                    workoutTitle: savedTitle, entryDate: savedDate, sessionID: finishingSessionID, drafts: completedDrafts,
                    durationSeconds: savedDuration, gymName: savedGym, completedAt: finishingAt,
                    history: finishHistory, historyComplete: finishHistoryComplete, exerciseIdentity: analysisIdentity
                ) : nil
                completionCelebration = makeCelebration(syncPending: result == .queued && !uploadedFinish)
                WorkoutPraiseHaptics.workoutComplete(isEnabled: workoutPraiseHapticsEnabled)
            }
            onSaveResult?(result)
            if intent == .finish, coachAccountID == nil {
                await saveCompletedWorkoutToHealthKit(
                    drafts: savedDrafts, title: savedTitle, day: savedEntryDate,
                    startedAt: savedStartedAt, finishedAt: finishingAt
                )
            }

            if let exerciseID {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                if lastSavedExerciseID == exerciseID {
                    lastSavedExerciseID = nil
                }
            }

        }
    }

    private func saveCompletedWorkoutToHealthKit(
        drafts: [WorkoutSetDraft], title: String, day: Date, startedAt: Date, finishedAt: Date
    ) async {
        let working = drafts.filter { $0.isCompleted && $0.containsEntry && !$0.isWarmUp }
        if working.contains(where: { $0.exerciseCode.caseInsensitiveCompare("CARDIO") != .orderedSame }) {
            await HealthKitWorkoutSyncStore.shared.saveStrengthWorkoutIfAuthorized(
                title: title, entryDate: day, startedAt: startedAt, endedAt: finishedAt
            )
            return
        }

        for (activity, sets) in Dictionary(grouping: working, by: \.exerciseName) {
            let minutes = sets.reduce(0) { $0 + $1.durationValue } / 60
            let miles = sets.reduce(0) { $0 + $1.repsValue }
            let calories = sets.compactMap { Double(CardioLogCodec.parseNotes($0.notes).calories) }.reduce(0, +)
            await HealthKitWorkoutSyncStore.shared.saveCardioWorkoutIfAuthorized(
                type: activity, entryDate: day, durationMinutes: minutes, distanceMiles: miles, calories: calories
            )
        }
    }

    private func addSet(to exercise: Exercise) {
        let draft = appendSet(to: exercise)
        focusedField = draft.setType == .timed ? .duration(draft.id) : .weight(draft.id)
    }

    private func appendSet(to exercise: Exercise, after loggedSet: WorkoutSetDraft? = nil) -> WorkoutSetDraft {
        let workingSets = drafts.filter { matches($0, exercise) && !$0.isWarmUp }
        let nextSet = workingSets
            .map(\.setNumber)
            .max()
            .map { $0 + 1 } ?? 1
        let setType: WorkoutSetType = if loggedSet != nil {
            .working
        } else if exercise.code == "CARDIO" {
            .timed
        } else if isGeneratedWorkout {
            workingSets.last?.setType
                ?? GeneratedWorkoutLoggerPreparation.initialSetType(for: exercise)
        } else {
            .working
        }
        let draft = WorkoutSetDraft(
            exercise: exercise, setNumber: nextSet, weight: loggedSet?.weight ?? "", setType: setType
        )
        withAnimation(.easeOut(duration: 0.18)) {
            drafts.append(draft)
        }
        return draft
    }

    private func saveExerciseProgress(for exercise: Exercise) {
        guard parityStart() else { return }
        for index in drafts.indices where matches(drafts[index], exercise) && drafts[index].containsEntry {
            drafts[index].isCompleted = true
        }
        saveWorkout(intent: .progress, exerciseID: exercise.id)
    }

    private func handleSetCompletion(
        for exercise: Exercise,
        draft: WorkoutSetDraft,
        isCompleted: Bool
    ) {
        guard let draftIndex = drafts.firstIndex(where: { $0.id == draft.id }),
              !isCompleted || WorkoutRoundLayout.canComplete(drafts[draftIndex]) else { return }
        if isCompleted && !parityStart() { return }
        drafts[draftIndex].isCompleted = isCompleted
        guard isCompleted else { return }
        let exerciseDrafts = drafts.filter { matches($0, exercise) && !$0.isWarmUp }
        let exerciseIsComplete = !exerciseDrafts.isEmpty && exerciseDrafts.allSatisfy(\.isCompleted)

        if !draft.isWarmUp, let assignment = groupAssignments[exercise.id] {
            if isCustomWorkout && !WorkoutSequencePlanner.customGroupIsComplete(
                assignment, exercises: exercises, assignments: groupAssignments
            ) {
                restTimerStore.dismiss()
                return
            }
            if let section = sequenceSections.first(where: { $0.assignment?.id == assignment.id }),
               section.isGroup {
                handleGroupedSetCompletion(
                    exercise: exercise,
                    setNumber: draft.setNumber,
                    section: section,
                    exerciseIsComplete: exerciseIsComplete
                )
                return
            }
        }

        showPraise(
            WorkoutPraiseBannerItem(
                title: draft.isWarmUp ? "WARM-UP LOGGED." : exerciseIsComplete ? "EXERCISE COMPLETE." : "STRONG SET.",
                detail: draft.isWarmUp
                    ? "Keep building toward your working weight."
                    : exerciseIsComplete ? "\(exercise.name) is done. Keep building." : "Set logged. Stay with it.",
                icon: draft.isWarmUp ? "flame.fill" : exerciseIsComplete ? "checkmark.seal.fill" : "checkmark"
            )
        )
        if !draft.isWarmUp && exerciseIsComplete && !restTimerHapticsEnabled {
            WorkoutPraiseHaptics.exerciseComplete(isEnabled: workoutPraiseHapticsEnabled)
        }

        let seconds = RestDurationParser.seconds(from: exercise.rest)
        restTimerStore.start(
            seconds: seconds,
            exerciseName: exercise.name.isEmpty ? "Exercise" : exercise.name,
            hapticsEnabled: restTimerHapticsEnabled
        )
    }

    private func handleGroupedSetCompletion(
        exercise: Exercise,
        setNumber: Int,
        section: WorkoutSequenceSection,
        exerciseIsComplete: Bool
    ) {
        let pendingInRound = section.exercises.first { member in
            drafts.contains {
                matches($0, member) && $0.setNumber == setNumber && !$0.isCompleted
            }
        }
        let hasLaterRound = section.exercises.contains { member in
            drafts.contains { matches($0, member) && $0.setNumber > setNumber && !$0.isCompleted }
        }

        if let pendingInRound {
            restTimerStore.dismiss()
            showPraise(
                WorkoutPraiseBannerItem(
                    title: "NEXT: \(pendingInRound.name.uppercased())",
                    detail: "Stay in \(section.label). No rest between exercises.",
                    icon: "arrow.right"
                )
            )
        } else if hasLaterRound {
            let restText = roundRestText(for: section)
            showPraise(
                WorkoutPraiseBannerItem(
                    title: "ROUND \(setNumber) COMPLETE.",
                    detail: "Rest now, then begin the next round.",
                    icon: "timer"
                )
            )
            restTimerStore.start(
                seconds: RestDurationParser.seconds(from: restText),
                exerciseName: "\(section.label) · between rounds",
                hapticsEnabled: restTimerHapticsEnabled
            )
        } else {
            restTimerStore.dismiss()
            showPraise(
                WorkoutPraiseBannerItem(
                    title: "\(section.label.uppercased()) COMPLETE.",
                    detail: "All rounds are logged. Keep building.",
                    icon: "checkmark.seal.fill"
                )
            )
        }

        if exerciseIsComplete && !restTimerHapticsEnabled {
            WorkoutPraiseHaptics.exerciseComplete(isEnabled: workoutPraiseHapticsEnabled)
        }
    }

    private func showPraise(_ item: WorkoutPraiseBannerItem) {
        withAnimation {
            praiseBanner = item
        }
        Task {
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            guard !Task.isCancelled, praiseBanner?.id == item.id else { return }
            withAnimation {
                praiseBanner = nil
            }
        }
    }

    private func deleteSet(_ id: UUID, from exercise: Exercise) {
        focusedField = nil
        withAnimation(.easeOut(duration: 0.18)) {
            drafts.removeAll { $0.id == id }
            copiedDraftIDs.remove(id)
            renumberSets(for: exercise)
        }
    }

    private func insertWarmUps(_ plans: [WarmUpSetPlan], for exercise: Exercise) {
        focusedField = nil
        withAnimation(.easeOut(duration: 0.18)) {
            drafts.removeAll { matches($0, exercise) && $0.isWarmUp }
            drafts.append(contentsOf: plans.enumerated().map { index, plan in
                WorkoutSetDraft(
                    exercise: exercise,
                    setNumber: WorkoutSetNumber.warmUp(index + 1),
                    weight: Self.numberString(plan.weight),
                    reps: String(plan.reps),
                    setType: .warmUp
                )
            })
        }
    }

    private func updateSetType(_ setType: WorkoutSetType, for draftID: UUID, in exercise: Exercise) {
        focusedField = nil
        parityFocusedField = nil
        withAnimation(.easeOut(duration: 0.18)) {
            guard let index = drafts.firstIndex(where: { $0.id == draftID }),
                  drafts[index].setType != setType else { return }
            if setType == .warmUp,
               let group = parityGroups.first(where: { $0.exercises.contains(where: { $0.id == exercise.id }) }),
               let converted = WorkoutParityModel.convertingRoundToWarmUp(containing: draftID, in: group, drafts: drafts) {
                drafts = converted
                parityValidation[group.id] = nil
                parityValidationDraftIDs[group.id] = nil
                return
            }
            drafts[index].setType = setType
            if setType == .warmUp {
                drafts[index].effortScale = nil
                drafts[index].effort = ""
            }
            renumberSets(for: exercise)
        }
    }

    private func updateSetLabel(_ label: String, for draftID: UUID, in exercise: Exercise) {
        focusedField = nil
        let normalized = label
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()

        withAnimation(.easeOut(duration: 0.18)) {
            guard let index = drafts.firstIndex(where: { $0.id == draftID }) else { return }

            if normalized.hasPrefix("W") {
                let requestedOrdinal = Int(normalized.dropFirst())
                let usedOrdinals = Set(
                    drafts
                        .filter { matches($0, exercise) && $0.id != draftID && $0.isWarmUp }
                        .compactMap(\.warmUpOrdinal)
                )
                let ordinal = requestedOrdinal.flatMap { usedOrdinals.contains($0) ? nil : max($0, 1) }
                    ?? (1...12).first(where: { !usedOrdinals.contains($0) })
                    ?? 1
                drafts[index].setType = .warmUp
                drafts[index].setNumber = WorkoutSetNumber.warmUp(ordinal)
                drafts[index].effortScale = nil
                drafts[index].effort = ""
                return
            }

            guard let requestedNumber = Int(normalized), requestedNumber > 0 else { return }
            let usedNumbers = Set(
                drafts
                    .filter { matches($0, exercise) && $0.id != draftID && !$0.isWarmUp }
                    .map(\.setNumber)
            )
            let number = usedNumbers.contains(requestedNumber)
                ? (1...99).first(where: { !usedNumbers.contains($0) }) ?? requestedNumber
                : min(requestedNumber, 99)
            drafts[index].setType = .working
            drafts[index].setNumber = number
        }
    }

    private func deleteExercise(_ exercise: Exercise) {
        focusedField = nil
        if usesWorkoutRestDefault {
            restSecondsOverridesByExerciseCode.removeValue(forKey: exercise.code)
            if clientRestExerciseCode == exercise.code {
                restTimerStore.dismiss()
                clientRestExerciseCode = nil
            }
        }
        withAnimation(.easeOut(duration: 0.18)) {
            exercises.removeAll { $0.id == exercise.id }
            copiedDraftIDs.subtract(drafts.filter { matches($0, exercise) }.map(\.id))
            drafts.removeAll { matches($0, exercise) }
            groupAssignments.removeValue(forKey: exercise.id)
            if !isCustomWorkout || customWorkoutFormat == .single {
                groupAssignments = WorkoutSequencePlanner.normalizedAssignments(
                    exercises: exercises,
                    assignments: groupAssignments
                )
            }
            substitutionOriginals.removeValue(forKey: exercise.code)
        }
    }

    private func pickerMinimumCount(for request: ExerciseEditorRequest) -> Int {
        guard isCustomWorkout, case .add = request.mode else { return 1 }
        let target = customWorkoutFormat == .superset ? 2 : customWorkoutFormat == .circuit ? 3 : 1
        guard let pendingSlotAssignment else { return target }
        let filled = exercises.filter {
            groupAssignments[$0.id]?.id == pendingSlotAssignment.id && !$0.name.isEmpty
        }.count
        if pendingSlotAssignment.kind == .circuit && filled >= target { return 1 }
        return filled >= target ? target : max(1, target - filled)
    }

    private func applyExerciseEdits(_ request: ExerciseEditorRequest, exerciseNames: [String]) {
        guard !exerciseNames.isEmpty else { return }
        let hadNoNamedExercises = exercises.allSatisfy {
            $0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        switch request.mode {
        case .add(let placement):
            let requestedAssignment = pendingSlotAssignment
            let requestedFill = pickerMinimumCount(for: request)
            let requestedFilledCount = exercises.filter {
                groupAssignments[$0.id]?.id == requestedAssignment?.id && !$0.name.isEmpty
            }.count
            for (index, exerciseName) in exerciseNames.enumerated() {
                let activeAssignment: WorkoutGroupAssignment? = {
                    guard let requestedAssignment else { return nil }
                    return requestedAssignment.kind == .circuit
                        || (requestedFilledCount < 2 && index < requestedFill)
                        ? requestedAssignment : nil
                }()
                let blank = exercises.first { candidate in
                    candidate.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        && (activeAssignment == nil || groupAssignments[candidate.id]?.id == activeAssignment?.id)
                }
                let exercise: Exercise
                if let blank {
                    renameExercise(code: blank.code, to: exerciseName.fwbTitleCased)
                    exercise = exercises.first { $0.code == blank.code } ?? blank
                } else {
                    exercise = insertCustomExercise(
                        code: nextAddedExerciseCode(), name: exerciseName,
                        placement: index == 0 ? placement : .currentGroup,
                        preferredAssignment: activeAssignment
                    )
                }
                if index == 0 { offerHistoryCopy(for: exercise) }
            }
            pendingSlotAssignment = nil
        case .substitute(let exercise):
            if applyAssistanceTransition(from: exercise, to: exerciseNames[0]) { return }
            substituteExercise(exercise, with: exerciseNames[0])
            if let replacement = exercises.first(where: { $0.code == exercise.code }) {
                offerHistoryCopy(for: replacement)
            }
        case .chooseName(let exercise, _):
            if applyAssistanceTransition(from: exercise, to: exerciseNames[0]) { return }
            renameExercise(code: exercise.code, to: exerciseNames[0].fwbTitleCased)
            if let renamed = exercises.first(where: { $0.code == exercise.code }) {
                offerHistoryCopy(for: renamed)
            }
        }
        if isCustomWorkout && hadNoNamedExercises && exercises.contains(where: {
            !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }) {
            _ = parityStart()
        }
        if !previewMode {
            Task {
                do {
                    try await AppConfiguration.supabase
                        .rpc("notify_coach_custom_exercises", params: ["p_names": exerciseNames])
                        .execute()
                } catch {
                    // Exercise selection remains available if notification delivery fails.
                }
            }
        }
    }

    private func nextAddedExerciseCode() -> String {
        let currentNumbers = exercises.compactMap { exercise -> Int? in
            let uppercasedCode = exercise.code.uppercased()
            guard uppercasedCode.hasPrefix("ADD") || uppercasedCode.hasPrefix("CW") else { return nil }
            return Int(uppercasedCode.filter(\.isNumber))
        }
        return String(format: "ADD%02d", (currentNumbers.max() ?? 0) + 1)
    }

    private func insertCustomExercise(
        code: String,
        name: String,
        placement: CustomExercisePlacement,
        preferredAssignment: WorkoutGroupAssignment? = nil
    ) -> Exercise {
        let approvedExercise = approvedExercise(matching: name)
        let canonicalName = ExerciseNameIdentity.catalogCanonicalName(forKey: ExerciseNameIdentity.key(for: name))
        let candidateName = canonicalName ?? approvedExercise?.name ?? name
        let requestedKind = WorkoutAssistance.kind(name)
        let resolvedName = (WorkoutAssistance.kind(candidateName) == requestedKind ? candidateName : name).fwbTitleCased
        let template = suggestedExercises.first {
            $0.name.caseInsensitiveCompare(resolvedName) == .orderedSame
                || $0.name.caseInsensitiveCompare(name) == .orderedSame
        } ?? libraryTemplate(from: approvedExercise).flatMap {
            WorkoutAssistance.kind($0.name) == requestedKind ? $0 : nil
        } ?? ExerciseLibrary.exercise(named: resolvedName)
        let prescriptionTemplate = isQuickWorkout ? nil : template
        let exercise = Exercise(
            code: code,
            name: resolvedName,
            prescription: prescriptionTemplate?.prescription ?? (isQuickWorkout ? "" : "Custom sets"),
            rest: template?.rest ?? "",
            instructions: template?.instructions ?? [],
            video: template?.video ?? "",
            progression: prescriptionTemplate?.progression,
            hasInvalidProgression: prescriptionTemplate?.hasInvalidProgression ?? false
        )
        exercises.append(exercise)
        appendDefaultSets(for: exercise)

        guard isCustomWorkout else { return exercise }
        switch customWorkoutFormat {
        case .single:
            groupAssignments.removeValue(forKey: exercise.id)
        case .superset:
            let existing = exercises.dropLast().compactMap { groupAssignments[$0.id] }.filter { $0.kind == .superset }
            if let preferredAssignment {
                groupAssignments[exercise.id] = preferredAssignment
            } else if let openGroup = existing.last(where: { assignment in
                exercises.dropLast().filter { groupAssignments[$0.id]?.id == assignment.id }.count < 2
            }) {
                groupAssignments[exercise.id] = openGroup
            } else {
                let nextNumber = (existing.compactMap { Int($0.label.split(separator: " ").last ?? "") }.max() ?? 0) + 1
                groupAssignments[exercise.id] = WorkoutGroupAssignment(id: "CUSTOM_SUPERSET_\(nextNumber)", kind: .superset, label: "Superset \(nextNumber)")
            }
        case .circuit:
            let assignment: WorkoutGroupAssignment
            if let preferredAssignment {
                assignment = preferredAssignment
            } else if placement == .newCircuit {
                assignment = WorkoutSequencePlanner.nextCustomCircuitAssignment(
                    assignments: groupAssignments
                )
            } else if let lastExercise = exercises.dropLast().last,
                      let currentAssignment = groupAssignments[lastExercise.id],
                      currentAssignment.kind == .circuit {
                assignment = currentAssignment
            } else {
                assignment = WorkoutSequencePlanner.nextCustomCircuitAssignment(
                    assignments: groupAssignments
                )
                if let lastExercise = exercises.dropLast().last {
                    groupAssignments[lastExercise.id] = assignment
                }
            }
            groupAssignments[exercise.id] = assignment
        }
        if let assignment = groupAssignments[exercise.id] {
            let groupSize = WorkoutSequencePlanner.requiredCustomGroupSize(for: customWorkoutFormat)
            let currentSize = exercises.filter { groupAssignments[$0.id] == assignment }.count
            if currentSize < groupSize {
                for _ in currentSize..<groupSize {
                    let blank = Exercise(
                        code: nextAddedExerciseCode(), name: "",
                        prescription: usesSingleSetCustomDefaults ? "1 set" : "3 sets"
                    )
                    exercises.append(blank)
                    groupAssignments[blank.id] = assignment
                    appendDefaultSets(for: blank)
                }
            }
        }
        return exercise
    }

    private func appendDefaultSets(for exercise: Exercise) {
        let count = usesSingleSetCustomDefaults ? 1 : 3
        drafts.append(contentsOf: (1...count).map { WorkoutSetDraft(exercise: exercise, setNumber: $0) })
        if addsAutomaticWarmUp {
            drafts.append(WorkoutSetDraft(exercise: exercise, setNumber: WorkoutSetNumber.warmUp(1), setType: .warmUp))
        }
    }

    private func offerHistoryCopy(for exercise: Exercise) {
        pendingHistoryCopyExerciseID = exercise.id
        switch achievementHistoryStore.state {
        case .idle, .loading:
            break
        case .loaded, .failed:
            scheduleHistoryCopyPrompt(for: exercise)
        }
    }

    private func scheduleHistoryCopyPrompt(for exercise: Exercise) {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled,
                  pendingHistoryCopyExerciseID == exercise.id,
                  let currentExercise = exercises.first(where: { $0.id == exercise.id }) else { return }
            presentHistoryCopyPrompt(for: currentExercise)
        }
    }

    private func presentHistoryCopyPrompt(for exercise: Exercise) {
        pendingHistoryCopyExerciseID = nil
        let currentGym = selectedRecordGym
        let sources = WorkoutCopyHistory.recentExercises(
            for: exercise,
            before: dateString,
            sessions: entryHistory,
            currentGym: currentGym,
            exerciseIdentity: entryReferenceData.exerciseIdentity
        )
        guard !sources.isEmpty else { return }
        historyCopyPrompt = WorkoutHistoryCopyPromptRequest(
            exercise: exercise,
            sources: sources,
            currentGym: currentGym
        )
    }

    private func updateCustomWorkoutFormat(_ format: CustomWorkoutFormat) {
        guard isCustomWorkout else { return }
        guard format != customWorkoutFormat else { return }
        let transition = WorkoutSequencePlanner.transition(to: format, exercises: exercises, drafts: drafts)
        exercises = transition.exercises
        drafts = transition.drafts
        pendingSlotAssignment = nil
        customWorkoutFormat = format
        if !previewMode { Self.saveCustomWorkoutFormat(format, for: clientEmail) }
        withAnimation(.easeInOut(duration: 0.22)) {
            groupAssignments = transition.assignments
        }
        prepareParitySession()
    }

    private static func savedCustomWorkoutFormat(for clientEmail: String) -> CustomWorkoutFormat {
        let rawValue = UserDefaults.standard.string(
            forKey: customWorkoutFormatPreferenceKey(for: clientEmail)
        )
        return CustomWorkoutFormat(rawValue: rawValue ?? "") ?? .single
    }

    private static func saveCustomWorkoutFormat(
        _ format: CustomWorkoutFormat,
        for clientEmail: String
    ) {
        UserDefaults.standard.set(
            format.rawValue,
            forKey: customWorkoutFormatPreferenceKey(for: clientEmail)
        )
    }

    private static func customWorkoutFormatPreferenceKey(for clientEmail: String) -> String {
        let normalizedEmail = clientEmail
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        return "fwb.customWorkout.format.\(normalizedEmail)"
    }

    /// Loads have opposite meanings in assisted versus regular exercises. A swap
    /// must never move entered or completed sets from one mode to the other.
    @discardableResult
    private func applyAssistanceTransition(from source: Exercise, to rawName: String) -> Bool {
        let requested = rawName.trimmingCharacters(in: .whitespacesAndNewlines).fwbTitleCased
        guard !source.name.isEmpty, !requested.isEmpty,
              let index = exercises.firstIndex(where: { $0.code == source.code }) else { return false }
        let current = exercises[index]
        let disposition = WorkoutAssistance.switchDisposition(from: current.name, to: requested,
            hasExistingValues: drafts.contains { $0.exerciseCode == current.code && ($0.containsEntry || $0.isCompleted) })
        guard disposition != .unchangedMode else { return false }
        guard !isWorkoutEntryLocked else { return true }

        let approved = approvedExercise(matching: requested)
        // A broad catalog alias must not change the explicitly chosen load mode.
        let expectedKind = WorkoutAssistance.kind(requested)
        let templated = libraryTemplate(from: approved).flatMap {
            WorkoutAssistance.kind($0.name) == expectedKind ? $0 : nil
        }
        if disposition == .keepOriginal, exercises.indices.contains(index + 1) {
            let next = exercises[index + 1]
            if next.name.caseInsensitiveCompare(templated?.name ?? requested) == .orderedSame,
               groupAssignments[next.id] == nil,
               !drafts.contains(where: { $0.exerciseCode == next.code && ($0.containsEntry || $0.isCompleted) }) {
                requestedOpenExerciseCode = next.code
                return true
            }
        }
        let code = disposition == .keepOriginal ? nextAddedExerciseCode() : current.code
        let exercise = Exercise(code: code, name: templated?.name ?? requested,
            prescription: current.prescription, rest: current.rest,
            instructions: templated?.instructions ?? [], video: templated?.video ?? "")
        focusedField = nil
        parityFocusedField = nil
        if disposition == .keepOriginal {
            // Separate straight-set card, even when the original is in a group.
            // Do not reassign, rename, reset, or renumber the original group's rows.
            exercises.insert(exercise, at: index + 1)
            drafts.append(WorkoutSetDraft(exercise: exercise, setNumber: 1))
            parityMessage = "Kept your existing sets. Added \(exercise.name) as a separate exercise."
        } else {
            exercises[index] = exercise
            for row in drafts.indices where drafts[row].exerciseCode == current.code {
                drafts[row].exerciseName = exercise.name
                drafts[row].progressionTarget = nil
            }
            substitutionOriginals.removeValue(forKey: current.code)
            parityMessage = "Switched to \(exercise.name)."
        }
        requestedOpenExerciseCode = exercise.code
        persistActiveWorkout()
        return true
    }

    private func substituteExercise(_ exercise: Exercise, with name: String) {
        guard let exerciseIndex = exercises.firstIndex(where: { $0.id == exercise.id }) else { return }

        let approvedExercise = approvedExercise(matching: name)
        let canonicalName = ExerciseNameIdentity.catalogCanonicalName(forKey: ExerciseNameIdentity.key(for: name))
        let canonicalReplacement = canonicalName ?? approvedExercise?.name ?? name
        let replacementName = (WorkoutAssistance.kind(canonicalReplacement) == WorkoutAssistance.kind(name)
            ? canonicalReplacement : name)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .fwbTitleCased
        guard !replacementName.isEmpty else { return }
        if applyAssistanceTransition(from: exercise, to: replacementName) { return }

        if let original = substitutionOriginals[exercise.code],
           original.name.caseInsensitiveCompare(replacementName) == .orderedSame {
            revertSubstitution(for: exercise)
            return
        }

        guard exercise.name.caseInsensitiveCompare(replacementName) != .orderedSame else { return }

        if substitutionOriginals[exercise.code] == nil {
            substitutionOriginals[exercise.code] = exercise
        }

        let replacementTemplate = suggestedExercises.first {
            $0.name.caseInsensitiveCompare(replacementName) == .orderedSame
        } ?? libraryTemplate(from: approvedExercise) ?? ExerciseLibrary.exercise(named: replacementName)

        let replacement = Exercise(
            code: exercise.code,
            name: replacementName,
            prescription: exercise.prescription,
            rest: exercise.rest,
            instructions: replacementTemplate?.instructions ?? exercise.instructions,
            video: replacementTemplate?.video ?? ""
        )
        focusedField = nil
        withAnimation(.easeOut(duration: 0.18)) {
            exercises[exerciseIndex] = replacement
            for draftIndex in drafts.indices where matches(drafts[draftIndex], exercise) {
                drafts[draftIndex].exerciseName = replacement.name
                drafts[draftIndex].progressionTarget = nil
            }
        }
    }

    private func approvedExercise(matching name: String) -> ApprovedExercise? {
        let normalizedName = ExerciseNameIdentity.key(for: name)

        let exercises = exerciseLibraryStore.exercises
        return ExerciseNameIdentity.canonicalCatalogExercise(forKey: normalizedName, in: exercises)
            ?? exercises.first { exercise in
                ExerciseNameIdentity.key(for: exercise.name) == normalizedName
                    || exercise.aliases.contains { ExerciseNameIdentity.key(for: $0) == normalizedName }
            }
    }

    private func libraryTemplate(from approvedExercise: ApprovedExercise?) -> Exercise? {
        guard let approvedExercise else { return nil }

        let instructions = approvedExercise.instructions
            .split(whereSeparator: \.isNewline)
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        return Exercise(
            code: "",
            name: approvedExercise.name,
            prescription: "\(approvedExercise.defaultSets) x \(approvedExercise.defaultReps)",
            rest: "\(approvedExercise.defaultRestSeconds) sec",
            instructions: instructions,
            video: approvedExercise.demoURL ?? ""
        )
    }

    private func revertSubstitution(for exercise: Exercise) {
        guard let original = substitutionOriginals[exercise.code],
              let exerciseIndex = exercises.firstIndex(where: { $0.id == exercise.id }) else { return }

        if applyAssistanceTransition(from: exercise, to: original.name) { return }
        focusedField = nil
        withAnimation(.easeOut(duration: 0.18)) {
            exercises[exerciseIndex] = original
            for draftIndex in drafts.indices where matches(drafts[draftIndex], exercise) {
                drafts[draftIndex].exerciseName = original.name
                drafts[draftIndex].progressionTarget = nil
            }
            substitutionOriginals.removeValue(forKey: exercise.code)
        }
    }

    private func nameBinding(for snapshot: Exercise) -> Binding<String> {
        Binding(
            get: {
                (exercises.first(where: { $0.code == snapshot.code })?.name ?? snapshot.name)
                    .fwbTitleCased
            },
            set: { nextName in
                renameExercise(code: snapshot.code, to: nextName.fwbTitleCased)
            }
        )
    }

    private func renameExercise(code: String, to nextName: String) {
        guard let exerciseIndex = exercises.firstIndex(where: { $0.code == code }) else { return }
        let current = exercises[exerciseIndex]
        if applyAssistanceTransition(from: current, to: nextName) { return }
        let changedIdentity = ExerciseNameIdentity.key(for: current.name) != ExerciseNameIdentity.key(for: nextName)
        let approved = approvedExercise(matching: nextName)
        let template = suggestedExercises.first { ExerciseNameIdentity.key(for: $0.name) == ExerciseNameIdentity.key(for: nextName) }
            ?? libraryTemplate(from: approved) ?? ExerciseLibrary.exercise(named: nextName)
        exercises[exerciseIndex] = Exercise(
            code: current.code,
            name: nextName,
            prescription: current.prescription,
            rest: current.rest,
            instructions: changedIdentity ? template?.instructions ?? [] : current.instructions,
            video: changedIdentity ? template?.video ?? "" : current.video,
            progression: changedIdentity ? nil : current.progression,
            hasInvalidProgression: changedIdentity ? false : current.hasInvalidProgression
        )

        for draftIndex in drafts.indices where drafts[draftIndex].exerciseCode == code {
            drafts[draftIndex].exerciseName = nextName
            if changedIdentity { drafts[draftIndex].progressionTarget = nil }
        }
    }

    private func renumberSets(for exercise: Exercise) {
        let warmUpIndexes = drafts.indices.filter { matches(drafts[$0], exercise) && drafts[$0].isWarmUp }
        for (offset, index) in warmUpIndexes.enumerated() {
            drafts[index].setNumber = WorkoutSetNumber.warmUp(offset + 1)
        }

        let matchingIndexes = drafts.indices.filter { matches(drafts[$0], exercise) && !drafts[$0].isWarmUp }
        for (offset, index) in matchingIndexes.enumerated() {
            drafts[index].setNumber = offset + 1
        }
    }

    private func matches(_ draft: WorkoutSetDraft, _ exercise: Exercise) -> Bool {
        draft.exerciseCode == exercise.code && draft.exerciseName == exercise.name
    }

    private func loadSavedSets() async {
        if let seedSession {
            canPrefillCheckInGym = true
            if seedLoadedDate == nil {
                exercises = workout.exercises
                drafts = WorkoutHistoryCopyPlan.seedDrafts(session: seedSession, exercises: exercises)
                groupAssignments = [:]
                customWorkoutFormat = .single
                copiedDraftIDs = Set(drafts.map(\.id))
                seedBaselineToken = draftPersistenceToken
            }
            if seedLoadedDate != dateString {
                if seedLoadedDate != nil {
                    drafts = WorkoutHistoryCopyPlan.freshDrafts(drafts, exercises: exercises)
                    copiedDraftIDs = Set(drafts.map(\.id))
                    seededCopyWasEdited = false
                    seedBaselineToken = draftPersistenceToken
                }
                sessionID = UUID()
                baseRemoteUpdatedAt = nil
                seedLoadedDate = dateString
            }
            return
        }

        substitutionOriginals = [:]
        copiedDraftIDs = []
        groupAssignments = WorkoutSequencePlanner.inferredAssignments(for: workout)

        if isCustomWorkout && !isGeneratedWorkout {
            customWorkoutTitle = nil
            exercises = []
            drafts = []
        } else {
            exercises = workout.exercises
            drafts = initialDrafts(for: exercises)
        }

        let records = await logStore.load(
            email: clientEmail,
            workoutTitle: workout.title,
            entryDate: dateString,
            excludedExerciseCodes: ["WARMUP", "CARDIO"],
            includesTimedCardio: coachAccountID == nil
        )
        guard !Task.isCancelled else { return }
        sessionID = logStore.remoteSessionID ?? UUID()
        gymName = records.isEmpty ? (defaultGymName ?? "") : (records.compactMap(\.gymName).first ?? "")
        canPrefillCheckInGym = records.isEmpty && logStore.state == .ready && logStore.remoteSessionID == nil
        baseRemoteUpdatedAt = logStore.baseRemoteUpdatedAt

        if isGeneratedWorkout {
            exercises = GeneratedWorkoutLoggerPreparation.restoredExercises(
                originals: workout.exercises,
                records: records,
                isCompleted: logStore.completedAt != nil
            )
            // Retain exactly the saved sets when reopening a finished generated session.
            drafts = logStore.completedAt == nil
                ? initialDrafts(for: exercises)
                : []
        }

        for record in records {
            if !isCustomWorkout,
               let matchingExercise = exercises.first(where: { $0.code == record.exerciseCode }),
               matchingExercise.name != record.exerciseName {
                substituteExercise(matchingExercise, with: record.exerciseName)
            }

            if !exercises.contains(where: {
                $0.code == record.exerciseCode && $0.name == record.exerciseName
            }) {
                exercises.append(
                    Exercise(code: record.exerciseCode, name: record.exerciseName, prescription: "Custom", rest: "")
                )
            }

            let exercise = exercises.first {
                $0.code == record.exerciseCode && $0.name == record.exerciseName
            } ?? Exercise(code: record.exerciseCode, name: record.exerciseName)

            if let index = drafts.firstIndex(where: {
                $0.exerciseCode == record.exerciseCode && $0.setNumber == record.setNumber
            }) {
                drafts[index] = WorkoutSetDraft(
                    id: record.setID ?? drafts[index].id,
                    exercise: exercise,
                    setNumber: record.setNumber,
                    weight: Self.numberString(record.weightUsed),
                    reps: record.reps.map(Self.numberString) ?? "",
                    duration: record.durationSeconds.map(Self.numberString) ?? "",
                    notes: record.notes ?? "",
                    effortScale: record.effortScale,
                    effort: record.effortValue.map(Self.numberString) ?? "",
                    isCompleted: true,
                    setType: record.resolvedSetType,
                    progressionTarget: record.progressionTarget
                )
            } else {
                drafts.append(
                    WorkoutSetDraft(
                        id: record.setID ?? UUID(),
                        exercise: exercise,
                        setNumber: record.setNumber,
                        weight: Self.numberString(record.weightUsed),
                        reps: record.reps.map(Self.numberString) ?? "",
                        duration: record.durationSeconds.map(Self.numberString) ?? "",
                        notes: record.notes ?? "",
                        effortScale: record.effortScale,
                        effort: record.effortValue.map(Self.numberString) ?? "",
                        isCompleted: true,
                        setType: record.resolvedSetType,
                        progressionTarget: record.progressionTarget
                    )
                )
            }
        }

        if isCustomWorkout && exercises.isEmpty && !(isGeneratedWorkout && logStore.completedAt != nil) {
            exercises = workout.exercises
            drafts = initialDrafts(for: exercises)
        }

        if let recovered = await offlineSyncStore.restoreDraft(
            email: clientEmail,
            workoutTitle: workout.title,
            entryDate: dateString
        ) {
            guard !Task.isCancelled else { return }
            didChooseWorkoutGym = recovered.gymWasChosen ?? !WorkoutGymCheckInContext.isInheritedGym(
                recovered.gymName, defaultGym: defaultGymName)
            sessionID = recovered.stableSessionID
            if recovered.gymWasChosen == true {
                gymName = recovered.gymName ?? ""
            } else {
                gymName = recovered.gymName ?? gymName
            }
            baseRemoteUpdatedAt = recovered.baseRemoteUpdatedAt ?? baseRemoteUpdatedAt
            restoreWorkoutExercisesAndDrafts(from: recovered)
            let validExerciseIDs = Set(exercises.map(\.id))
            let validRecoveredAssignments = recovered.restoredGroupAssignments.filter {
                validExerciseIDs.contains($0.key)
            }
            let recoveredAssignments = isCustomWorkout
                ? validRecoveredAssignments
                : WorkoutSequencePlanner.normalizedAssignments(
                    exercises: exercises,
                    assignments: validRecoveredAssignments
                )
            restSecondsOverridesByExerciseCode = recovered.restoredRestTimerOverrides
            groupAssignments = recoveredAssignments.isEmpty
                ? WorkoutSequencePlanner.inferredAssignments(
                    for: Workout(
                        title: workout.title,
                        focus: workout.focus,
                        format: workout.format,
                        exercises: exercises
                    )
                )
                : recoveredAssignments
            if isCustomWorkout {
                customWorkoutFormat = WorkoutSequencePlanner.restoredCustomFormat(
                    exercises: exercises,
                    assignments: groupAssignments,
                    fallback: customWorkoutFormat
                )
            }
            substitutionOriginals = [:]

            if !isCustomWorkout {
                for exercise in exercises {
                    if let original = workout.exercises.first(where: { $0.code == exercise.code }),
                       original.name.caseInsensitiveCompare(exercise.name) != .orderedSame {
                        substitutionOriginals[exercise.code] = original
                    }
                }
            }

            restoredPersistenceToken = draftRecoveryToken
        }

        if isCustomWorkout && groupAssignments.isEmpty {
            groupAssignments = customWorkoutFormat == .circuit
                ? WorkoutRoundLayout.circuitAssignments(exercises: exercises)
                : WorkoutSequencePlanner.customAssignments(for: customWorkoutFormat, exercises: exercises)
        }
    }

    private func initialDrafts(for exercises: [Exercise]) -> [WorkoutSetDraft] {
        Self.makeDrafts(for: exercises, isGeneratedWorkout: isGeneratedWorkout,
                        warmUpCount: generatedWarmUpCount, workingSetCount: generatedWorkingSetCount)
    }

    private static func makeDrafts(
        for exercises: [Exercise],
        isGeneratedWorkout: Bool = false,
        warmUpCount: Int? = nil,
        workingSetCount: Int? = nil
    ) -> [WorkoutSetDraft] {
        let drafts = exercises.flatMap { exercise in
            let isCardio = exercise.code.caseInsensitiveCompare("CARDIO") == .orderedSame
            let count = isGeneratedWorkout && !isCardio ? (workingSetCount ?? setCount(from: exercise.prescription))
                : setCount(from: exercise.prescription)
            let working = (1...max(count, 1)).map {
                WorkoutSetDraft(
                    exercise: exercise,
                    setNumber: $0,
                    setType: isCardio || isGeneratedWorkout ? GeneratedWorkoutLoggerPreparation.initialSetType(for: exercise) : .working
                )
            }
            let warmUps = isGeneratedWorkout && !isCardio && warmUpCount != nil
                ? (0..<max(warmUpCount ?? 0, 0)).map {
                    WorkoutSetDraft(exercise: exercise, setNumber: WorkoutSetNumber.warmUp($0 + 1), setType: .warmUp)
                }
                : []
            return working + warmUps
        }
        return drafts
    }

    private static func setCount(from prescription: String) -> Int {
        let normalized = prescription.lowercased().replacingOccurrences(of: "×", with: "x")
        let patterns = [
            #"\d+\s*(?:sets?|rounds?)"#,
            #"\d+\s*x"#,
            #"x\s*\d+"#
        ]

        for pattern in patterns {
            guard let range = normalized.range(of: pattern, options: .regularExpression) else { continue }
            let number = normalized[range].filter(\.isNumber)
            if let count = Int(number) {
                return min(max(count, 1), 12)
            }
        }

        return 3
    }

    private static func numberString(_ value: Double) -> String {
        value.rounded() == value ? String(Int(value)) : String(value)
    }

    private var preferredEffortScale: WorkoutEffortScale {
        WorkoutEffortScale(rawValue: workoutEffortScale) ?? .rpe
    }

    private func previousResults(for exercise: Exercise) -> [Int: WorkoutHistoryRecord] {
        var results: [Int: WorkoutHistoryRecord] = [:]
        guard !ExerciseNameIdentity.key(for: exercise.name).isEmpty else { return results }

        for session in achievementHistoryStore.sessions where session.entryDate < dateString {
            for record in session.records where results[record.setNumber] == nil {
                guard WorkoutGym.matches(record.gymName, selectedGym: coachAccountID == nil ? gymName : nil),
                      !record.isCardio,
                      record.exerciseCode == exercise.code,
                      record.exerciseName.caseInsensitiveCompare(exercise.name) == .orderedSame else { continue }
                results[record.setNumber] = record
            }
        }

        return results
    }
}

extension WorkoutLoggingView where WorkoutSelector == EmptyView {
    init(
        workout: Workout,
        clientEmail: String,
        embedded: Bool = false,
        suggestedExercises: [Exercise] = [],
        seedSession: WorkoutHistorySession? = nil,
        confirmedRepeatGym: String? = nil,
        previewMode: Bool = false
    ) {
        self.init(
            workout: workout,
            clientEmail: clientEmail,
            embedded: embedded,
            suggestedExercises: suggestedExercises,
            seedSession: seedSession,
            confirmedRepeatGym: confirmedRepeatGym,
            previewMode: previewMode
        ) {
            EmptyView()
        }
    }
}

private struct EmbeddedWorkoutHeader: View {
    let workout: Workout

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(workout.formatLabel.uppercased())
                .font(FWBFont.footnote.bold())
                .tracking(1.1)
                .foregroundStyle(Color.fwbLime)

            Text(workout.title.fwbTitleCased)
                .font(FWBFont.sized(23).weight(.bold))

                .foregroundStyle(Color.fwbWarmWhite)
                .lineLimit(2)
                .minimumScaleFactor(0.72)
                .lineSpacing(-3)

            if !workout.focus.isEmpty {
                HStack(alignment: .top, spacing: 9) {
                    Text("FOCUS")
                        .font(FWBFont.footnote.bold())
                        .tracking(0.7)
                        .foregroundStyle(Color.fwbBrandPrimaryInk)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .frame(minHeight: 22)
                        .background(Color.fwbAccentFill, in: RoundedRectangle(cornerRadius: FWBLayout.controlRadius, style: .continuous))

                    Text(workout.focus)
                        .font(FWBFont.footnote.weight(.semibold))
                        .foregroundStyle(Color.fwbWarmWhite)
                        .fixedSize(horizontal: false, vertical: true)

                    Spacer(minLength: 0)
                }
                .padding(10)
                .background(Color.fwbSurface, in: RoundedRectangle(cornerRadius: FWBLayout.controlRadius, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: FWBLayout.controlRadius, style: .continuous).stroke(Color.fwbLine, lineWidth: 1) }
            }

            Text(workout.format.lowercased() == "custom"
                 ? "Add exercises from the library, log sets, and save everything from this page."
                 : workout.format.lowercased() == "mobility"
                    ? "Add stretches and foam-rolling movements from the mobility library, then save your session."
                    : "Open each exercise, log your sets, then save or finish the workout below.")
                .font(FWBFont.footnote)
                .foregroundStyle(Color.fwbMuted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct WorkoutSessionHeader: View {
    let title: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(FWBFont.title3.weight(.bold))

                .foregroundStyle(Color.fwbWarmWhite)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct WorkoutSourceRow: View {
    let title: String
    let description: String
    let icon: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(FWBFont.title3.weight(.semibold))
                .foregroundStyle(Color.fwbWorkoutAccent)
                .frame(width: 40, height: 40)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(FWBFont.subheadline.weight(.bold))
                    .foregroundStyle(Color.fwbLime)
                Text(description)
                    .font(FWBFont.caption)
                    .foregroundStyle(Color.fwbMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right")
                .font(FWBFont.footnote.weight(.semibold))
                .foregroundStyle(Color.fwbMuted)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, minHeight: 58, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

private struct CustomExerciseNameComposer: View {
    let suggestions: [String]
    let suggestionMuscleLabels: [String: String]
    let approvedExercises: [ApprovedExercise]
    let format: CustomWorkoutFormat
    let onAdd: (String, CustomExercisePlacement) -> Void

    @State private var exerciseName = ""
    @State private var placement: CustomExercisePlacement = .currentGroup
    @FocusState private var isFocused: Bool

    private var trimmedExerciseName: String {
        exerciseName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var matches: [String] {
        guard !trimmedExerciseName.isEmpty else { return [] }
        return ExerciseSuggestionLibrary.matches(
            query: trimmedExerciseName,
            within: suggestions
        )
    }

    private var hasExactMatch: Bool {
        suggestions.contains {
            $0.caseInsensitiveCompare(trimmedExerciseName) == .orderedSame
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("EXERCISE NAME")
                    .font(FWBFont.headline.weight(.semibold))

                    .foregroundStyle(Color.fwbWarmWhite)
                Text("Start typing to see suggestions, or enter your own exercise name.")
                    .font(FWBFont.footnote)
                    .foregroundStyle(Color.fwbMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if format == .circuit {
                HStack(spacing: 8) {
                    placementButton(
                        title: "CURRENT CIRCUIT",
                        systemImage: "plus",
                        value: .currentGroup
                    )
                    placementButton(
                        title: "NEW CIRCUIT",
                        systemImage: "plus.rectangle.on.rectangle",
                        value: .newCircuit
                    )
                }
            }

            if isFocused && !trimmedExerciseName.isEmpty {
                VStack(spacing: 0) {
                    ForEach(matches, id: \.self) { suggestion in
                        suggestionButton(suggestion)
                        if suggestion != matches.last || !hasExactMatch {
                            FWBRule()
                        }
                    }

                    if !hasExactMatch {
                        Button {
                            addExercise(named: trimmedExerciseName)
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "pencil.line")
                                    .foregroundStyle(Color.fwbLime)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("ADD MANUAL EXERCISE")
                                        .font(FWBFont.caption.weight(.semibold))
                                        .tracking(0.45)
                                        .foregroundStyle(Color.fwbMuted)
                                    Text(trimmedExerciseName.fwbTitleCased)
                                        .font(FWBFont.subheadline.weight(.bold))
                                        .foregroundStyle(Color.fwbWarmWhite)
                                }
                                Spacer(minLength: 8)
                                Image(systemName: "plus")
                                    .font(FWBFont.footnote.weight(.semibold))
                                    .foregroundStyle(Color.fwbLime)
                            }
                            .padding(.horizontal, 12)
                            .frame(minHeight: 50)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Add \(trimmedExerciseName) as a manual exercise")
                        .accessibilityIdentifier("customWorkout.addManualExercise")
                    }
                }
                .background(Color.fwbSurface, in: RoundedRectangle(cornerRadius: FWBLayout.controlRadius, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: FWBLayout.controlRadius, style: .continuous).stroke(Color.fwbLine, lineWidth: 1) }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(Color.fwbLime)
                TextField("Type an exercise name", text: $exerciseName)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .focused($isFocused)
                    .foregroundStyle(Color.fwbWarmWhite)
                    .tint(Color.fwbLime)
                    .onSubmit { addExercise(named: trimmedExerciseName) }
                    .accessibilityIdentifier("customWorkout.exerciseName")

                if !exerciseName.isEmpty {
                    Button {
                        exerciseName = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(Color.fwbMuted)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear exercise name")
                }
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 50)
            .background(Color.fwbSurface, in: RoundedRectangle(cornerRadius: FWBLayout.controlRadius, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: FWBLayout.controlRadius, style: .continuous).stroke(Color.fwbLine, lineWidth: 1) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fwbCard()
        .animation(.easeOut(duration: 0.16), value: matches)
        .onChange(of: format) { nextFormat in
            if nextFormat != .circuit {
                placement = .currentGroup
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("customWorkout.exerciseComposer")
    }

    private func placementButton(
        title: String,
        systemImage: String,
        value: CustomExercisePlacement
    ) -> some View {
        Button {
            placement = value
            isFocused = true
        } label: {
            Label(title, systemImage: systemImage)
                .font(FWBFont.caption.weight(.semibold))

                .foregroundStyle(placement == value ? Color.black : Color.fwbWarmWhite)
                .frame(maxWidth: .infinity, minHeight: 42)
                .background(placement == value ? Color.fwbAccentFill : Color.fwbSurface, in: RoundedRectangle(cornerRadius: FWBLayout.controlRadius, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: FWBLayout.controlRadius, style: .continuous).stroke(placement == value ? Color.fwbLime : Color.fwbLine, lineWidth: 1)
                }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(placement == value ? .isSelected : [])
    }

    private func suggestionButton(_ suggestion: String) -> some View {
        Button {
            addExercise(named: suggestion)
        } label: {
            HStack(spacing: 10) {
                ExerciseMuscleThumbnail(name: suggestion, approvedExercises: approvedExercises,
                    fallbackSystemName: "figure.strengthtraining.traditional")
                WorkoutExerciseSuggestionLabel(name: suggestion, muscleLabels: suggestionMuscleLabels)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                Image(systemName: "plus")
                    .font(FWBFont.footnote.weight(.semibold))
                    .foregroundStyle(Color.fwbLime)
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 46)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Add \(suggestion)")
        .accessibilityIdentifier("customWorkout.suggestion.\(suggestionIdentifier(suggestion))")
    }

    private func addExercise(named name: String) {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return }
        onAdd(trimmedName, placement)
        exerciseName = ""
        placement = .currentGroup
        isFocused = true
    }

    private func suggestionIdentifier(_ suggestion: String) -> String {
        suggestion
            .lowercased()
            .replacingOccurrences(of: "[^a-z0-9]+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }
}

private struct CustomWorkoutFormatPicker: View {
    @Binding var selection: CustomWorkoutFormat

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Choose a format")
                .font(FWBFont.sized(14).weight(.semibold))
            HStack(spacing: 6) {
                ForEach(CustomWorkoutFormat.allCases) { format in
                    Button { selection = format } label: {
                        Text(format.title == "Straight Sets" ? "Straight sets" : format.title)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(LoggerCompactButtonStyle(accented: selection == format))
                    .accessibilityValue(selection == format ? "Selected" : "Not selected")
                    .accessibilityAddTraits(selection == format ? .isSelected : [])
                    .accessibilityIdentifier("customWorkout.format.\(format.rawValue)")
                }
            }
            Text(selection.guide)
                .font(FWBFont.sized(12))
                .foregroundStyle(Color.fwbMuted)
        }
        .padding(12)
        .background(Color.fwbCard, in: RoundedRectangle(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).stroke(Color.fwbLine, lineWidth: 1) }
        .accessibilityIdentifier("customWorkout.formatPicker")
    }
}

private struct WorkoutGroupHeader: View {
    let assignment: WorkoutGroupAssignment
    let exercises: [Exercise]
    let roundCount: Int
    let guidedStep: GuidedWorkoutStep?
    let completedRounds: [String: Int]
    let roundTargets: [String: Int]
    let saveStatus: WorkoutGroupSaveStatus
    let roundRestStatus: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(assignment.label.uppercased())
                        .font(FWBFont.footnote.weight(.semibold))
                        .tracking(1.2)
                        .foregroundStyle(Color.fwbLime)
                    Text(roundTitle)
                        .font(FWBFont.sized(20).weight(.bold))

                        .foregroundStyle(Color.fwbWarmWhite)
                }

                Spacer(minLength: 8)

                Label(saveStatus.title, systemImage: saveStatus.systemImage)
                    .font(FWBFont.footnote.weight(.bold))
                    .foregroundStyle(Color.fwbMuted)
                    .lineLimit(1)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(exercises.enumerated()), id: \.element.id) { index, exercise in
                        sequenceItem(exercise: exercise, index: index)
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("workout.groupProgress")
    }

    private var displayRound: Int {
        if roundRestStatus != nil, let guidedStep {
            return max(guidedStep.round - 1, 1)
        }
        return guidedStep?.round ?? max(roundCount, 1)
    }

    private var groupIsComplete: Bool {
        guard roundCount > 0 else { return false }
        return exercises.allSatisfy {
            completedRounds[$0.id, default: 0] >= roundTargets[$0.id, default: roundCount]
        }
    }

    private var roundTitle: String {
        if groupIsComplete { return "ALL ROUNDS COMPLETE" }
        if roundRestStatus != nil { return "ROUND \(displayRound) COMPLETE" }
        return "ROUND \(displayRound) OF \(max(roundCount, 1))"
    }

    private func sequenceItem(exercise: Exercise, index: Int) -> some View {
        let target = roundTargets[exercise.id, default: roundCount]
        let isDone = completedRounds[exercise.id, default: 0] >= min(displayRound, target)
        let isNext = guidedStep?.exerciseID == exercise.id && roundRestStatus == nil
        let status = groupIsComplete || isDone ? "DONE" : isNext ? "NEXT" : "WAIT"
        let color = groupIsComplete || isDone ? Color.fwbSuccessText : isNext ? Color.fwbLime : Color.fwbMuted

        return VStack(alignment: .leading, spacing: 5) {
            Rectangle()
                .fill(color)
                .frame(height: 3)

            Text("\(displayCode(for: exercise, index: index)) · \(status)")
                .font(FWBFont.footnote.weight(.semibold))
                .tracking(0.45)
                .foregroundStyle(color)
                .lineLimit(1)

            Text(exercise.name.isEmpty ? "Exercise" : exercise.name.fwbTitleCased)
                .font(FWBFont.footnote.weight(.semibold))
                .foregroundStyle(groupIsComplete || isDone || isNext ? Color.fwbWarmWhite : Color.fwbMuted)
                .lineLimit(1)
        }
        .frame(width: exercises.count == 2 ? 142 : 126, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(displayCode(for: exercise, index: index)), \(exercise.name), \(status.lowercased())")
    }

    private func displayCode(for exercise: Exercise, index: Int) -> String {
        let rawCode = exercise.code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if !rawCode.isEmpty, !rawCode.hasPrefix("CW"), !rawCode.hasPrefix("ADD") {
            return rawCode
        }
        if assignment.kind == .circuit { return "C\(index + 1)" }
        let number = Int(assignment.label.split(separator: " ").last ?? "1") ?? 1
        let scalar = UnicodeScalar(64 + min(max(number, 1), 26)).map(String.init) ?? "A"
        return "\(scalar)\(index + 1)"
    }
}

private struct WorkoutRoundRestCallout: View {
    let status: String
    let restText: String
    let firstExerciseCode: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "timer")
                .font(FWBFont.headline.weight(.semibold))
                .foregroundStyle(Color.fwbLime)

            VStack(alignment: .leading, spacing: 2) {
                Text(status)
                    .font(FWBFont.footnote.weight(.semibold))
                    .tracking(0.7)
                    .foregroundStyle(Color.fwbLime)
                Text("Rest \(restText), then return to \(firstExerciseCode).")
                    .font(FWBFont.footnote.weight(.semibold))
                    .foregroundStyle(Color.fwbWarmWhite)
            }

            Spacer(minLength: 0)
        }
        .padding(12)
        .background(Color.fwbCard, in: RoundedRectangle(cornerRadius: FWBLayout.controlRadius, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: FWBLayout.controlRadius, style: .continuous).stroke(Color.fwbLime, lineWidth: 1) }
        .accessibilityElement(children: .combine)
    }
}

private struct WorkoutGroupFooter: View {
    let assignment: WorkoutGroupAssignment
    let exercises: [Exercise]
    let guidedStep: GuidedWorkoutStep?
    let canLogCurrentSet: Bool
    let onLogCurrentSet: (GuidedWorkoutStep) -> Void

    var body: some View {
        VStack(spacing: 8) {
            if let guidedStep {
                Button {
                    onLogCurrentSet(guidedStep)
                } label: {
                    Text(actionTitle(for: guidedStep))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(FWBPrimaryButtonStyle())
                .disabled(!canLogCurrentSet)
                .accessibilityHint(canLogCurrentSet ? "Logs this set and opens the next exercise" : "Enter weight or reps for the current set first")
                .accessibilityIdentifier("workout.group.logSet")

                Text("No rest until the full \(assignment.kind.title.lowercased()) round is complete.")
                    .font(FWBFont.caption.weight(.semibold))
                    .foregroundStyle(Color.fwbMuted)
                    .multilineTextAlignment(.center)
            } else {
                Text(assignment.label.uppercased())
                    .font(FWBFont.footnote.weight(.semibold))
                    .tracking(0.7)
                    .foregroundStyle(Color.fwbLime)
            }
        }
    }

    private func actionTitle(for step: GuidedWorkoutStep) -> String {
        let nextLabel: String
        if step.position < exercises.count {
            nextLabel = displayCode(index: step.position)
        } else if step.round < step.roundCount {
            nextLabel = displayCode(index: 0)
        } else {
            return "LOG SET · FINISH GROUP"
        }
        return "LOG SET · NEXT: \(nextLabel)"
    }

    private func displayCode(index: Int) -> String {
        guard exercises.indices.contains(index) else { return "NEXT" }
        let rawCode = exercises[index].code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if !rawCode.isEmpty, !rawCode.hasPrefix("CW"), !rawCode.hasPrefix("ADD") {
            return rawCode
        }
        if assignment.kind == .circuit { return "C\(index + 1)" }
        let number = Int(assignment.label.split(separator: " ").last ?? "1") ?? 1
        let scalar = UnicodeScalar(64 + min(max(number, 1), 26)).map(String.init) ?? "A"
        return "\(scalar)\(index + 1)"
    }
}

private struct WorkoutExerciseNavigationSheet: View {
    @Environment(\.dismiss) private var dismiss
    let rows: [WorkoutExerciseNavigationRow]
    @Binding var exercises: [Exercise]
    @Binding var assignments: [String: WorkoutGroupAssignment]
    let onSelect: (WorkoutExerciseNavigationRow) -> Void
    let onAddExercise: () -> Void
    let onRename: (WorkoutExerciseNavigationRow, String) -> Void
    let onFinishWorkout: () -> Void
    let isFinishing: Bool
    let canEdit: Bool
    @State private var editingRowID: String?
    @State private var editedName = ""
    @State private var renamedTitles: [String: String] = [:]
    @State private var isOrganizing = false

    private var orderedRows: [WorkoutExerciseNavigationRow] {
        rows.sorted { first, second in
            (exercises.firstIndex(where: { $0.id == first.id }) ?? .max)
                < (exercises.firstIndex(where: { $0.id == second.id }) ?? .max)
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 7) {
                    ForEach(orderedRows) { row in
                        VStack(spacing: 0) {
                            HStack(spacing: 0) {
                                Button {
                                    onSelect(row)
                                    dismiss()
                                } label: {
                                    HStack(spacing: 10) {
                                        Text(row.label)
                                            .font(FWBFont.sized(12).weight(.semibold))
                                            .foregroundStyle(Color.fwbWarmWhite)
                                            .frame(width: 32, height: 32)
                                            .background(Color.fwbSurface, in: RoundedRectangle(cornerRadius: 9))
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(renamedTitles[row.id] ?? row.title)
                                                .font(FWBFont.sized(14).weight(.semibold))
                                                .foregroundStyle(Color.fwbWarmWhite)
                                            if let group = assignments[row.id]?.label ?? row.group {
                                                Text(group).font(FWBFont.sized(11)).foregroundStyle(Color.fwbMuted)
                                            }
                                        }
                                        Spacer(minLength: 5)
                                        Text("\(row.completed)/\(row.total)")
                                            .font(FWBFont.sized(11).weight(.medium))
                                            .foregroundStyle(Color.fwbMuted)
                                        Image(systemName: row.total > 0 && row.completed == row.total ? "checkmark.circle.fill" : "chevron.right")
                                            .font(FWBFont.sized(12).weight(.semibold))
                                            .foregroundStyle(Color.fwbLime)
                                    }
                                    .frame(maxWidth: .infinity, minHeight: 58, alignment: .leading)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("\(row.title), \(row.completed) of \(row.total) sets complete")
                                .accessibilityHint("Jump to this exercise in your workout")
                                .accessibilityIdentifier("workout.exerciseJump.\(row.id)")
                                if canEdit {
                                    Button {
                                        editingRowID = row.id
                                        let currentName = renamedTitles[row.id] ?? row.title
                                        editedName = currentName == "Exercise" ? "" : currentName
                                    } label: {
                                        Image(systemName: "pencil")
                                            .foregroundStyle(Color.fwbLime)
                                            .frame(width: 44, height: 44)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("Edit \(row.title) name")
                                    .accessibilityIdentifier("workout.exerciseNavigation.rename.\(row.id)")
                                }
                            }
                            if editingRowID == row.id {
                                HStack(spacing: 8) {
                                    TextField("Exercise name", text: $editedName)
                                        .textInputAutocapitalization(.words)
                                        .autocorrectionDisabled()
                                        .submitLabel(.done)
                                        .onSubmit { saveName(for: row) }
                                        .foregroundStyle(Color.fwbWarmWhite)
                                        .padding(8)
                                        .background(Color.fwbSurface, in: RoundedRectangle(cornerRadius: 8))
                                        .accessibilityIdentifier("workout.exerciseNavigation.nameInput")
                                    Button("Save") { saveName(for: row) }
                                        .disabled(editedName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                                    Button("Cancel") { editingRowID = nil }
                                }
                                .font(FWBFont.sized(13).weight(.semibold))
                                .tint(Color.fwbLime)
                                .padding(.bottom, 10)
                            }
                            if isOrganizing && canEdit {
                                HStack(spacing: 10) {
                                    let position = orderedRows.firstIndex(where: { $0.id == row.id }) ?? 0
                                    Button { move(row, by: -1) } label: {
                                        Label("Up", systemImage: "arrow.up")
                                    }
                                    .disabled(position == 0)
                                    Button { move(row, by: 1) } label: {
                                        Label("Down", systemImage: "arrow.down")
                                    }
                                    .disabled(position == orderedRows.count - 1)
                                    Menu {
                                        Button("No group") { assignments.removeValue(forKey: row.id) }
                                        Section("Superset") {
                                            ForEach(WorkoutSequencePlanner.editableGroupIDs, id: \.self) { groupID in
                                                Button("Superset \(groupID)") {
                                                    assignments[row.id] = WorkoutGroupAssignment(
                                                        id: groupID, kind: .superset, label: "Superset \(groupID)")
                                                }
                                            }
                                        }
                                        Section("Circuit") {
                                            ForEach(WorkoutSequencePlanner.editableGroupIDs, id: \.self) { groupID in
                                                Button("Circuit \(groupID)") {
                                                    assignments[row.id] = WorkoutGroupAssignment(
                                                        id: groupID, kind: .circuit, label: "Circuit \(groupID)")
                                                }
                                            }
                                        }
                                    } label: {
                                        Label(assignments[row.id]?.label ?? "No group", systemImage: "square.stack.3d.up")
                                    }
                                    Spacer(minLength: 0)
                                }
                                .font(FWBFont.sized(12).weight(.semibold))
                                .tint(Color.fwbLime)
                                .padding(.bottom, 10)
                            }
                        }
                        .padding(.horizontal, 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.fwbCard, in: RoundedRectangle(cornerRadius: 12))
                        .overlay { RoundedRectangle(cornerRadius: 12).stroke(Color.fwbLine, lineWidth: 1) }
                    }
                }
                .padding(16)
            }
            .background(Color.fwbBackground.ignoresSafeArea())
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 8) {
                    Button {
                        onAddExercise()
                        dismiss()
                    } label: {
                        Label("Add exercise", systemImage: "plus")
                            .frame(maxWidth: .infinity, minHeight: 48)
                    }
                    .buttonStyle(FWBPrimaryButtonStyle())
                    .disabled(!canEdit)
                    .accessibilityIdentifier("workout.exerciseNavigation.addExercise")

                    Button {
                        onFinishWorkout()
                        dismiss()
                    } label: {
                        Label("Finish workout", systemImage: "checkmark")
                            .frame(maxWidth: .infinity, minHeight: 48)
                    }
                    .buttonStyle(FWBSecondaryButtonStyle())
                    .disabled(isFinishing)
                    .accessibilityIdentifier("workout.exerciseNavigation.finishWorkout")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(Color.fwbBackground)
            }
            .fwbInlinePageTitle(Text("Workout exercises"))
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(isOrganizing ? "Done organizing" : "Organize") { isOrganizing.toggle() }
                        .disabled(!canEdit)
                        .foregroundStyle(Color.fwbLime)
                        .accessibilityIdentifier("workout.exerciseNavigation.organize")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .accessibilityIdentifier("workout.exerciseNavigation")
        .onDisappear {
            if canEdit {
                assignments = WorkoutSequencePlanner.normalizedAssignments(exercises: exercises, assignments: assignments)
            }
        }
    }

    private func move(_ row: WorkoutExerciseNavigationRow, by offset: Int) {
        guard let position = orderedRows.firstIndex(where: { $0.id == row.id }),
              orderedRows.indices.contains(position + offset),
              let source = exercises.firstIndex(where: { $0.id == row.id }),
              let target = exercises.firstIndex(where: { $0.id == orderedRows[position + offset].id }) else { return }
        exercises.swapAt(source, target)
    }

    private func saveName(for row: WorkoutExerciseNavigationRow) {
        let name = editedName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        onRename(row, name)
        renamedTitles[row.id] = name.fwbTitleCased
        editingRowID = nil
    }
}

private struct WorkoutExerciseReorderSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var order: [WorkoutParityGroup.ID]
    @State private var members: [WorkoutParityGroup.ID: [Exercise]]
    let groups: [WorkoutParityGroup]
    let onDone: ([Exercise]) -> Void

    init(groups: [WorkoutParityGroup], onDone: @escaping ([Exercise]) -> Void) {
        self.groups = groups
        self.onDone = onDone
        _order = State(initialValue: groups.map(\.id))
        _members = State(initialValue: Dictionary(uniqueKeysWithValues: groups.map { ($0.id, $0.exercises) }))
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Workout order") {
                    ForEach(order, id: \.self) { id in
                        Text(groups.first { $0.id == id }?.title ?? "Exercise")
                    }
                    .onMove { order.move(fromOffsets: $0, toOffset: $1) }
                }
                ForEach(groups.filter { $0.exercises.count > 1 }) { group in
                    Section(group.title) {
                        ForEach(members[group.id, default: []]) { exercise in
                            Text(exercise.name.isEmpty ? exercise.code : exercise.name)
                        }
                        .onMove { members[group.id, default: []].move(fromOffsets: $0, toOffset: $1) }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.fwbCanvas.ignoresSafeArea())
            .environment(\.editMode, .constant(.active))
            .fwbInlinePageTitle(Text("Reorder Exercises"))
            .toolbarBackground(Color.fwbCanvas, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        onDone(order.flatMap { members[$0, default: []] })
                        dismiss()
                    }
                }
            }
        }
    }
}

private struct WorkoutSequenceEditorView: View {
    @Environment(\.dismiss) private var dismiss

    @Binding var exercises: [Exercise]
    @Binding var assignments: [String: WorkoutGroupAssignment]
    let onAddExercise: () -> Void
    let onRemoveExercise: (Exercise) -> Void
    @State private var exerciseToRemove: Exercise?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Add exercises, drag them into order, and group two or more in a superset or circuit to turn on guided rounds.")
                        .font(FWBFont.subheadline)
                        .foregroundStyle(Color.fwbMuted)
                        .listRowBackground(Color.fwbCard)
                }

                Section("WORKOUT ORDER") {
                    if exercises.isEmpty {
                        Text("No exercises yet. Add your first exercise below.")
                            .font(FWBFont.subheadline)
                            .foregroundStyle(Color.fwbMuted)
                            .listRowBackground(Color.fwbCard)
                    }
                    ForEach(exercises) { exercise in
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(exercise.name.fwbTitleCased)
                                    .font(FWBFont.headline.weight(.bold))
                                    .foregroundStyle(Color.fwbWarmWhite)
                                Text(exercise.code.uppercased())
                                    .font(FWBFont.footnote.weight(.semibold))
                                    .foregroundStyle(Color.fwbMuted)
                            }

                            Spacer(minLength: 8)

                            assignmentMenu(for: exercise)
                        }
                        .frame(minHeight: 54)
                        .listRowBackground(Color.fwbCard)
                        .accessibilityElement(children: .contain)
                    }
                    .onMove { offsets, destination in
                        exercises.move(fromOffsets: offsets, toOffset: destination)
                    }
                }

                Section {
                    Label("Between exercises: no timer", systemImage: "forward.fill")
                    Label("After a full round: use the group rest timer", systemImage: "timer")
                } header: {
                    Text("REST BEHAVIOR")
                }
                .font(FWBFont.footnote.weight(.semibold))
                .foregroundStyle(Color.fwbMuted)
                .listRowBackground(Color.fwbCard)
            }
            .scrollContentBackground(.hidden)
            .background(Color.fwbBackground)
            .environment(\.editMode, .constant(.active))
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 8) {
                    Button {
                        onAddExercise()
                        dismiss()
                    } label: {
                        Label("Add exercise", systemImage: "plus")
                            .frame(maxWidth: .infinity, minHeight: 48)
                    }
                    .buttonStyle(FWBPrimaryButtonStyle())
                    .accessibilityIdentifier("workout.sequence.addExercise")

                    if !exercises.isEmpty {
                        Menu {
                            ForEach(exercises) { exercise in
                                Button(exercise.name.isEmpty ? exercise.code.uppercased() : exercise.name, role: .destructive) {
                                    exerciseToRemove = exercise
                                }
                            }
                        } label: {
                            Label("Remove exercise", systemImage: "minus.circle")
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(FWBSecondaryButtonStyle())
                        .accessibilityIdentifier("workout.sequence.removeExercise")
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(Color.fwbBackground)
            }
            .fwbInlinePageTitle(Text("Organize Exercises"))
            .toolbarBackground(Color.fwbBackground, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        assignments = WorkoutSequencePlanner.normalizedAssignments(
                            exercises: exercises,
                            assignments: assignments
                        )
                        dismiss()
                    }
                    .font(FWBFont.headline.weight(.bold))
                    .foregroundStyle(Color.fwbLime)
                }
            }
            .onDisappear {
                assignments = WorkoutSequencePlanner.normalizedAssignments(
                    exercises: exercises,
                    assignments: assignments
                )
            }
            .confirmationDialog("Remove exercise?", isPresented: Binding(
                get: { exerciseToRemove != nil },
                set: { if !$0 { exerciseToRemove = nil } }
            ), titleVisibility: .visible) {
                Button("Remove Exercise", role: .destructive) {
                    if let exerciseToRemove { onRemoveExercise(exerciseToRemove) }
                    exerciseToRemove = nil
                }
                Button("Cancel", role: .cancel) { exerciseToRemove = nil }
            } message: {
                Text("This removes the exercise and its current set entries from this workout only. The original program stays unchanged.")
            }
        }
    }

    private func assignmentMenu(for exercise: Exercise) -> some View {
        Menu {
            Button {
                assignments.removeValue(forKey: exercise.id)
            } label: {
                Label("No Group", systemImage: assignments[exercise.id] == nil ? "checkmark" : "minus")
            }

            Section("SUPERSET") {
                ForEach(WorkoutSequencePlanner.editableGroupIDs, id: \.self) { groupID in
                    Button {
                        assignments[exercise.id] = WorkoutGroupAssignment(
                            id: groupID,
                            kind: .superset,
                            label: "Superset \(groupID)"
                        )
                    } label: {
                        Label(
                            "Superset \(groupID)",
                            systemImage: assignments[exercise.id]?.id == groupID ? "checkmark" : "link"
                        )
                    }
                }
            }

            Section("CIRCUIT") {
                Button {
                    assignments[exercise.id] = WorkoutGroupAssignment(
                        id: "CIRCUIT",
                        kind: .circuit,
                        label: "Circuit"
                    )
                } label: {
                    Label(
                        "Circuit",
                        systemImage: assignments[exercise.id]?.id == "CIRCUIT" ? "checkmark" : "repeat"
                    )
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(assignments[exercise.id]?.label.uppercased() ?? "NO GROUP")
                    .font(FWBFont.footnote.weight(.semibold))
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(FWBFont.caption.bold())
            }
            .foregroundStyle(assignments[exercise.id] == nil ? Color.fwbMuted : Color.fwbLime)
            .padding(.horizontal, 10)
            .frame(minHeight: 38)
            .background(Color.fwbSurface, in: RoundedRectangle(cornerRadius: FWBLayout.controlRadius, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: FWBLayout.controlRadius, style: .continuous).stroke(Color.fwbLine, lineWidth: 1) }
        }
        .accessibilityLabel("Group for \(exercise.name)")
        .accessibilityValue(assignments[exercise.id]?.label ?? "No group")
    }
}

private enum WorkoutCopyRequest: Identifiable {
    case lastWorkout
    case previousSet(UUID, Int)

    var id: String {
        switch self {
        case .lastWorkout: "last-workout"
        case .previousSet(let id, _): "previous-set-\(id.uuidString)"
        }
    }
}

private struct WorkoutHistoryCopyPromptView: View {
    @Environment(\.dismiss) private var dismiss

    let request: WorkoutHistoryCopyPromptRequest
    let onCopy: (WorkoutExerciseCopySource) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("EXERCISE HISTORY")
                            .font(FWBFont.footnote.weight(.semibold))
                            .tracking(1.3)
                            .foregroundStyle(Color.fwbLime)
                        Text("CHOOSE PAST SETS")
                            .font(FWBFont.sized(24).weight(.bold))

                            .foregroundStyle(Color.fwbWarmWhite)
                    }

                    Spacer(minLength: 0)

                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(FWBFont.headline.weight(.semibold))
                            .foregroundStyle(Color.fwbWarmWhite)
                            .frame(width: 42, height: 42)
                            .background(Color.fwbSurface, in: RoundedRectangle(cornerRadius: FWBLayout.controlRadius, style: .continuous))
                            .overlay { RoundedRectangle(cornerRadius: FWBLayout.controlRadius, style: .continuous).stroke(Color.fwbLine, lineWidth: 1) }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Start fresh")
                }

                Text(request.currentGym.map {
                    "Copy your previous \(request.exercise.name.fwbTitleCased) sets at \($0) into today’s workout."
                } ?? "You logged \(request.exercise.name.fwbTitleCased) before. Choose the gym and set values to copy into today’s workout.")
                    .font(FWBFont.subheadline.weight(.semibold))
                    .foregroundStyle(Color.fwbMuted)
                    .fixedSize(horizontal: false, vertical: true)

                ForEach(Array(request.sources.enumerated()), id: \.offset) { index, source in
                    VStack(alignment: .leading, spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(Self.formattedDate(source.entryDate).uppercased())
                                .font(FWBFont.headline.weight(.semibold))
                                .foregroundStyle(Color.fwbWarmWhite)
                            Text(source.workoutTitle.uppercased())
                                .font(FWBFont.caption.weight(.bold))
                                .tracking(0.5)
                                .foregroundStyle(Color.fwbMuted)
                                .lineLimit(2)
                        }

                        HStack(spacing: 8) {
                            Label(source.gymName ?? "Gym not recorded", systemImage: "mappin.and.ellipse")
                                .font(FWBFont.subheadline.weight(.semibold))
                                .foregroundStyle(Color.fwbLime)
                                .lineLimit(2)
                            if let currentGym = request.currentGym,
                               WorkoutGym.matches(source.gymName, selectedGym: currentGym) {
                                Text("CURRENT GYM")
                                    .font(FWBFont.caption2.weight(.bold))
                                    .foregroundStyle(Color.fwbMuted)
                            }
                        }

                        HStack(spacing: 6) {
                            promptHeading("SET", width: 48)
                            promptHeading("WEIGHT", width: nil)
                            promptHeading("REPS", width: 66)
                        }

                        VStack(spacing: 6) {
                            ForEach(Array(source.records.enumerated()), id: \.offset) { _, record in
                                HStack(spacing: 6) {
                                    promptValue(Self.setLabel(for: record), width: 48)
                                    promptValue(Self.formatted(record.weightUsed), width: nil)
                                    promptValue(record.reps.map(Self.formatted) ?? "—", width: 66)
                                }
                            }
                        }

                        Button("COPY THESE SETS") {
                            onCopy(source)
                            dismiss()
                        }
                        .buttonStyle(FWBPrimaryButtonStyle())
                        .accessibilityIdentifier(index == 0 ? "workout.historyCopy.copy" : "workout.historyCopy.copy.\(index)")
                    }
                    .padding(14)
                    .background(Color.fwbCard, in: RoundedRectangle(cornerRadius: FWBLayout.controlRadius, style: .continuous))
                    .overlay { RoundedRectangle(cornerRadius: FWBLayout.controlRadius, style: .continuous).stroke(Color.fwbLime.opacity(0.65), lineWidth: 1) }
                }

                Button("START FRESH") {
                    dismiss()
                }
                .buttonStyle(FWBSecondaryButtonStyle())
                .accessibilityIdentifier("workout.historyCopy.fresh")

                Text("You can edit every copied value before finishing the workout.")
                    .font(FWBFont.caption)
                    .foregroundStyle(Color.fwbMuted)
                    .frame(maxWidth: .infinity, alignment: .center)
            }
            .padding(FWBLayout.pagePadding)
        }
        .background(Color.fwbBackground.ignoresSafeArea())
    }

    private func promptHeading(_ text: String, width: CGFloat?) -> some View {
        Text(text)
            .font(FWBFont.caption2.weight(.semibold))
            .tracking(0.55)
            .foregroundStyle(Color.fwbMuted)
            .frame(maxWidth: width == nil ? .infinity : nil)
            .frame(width: width)
    }

    private func promptValue(_ text: String, width: CGFloat?) -> some View {
        Text(text)
            .font(FWBFont.subheadline.weight(.semibold))
            .foregroundStyle(Color.fwbWarmWhite)
            .frame(maxWidth: width == nil ? .infinity : nil)
            .frame(width: width)
            .frame(minHeight: 48)
            .background(Color.fwbSurface, in: RoundedRectangle(cornerRadius: FWBLayout.controlRadius, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: FWBLayout.controlRadius, style: .continuous).stroke(Color.fwbLine, lineWidth: 1) }
    }

    private static func setLabel(for record: WorkoutHistoryRecord) -> String {
        record.resolvedSetType == .warmUp ? "W" : String(record.setNumber)
    }

    private static func formatted(_ value: Double) -> String {
        value.rounded() == value ? String(Int(value)) : String(format: "%.1f", value)
    }

    private static func formattedDate(_ entryDate: String) -> String {
        let parser = DateFormatter()
        parser.calendar = Calendar(identifier: .gregorian)
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.dateFormat = "yyyy-MM-dd"
        guard let date = parser.date(from: entryDate) else { return entryDate }
        return date.formatted(date: .abbreviated, time: .omitted)
    }
}

@MainActor
final class ExerciseRemoteImageLoader: ObservableObject {
    @Published private(set) var image: UIImage?
    @Published private(set) var isLoading = false

    private static let cache = NSCache<NSString, UIImage>()

    func load(urls: [URL], animated: Bool) async {
        guard !urls.isEmpty else { return }
        let key = NSString(string: "\(animated ? "motion" : "still")|\(urls.map(\.absoluteString).joined(separator: "|"))")
        if let cached = Self.cache.object(forKey: key) {
            image = cached
            return
        }

        isLoading = true
        defer { isLoading = false }
        for url in urls {
            guard !Task.isCancelled else { return }
            do {
                let request = URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 20)
                let (data, response) = try await URLSession.shared.data(for: request)
                guard !Task.isCancelled,
                      let http = response as? HTTPURLResponse,
                      (200..<300).contains(http.statusCode),
                      let decoded = Self.decode(data: data, animated: animated) else { continue }
                Self.cache.setObject(decoded, forKey: key, cost: data.count)
                image = decoded
                return
            } catch is CancellationError {
                return
            } catch {
                continue
            }
        }
    }

    private static func decode(data: Data, animated: Bool) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return UIImage(data: data)
        }
        let frameCount = CGImageSourceGetCount(source)
        guard animated, frameCount > 1 else { return thumbnail(from: source, at: 0) }

        var images: [UIImage] = []
        var duration: TimeInterval = 0
        images.reserveCapacity(frameCount)
        for index in 0..<frameCount {
            guard let image = thumbnail(from: source, at: index) else { continue }
            images.append(image)
            duration += frameDuration(source: source, index: index)
        }
        guard !images.isEmpty else { return nil }
        return UIImage.animatedImage(with: images, duration: max(duration, Double(images.count) * 0.08))
    }

    fileprivate nonisolated static func thumbnail(from source: CGImageSource, at index: Int, maxPixels: Int = 1_200) -> UIImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary) else { return nil }
        return UIImage(cgImage: cgImage)
    }

    private static func frameDuration(source: CGImageSource, index: Int) -> TimeInterval {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [String: Any] else { return 0.1 }
        let delay = recursiveDelay(in: properties)
        return delay >= 0.02 ? delay : 0.1
    }

    private static func recursiveDelay(in dictionary: [String: Any]) -> TimeInterval {
        for key in ["UnclampedDelayTime", "DelayTime"] {
            if let number = dictionary[key] as? NSNumber { return number.doubleValue }
        }
        for value in dictionary.values {
            if let nested = value as? [String: Any] {
                let delay = recursiveDelay(in: nested)
                if delay > 0 { return delay }
            }
        }
        return 0
    }
}

struct ExerciseMotionClip: Sendable {
    let frames: [UIImage]
    private let frameEnds: [TimeInterval]
    var duration: TimeInterval { frameEnds[frameEnds.count - 1] }

    func frameIndex(at elapsed: TimeInterval) -> Int {
        let position = max(0, elapsed).truncatingRemainder(dividingBy: duration)
        return frameEnds.firstIndex { position < $0 } ?? 0
    }

    static let maximumBytes = 4 * 1_024 * 1_024

    static func load(from url: URL) async -> Self? {
        guard ExerciseMediaURL.approvedMotionURL(url.absoluteString) == url else { return nil }
        do {
            let request = URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 15)
            let (bytes, response) = try await URLSession.shared.bytes(for: request, delegate: ExerciseMotionRedirectPolicy())
            defer { bytes.task.cancel() }
            guard let http = response as? HTTPURLResponse, http.statusCode == 200, http.url == url,
                  http.expectedContentLength <= Int64(maximumBytes) else { return nil }
            var data = Data()
            for try await byte in bytes {
                guard data.count < maximumBytes else { return nil }
                data.append(byte)
            }
            try Task.checkCancellation()
            return decode(data: data)
        } catch {
            return nil
        }
    }

    static func decode(data: Data) -> Self? {
        guard data.count <= maximumBytes,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let identifier = CGImageSourceGetType(source) as String?,
              [UTType.webP.identifier, UTType.gif.identifier].contains(identifier) else { return nil }

        let count = CGImageSourceGetCount(source)
        guard (2...48).contains(count) else { return nil }
        let isWebP = identifier == UTType.webP.identifier
        let dictionaryKey = isWebP ? kCGImagePropertyWebPDictionary : kCGImagePropertyGIFDictionary
        let frameInfoKey = isWebP ? kCGImagePropertyWebPFrameInfoArray : kCGImagePropertyGIFFrameInfoArray
        let unclampedKey = isWebP ? kCGImagePropertyWebPUnclampedDelayTime : kCGImagePropertyGIFUnclampedDelayTime
        let delayKey = isWebP ? kCGImagePropertyWebPDelayTime : kCGImagePropertyGIFDelayTime
        let properties = CGImageSourceCopyProperties(source, nil) as? [CFString: Any]
        let timing = (properties?[dictionaryKey] as? [CFString: Any])?[frameInfoKey] as? [[CFString: Any]] ?? []

        var frames: [UIImage] = []
        var frameEnds: [TimeInterval] = []
        var totalPixels = 0
        var elapsed: TimeInterval = 0
        for index in 0..<count {
            guard !Task.isCancelled,
                  let frameProperties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
                  let width = frameProperties[kCGImagePropertyPixelWidth] as? Int, (1...2_048).contains(width),
                  let height = frameProperties[kCGImagePropertyPixelHeight] as? Int, (1...2_048).contains(height),
                  let frame = ExerciseRemoteImageLoader.thumbnail(from: source, at: index, maxPixels: 720) else { return nil }
            totalPixels += Int(frame.size.width) * Int(frame.size.height)
            guard totalPixels <= 8_000_000 else { return nil }
            let frameTiming = timing.indices.contains(index) ? timing[index] : frameProperties[dictionaryKey] as? [CFString: Any]
            let delay = (frameTiming?[unclampedKey] as? NSNumber)?.doubleValue
                ?? (frameTiming?[delayKey] as? NSNumber)?.doubleValue ?? 0.1
            elapsed += delay.isFinite ? min(max(delay, 0.02), 5) : 0.1
            frames.append(frame)
            frameEnds.append(elapsed)
        }
        return Self(frames: frames, frameEnds: frameEnds)
    }
}

private final class ExerciseMotionRedirectPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

/// Finds the two photograph panels from their pixel bounds rather than choosing
/// a template by its border color. Unknown artwork remains uncropped.
enum ExercisePhotoPanelBounds {
    static func normalizedCropRect(in image: CGImage, firstPoseOnly: Bool = false) -> CGRect? {
        let width = image.width
        let height = image.height
        guard width >= 40, height >= 40 else { return nil }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let decoded = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
            return true
        }
        guard decoded else { return nil }
        let corner = [Int(pixels[0]), Int(pixels[1]), Int(pixels[2])]
        var photoPixels = [Bool](repeating: false, count: width * height)
        for index in photoPixels.indices {
            let offset = index * 4
            let red = Int(pixels[offset])
            let green = Int(pixels[offset + 1])
            let blue = Int(pixels[offset + 2])
            // Exclude the smooth light matte, gold/green label strips, and the
            // dark outer canvas. Gym photos occupy a broad, continuous area.
            photoPixels[index] = max(red, green, blue) < 220
                && max(abs(red - corner[0]), abs(green - corner[1]), abs(blue - corner[2])) > 22
                && pixels[offset + 3] > 220
        }
        let middleRows = Int(CGFloat(height) * 0.2)..<Int(CGFloat(height) * 0.8)
        var columns = [Bool](repeating: false, count: Int(CGFloat(width) * 0.78))
        for x in columns.indices {
            let count = middleRows.reduce(0) { $0 + (photoPixels[$1 * width + x] ? 1 : 0) }
            columns[x] = CGFloat(count) / CGFloat(middleRows.count) > 0.35
        }
        guard let horizontal = largestSpan(in: columns, maximumGap: max(3, Int(CGFloat(width) * 0.016))),
              horizontal.lowerBound <= Int(CGFloat(width) * 0.12),
              horizontal.count >= Int(CGFloat(width) * 0.35) else { return nil }
        var rows = [Bool](repeating: false, count: height)
        for y in rows.indices {
            let count = horizontal.reduce(0) { $0 + (photoPixels[y * width + $1] ? 1 : 0) }
            rows[y] = CGFloat(count) / CGFloat(horizontal.count) > 0.35
        }
        guard let vertical = largestSpan(in: rows, maximumGap: max(2, Int(CGFloat(height) * 0.03))),
              vertical.count >= Int(CGFloat(height) * 0.55) else { return nil }
        let midpoint = horizontal.lowerBound + horizontal.count / 2
        let searchMargin = Int(Double(horizontal.count) * 0.15)
        let separator = firstPoseOnly
            ? (midpoint - searchMargin...midpoint + searchMargin)
                .filter { !columns[$0] }
                .min { abs($0 - midpoint) < abs($1 - midpoint) }
            : nil
        let visibleWidth = (separator ?? horizontal.upperBound) - horizontal.lowerBound
        return CGRect(x: CGFloat(horizontal.lowerBound) / CGFloat(width),
                      y: CGFloat(vertical.lowerBound) / CGFloat(height),
                      width: CGFloat(visibleWidth) / CGFloat(width),
                      height: CGFloat(vertical.count) / CGFloat(height))
    }

    /// Reviewed bundled illustrations use two equal panels. Catalog artwork also
    /// needs a clear gutter, so wide single-pose artwork still renders whole.
    static func illustrationFirstPose(in image: CGImage, reviewedPair: Bool = false) -> CGRect? {
        guard image.width >= 40, image.height >= 40,
              (1.93...2.08).contains(Double(image.width) / Double(image.height)) else { return nil }
        let half = CGRect(x: 0, y: 0, width: 0.5, height: 1)
        if reviewedPair { return half }

        let width = 80
        let height = 40
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let decoded = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
            return true
        }
        guard decoded else { return nil }
        func occupied(_ columns: Range<Int>) -> Int {
            (4..<(height - 4)).reduce(0) { count, y in
                count + columns.reduce(0) { rowCount, x in
                    let offset = (y * width + x) * 4
                    let visible = pixels[offset + 3] > 192 && min(pixels[offset], pixels[offset + 1], pixels[offset + 2]) < 195
                    return rowCount + (visible ? 1 : 0)
                }
            }
        }
        let midpoint = width / 2
        guard occupied(4..<(midpoint - 3)) > 30, occupied((midpoint + 3)..<(width - 4)) > 30,
              occupied((midpoint - 1)..<(midpoint + 1)) < 9 else { return nil }
        return half
    }

    private static func largestSpan(in values: [Bool], maximumGap: Int) -> Range<Int>? {
        var best: Range<Int>?
        var start: Int?
        var last = 0
        for index in values.indices where values[index] {
            if let activeStart = start, index - last > maximumGap {
                let span = activeStart..<(last + 1)
                if span.count > (best?.count ?? 0) { best = span }
                start = index
            } else if start == nil {
                start = index
            }
            last = index
        }
        if let start {
            let span = start..<(last + 1)
            if span.count > (best?.count ?? 0) { best = span }
        }
        return best
    }
}

/// Both compact thumbnails and the full exercise guide share the detected crop.
struct ExerciseBrandedArtwork: View {
    @StateObject private var loader = ExerciseRemoteImageLoader()
    @State private var cropRect: CGRect?
    @State private var photoAspectRatio: CGFloat = 5 / 3
    @State private var hasPosePair = false
    let urls: [URL]
    let isBranded: Bool
    var preservesPhotoAspectRatio = false
    var illustrationFallbackAsset: String? = nil
    var prefersFirstPose = false
    var isCatalogIllustration = false
    var fallbackAnatomyAsset: String? = nil
    var showsPoseLabels = false

    private func photoPanelCrop(for image: UIImage?) -> CGRect? {
        guard let pixels = image?.cgImage else { return nil }
        if isBranded { return ExercisePhotoPanelBounds.normalizedCropRect(in: pixels, firstPoseOnly: prefersFirstPose) }
        if isCatalogIllustration && prefersFirstPose { return ExercisePhotoPanelBounds.illustrationFirstPose(in: pixels) }
        return nil
    }

    var body: some View {
        if showsPoseLabels {
            VStack(spacing: 0) {
                artwork.accessibilityHidden(true)
                if hasPosePair { ExercisePoseLabels() }
            }
        } else {
            artwork
        }
    }

    private var artwork: some View {
        GeometryReader { proxy in
            ZStack {
                Color.fwbSurface
                if let image = loader.image {
                    ExerciseUIImageView(image: image, normalizedCropRect: cropRect, contentMode: .scaleAspectFit)
                } else if let illustrationFallbackAsset {
                    ExerciseBundledArtwork(asset: illustrationFallbackAsset, prefersFirstPose: prefersFirstPose,
                                           fallbackAnatomyAsset: fallbackAnatomyAsset)
                } else if let fallbackAnatomyAsset {
                    Image(fallbackAnatomyAsset).resizable().scaledToFit()
                } else if loader.isLoading {
                    ProgressView().tint(Color.fwbLime)
                } else {
                    Image(systemName: "figure.strengthtraining.traditional")
                        .foregroundStyle(Color.fwbMuted)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
        }
        .aspectRatio(preservesPhotoAspectRatio ? photoAspectRatio : nil, contentMode: .fit)
        .task(id: urls) {
            await loader.load(urls: urls, animated: false)
            guard !Task.isCancelled else { return }
            cropRect = photoPanelCrop(for: loader.image)
            if let image = loader.image, image.size.height > 0 {
                let crop = cropRect ?? CGRect(x: 0, y: 0, width: 1, height: 1)
                photoAspectRatio = (image.size.width * crop.width) / (image.size.height * crop.height)
            }
            guard showsPoseLabels else { return }
            if let image = loader.image?.cgImage {
                hasPosePair = (isBranded && cropRect != nil) ||
                    (isCatalogIllustration && ExercisePhotoPanelBounds.illustrationFirstPose(in: image) != nil)
            } else if let illustrationFallbackAsset, let pixels = UIImage(named: illustrationFallbackAsset)?.cgImage {
                hasPosePair = ExercisePhotoPanelBounds.illustrationFirstPose(in: pixels, reviewedPair: true) != nil
            } else {
                hasPosePair = false
            }
        }
    }
}

struct ExerciseRemoteImage: View {
    @StateObject private var loader = ExerciseRemoteImageLoader()
    let urls: [URL]
    let animated: Bool
    let normalizedCropRect: CGRect?

    init(url: URL?, animated: Bool, normalizedCropRect: CGRect? = nil) {
        urls = url.map { [$0] } ?? []
        self.animated = animated
        self.normalizedCropRect = normalizedCropRect
    }

    init(urls: [URL], animated: Bool, normalizedCropRect: CGRect? = nil) {
        self.urls = urls
        self.animated = animated
        self.normalizedCropRect = normalizedCropRect
    }

    var body: some View {
        ZStack {
            Color.fwbSurface
            if let image = loader.image {
                ExerciseUIImageView(
                    image: image,
                    normalizedCropRect: normalizedCropRect
                )
            } else if loader.isLoading {
                ProgressView().tint(Color.fwbLime)
            } else {
                Image(systemName: "figure.strengthtraining.traditional")
                    .font(FWBFont.sized(24))
                    .foregroundStyle(Color.fwbMuted)
            }
        }
        .clipped()
        .task(id: cacheIdentity) { await loader.load(urls: urls, animated: animated) }
    }

    private var cacheIdentity: String {
        "\(animated)|\(urls.map(\.absoluteString).joined(separator: "|"))"
    }
}

private struct ExerciseUIImageView: UIViewRepresentable {
    let image: UIImage
    let normalizedCropRect: CGRect?
    var contentMode: UIView.ContentMode = .scaleAspectFit

    func makeUIView(context: Context) -> UIImageView {
        let imageView = UIImageView()
        imageView.contentMode = contentMode
        imageView.clipsToBounds = true
        return imageView
    }

    func updateUIView(_ imageView: UIImageView, context: Context) {
        imageView.contentMode = contentMode
        let displayedImage = croppedImage ?? image
        imageView.image = displayedImage
        if displayedImage.images != nil { imageView.startAnimating() } else { imageView.stopAnimating() }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIImageView, context: Context) -> CGSize? {
        guard let width = proposal.width, let height = proposal.height else { return nil }
        return CGSize(width: width, height: height)
    }

    private var croppedImage: UIImage? {
        guard let normalizedCropRect,
              normalizedCropRect.width > 0,
              normalizedCropRect.height > 0,
              image.images == nil,
              let cgImage = image.cgImage else { return nil }
        let imageWidth = CGFloat(cgImage.width)
        let imageHeight = CGFloat(cgImage.height)
        let cropRect = CGRect(
            x: imageWidth * normalizedCropRect.minX,
            y: imageHeight * normalizedCropRect.minY,
            width: imageWidth * normalizedCropRect.width,
            height: imageHeight * normalizedCropRect.height
        ).integral.intersection(CGRect(x: 0, y: 0, width: imageWidth, height: imageHeight))
        guard cropRect.width > 0, cropRect.height > 0 else { return nil }
        guard let cropped = cgImage.cropping(to: cropRect) else { return nil }
        return UIImage(cgImage: cropped, scale: image.scale, orientation: image.imageOrientation)
    }
}

struct ExerciseMediaViewer: View {
    @Environment(\.dismiss) private var dismiss
    let request: ExerciseMediaViewerRequest

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if request.media.hasVisual {
                        ExerciseGuideArtwork(media: request.media)
                    }

                    Text(request.exerciseName.fwbTitleCased)
                        .font(FWBFont.title3.weight(.bold))
                        .foregroundStyle(Color.fwbWarmWhite)
                    if request.media.hasVisual {
                        Text(request.media.hasAnatomyArtwork ? "START / END · MUSCLES WORKED" : "START / END FORM REFERENCE")
                            .font(FWBFont.caption.weight(.semibold))
                            .tracking(0.5)
                            .foregroundStyle(Color.fwbMuted)
                    }

                    if !metadata.isEmpty {
                        Text(metadata)
                            .font(FWBFont.subheadline.weight(.semibold))
                            .foregroundStyle(Color.fwbMuted)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("HOW TO PERFORM")
                            .font(FWBFont.caption.weight(.bold))
                            .tracking(0.5)
                            .foregroundStyle(Color.fwbMuted)
                        Text(displayInstructions)
                            .font(FWBFont.body)
                            .foregroundStyle(Color.fwbWarmWhite)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(Color.fwbCard, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.fwbLine, lineWidth: 1) }

                    if let demoURL = request.media.fallbackDemoURL {
                        ExerciseVideoButton(exerciseName: request.exerciseName, url: demoURL) {
                            Label("Watch exercise video", systemImage: "play.rectangle.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(FWBSecondaryButtonStyle())
                        .accessibilityLabel("Watch \(request.exerciseName) exercise video")
                    }
                }
                .padding(16)
            }
            .background(Color.fwbBackground.ignoresSafeArea())
            .fwbInlinePageTitle(Text("Exercise guide"))
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
        }
    }

    private var metadata: String {
        [request.media.primaryMuscle, request.media.equipment]
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    private var displayInstructions: String {
        let instructions = request.media.instructions.trimmingCharacters(in: .whitespacesAndNewlines)
        return instructions.isEmpty
            ? (request.media.hasVisual ? "Use the start and end positions shown above as your form reference." : "Instructions are not available for this exercise yet.")
            : instructions
    }
}

struct ExerciseGuideArtwork: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var clip: ExerciseMotionClip?
    @State private var startedAt: Date?
    @State private var elapsed: TimeInterval = 0
    @State private var isLoading = false
    @State private var loadFailed = false

    let media: ExerciseMedia

    private var motionAction: String { startedAt == nil ? "Play motion" : "Pause motion" }
    private var motionIcon: String { startedAt == nil ? "play.fill" : "pause.fill" }

    var body: some View {
        guideArtwork
        .task(id: isLoading) {
            guard isLoading, let url = media.motionURL else { return }
            let loaded = await ExerciseMotionClip.load(from: url)
            guard !Task.isCancelled, isLoading else { return }
            clip = loaded
            isLoading = false
            loadFailed = loaded == nil
            if loaded != nil && scenePhase == .active { startedAt = Date() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { stopPlayback() }
        }
        .onChange(of: reduceMotion) { _, enabled in
            if enabled { stopPlayback() }
        }
        .onDisappear { stopPlayback() }
    }

    private var guideArtwork: some View {
        VStack(spacing: 8) {
            artwork
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay { RoundedRectangle(cornerRadius: 14).stroke(Color.fwbLine) }
                .accessibilityHidden(true)

            if media.motionURL != nil {
                Button(action: togglePlayback) {
                    if isLoading {
                        ProgressView()
                            .accessibilityLabel("Loading exercise motion")
                    } else {
                        Label(motionAction, systemImage: motionIcon)
                            .frame(maxWidth: .infinity)
                    }
                }
                .buttonStyle(FWBSecondaryButtonStyle())
                .disabled(isLoading)
                .accessibilityIdentifier("exercise.motion.toggle")

                if loadFailed {
                    Text("Motion couldn’t load. The still guide is available above.")
                        .font(FWBFont.caption)
                        .foregroundStyle(Color.fwbMuted)
                }
            }
        }
    }

    @ViewBuilder
    private var artwork: some View {
        if let clip {
            TimelineView(.animation(minimumInterval: 0.05, paused: startedAt == nil)) { context in
                let playbackTime = elapsed + (startedAt.map { context.date.timeIntervalSince($0) } ?? 0)
                let image = clip.frames[clip.frameIndex(at: playbackTime)]
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: 340)
                    .frame(maxWidth: .infinity)
                    .background(Color.fwbSurface)
            }
        } else {
            ExercisePrimaryArtwork(media: media, prefersFullSizePhoto: true)
        }
    }

    private func togglePlayback() {
        if startedAt != nil {
            pause()
        } else if clip != nil {
            startedAt = Date()
        } else {
            loadFailed = false
            isLoading = true
        }
    }

    private func stopPlayback() {
        pause()
        isLoading = false
    }

    private func pause() {
        if let startedAt {
            elapsed += max(0, Date().timeIntervalSince(startedAt))
            self.startedAt = nil
        }
    }
}

private struct WorkoutExerciseLogCard: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let exercise: Exercise
    let groupedSummary: Bool
    let exerciseLabel: String
    @Binding var drafts: [WorkoutSetDraft]
    @FocusState.Binding var focusedField: WorkoutLogFocus?
    let entryStyle: WorkoutEntryStyle
    let preferredEffortScale: WorkoutEffortScale
    let demoURL: URL?
    let previousSets: [Int: PreviousWorkoutResult]
    let historySessions: [WorkoutHistorySession]
    let personalBestWeight: Double?
    let isPreviousHistoryLoading: Bool
    let editableName: Binding<String>?
    let suggestions: [String]
    let suggestionMuscleLabels: [String: String]
    let approvedExercises: [ApprovedExercise]
    let substitutedFromName: String?
    let copySource: WorkoutExerciseCopySource?
    let isCopyHistoryLoading: Bool
    let copiedDraftIDs: Set<UUID>
    let guidedRoundText: String?
    let isGuidedCurrent: Bool
    let isNavigationTarget: Bool
    let isSavingProgress: Bool
    let didSaveProgress: Bool
    let saveProgressDisabled: Bool
    let onAddSet: () -> Void
    let onDeleteSet: (UUID) -> Void
    let onCopyLastWorkout: (WorkoutExerciseCopySource) -> Void
    let onCopyPreviousSet: (UUID) -> Void
    let onDraftEdited: (UUID) -> Void
    let onSetCompletionChanged: (WorkoutSetDraft, Bool) -> Void
    let onInsertWarmUps: ([WarmUpSetPlan]) -> Void
    let onSetTypeChanged: (UUID, WorkoutSetType) -> Void
    let onSetLabelChanged: (UUID, String) -> Void
    let onExerciseNameSuggestionSelected: () -> Void
    let onSubstituteExercise: () -> Void
    let onRevertSubstitution: () -> Void
    let onDeleteExercise: () -> Void
    let onSaveProgress: () -> Void
    let onSendFormCheck: () -> Void
    let allowsClientActions: Bool

    @State private var isExpanded: Bool
    @State private var areInstructionsExpanded = false
    @State private var pendingCopyRequest: WorkoutCopyRequest?
    @State private var calculatorRequest: WorkoutCalculatorKind?
    @State private var isHistoryPresented = false

    init(
        exercise: Exercise,
        groupedSummary: Bool,
        exerciseLabel: String,
        drafts: Binding<[WorkoutSetDraft]>,
        focusedField: FocusState<WorkoutLogFocus?>.Binding,
        entryStyle: WorkoutEntryStyle,
        preferredEffortScale: WorkoutEffortScale,
        demoURL: URL?,
        previousSets: [Int: PreviousWorkoutResult],
        historySessions: [WorkoutHistorySession],
        personalBestWeight: Double?,
        isPreviousHistoryLoading: Bool,
        editableName: Binding<String>?,
        suggestions: [String],
        suggestionMuscleLabels: [String: String],
        approvedExercises: [ApprovedExercise],
        substitutedFromName: String?,
        copySource: WorkoutExerciseCopySource?,
        isCopyHistoryLoading: Bool,
        copiedDraftIDs: Set<UUID>,
        initiallyExpanded: Bool,
        guidedRoundText: String?,
        isGuidedCurrent: Bool,
        isNavigationTarget: Bool,
        isSavingProgress: Bool,
        didSaveProgress: Bool,
        saveProgressDisabled: Bool,
        onAddSet: @escaping () -> Void,
        onDeleteSet: @escaping (UUID) -> Void,
        onCopyLastWorkout: @escaping (WorkoutExerciseCopySource) -> Void,
        onCopyPreviousSet: @escaping (UUID) -> Void,
        onDraftEdited: @escaping (UUID) -> Void,
        onSetCompletionChanged: @escaping (WorkoutSetDraft, Bool) -> Void,
        onInsertWarmUps: @escaping ([WarmUpSetPlan]) -> Void,
        onSetTypeChanged: @escaping (UUID, WorkoutSetType) -> Void,
        onSetLabelChanged: @escaping (UUID, String) -> Void,
        onExerciseNameSuggestionSelected: @escaping () -> Void,
        onSubstituteExercise: @escaping () -> Void,
        onRevertSubstitution: @escaping () -> Void,
        onDeleteExercise: @escaping () -> Void,
        onSaveProgress: @escaping () -> Void,
        onSendFormCheck: @escaping () -> Void,
        allowsClientActions: Bool = true
    ) {
        self.exercise = exercise
        self.groupedSummary = groupedSummary
        self.exerciseLabel = exerciseLabel
        _drafts = drafts
        _focusedField = focusedField
        self.entryStyle = entryStyle
        self.preferredEffortScale = preferredEffortScale
        self.demoURL = demoURL
        self.previousSets = previousSets
        self.historySessions = historySessions
        self.personalBestWeight = personalBestWeight
        self.isPreviousHistoryLoading = isPreviousHistoryLoading
        self.editableName = editableName
        self.suggestions = suggestions
        self.suggestionMuscleLabels = suggestionMuscleLabels
        self.approvedExercises = approvedExercises
        self.substitutedFromName = substitutedFromName
        self.copySource = copySource
        self.isCopyHistoryLoading = isCopyHistoryLoading
        self.copiedDraftIDs = copiedDraftIDs
        self.guidedRoundText = guidedRoundText
        self.isGuidedCurrent = isGuidedCurrent
        self.isNavigationTarget = isNavigationTarget
        self.isSavingProgress = isSavingProgress
        self.didSaveProgress = didSaveProgress
        self.saveProgressDisabled = saveProgressDisabled
        self.onAddSet = onAddSet
        self.onDeleteSet = onDeleteSet
        self.onCopyLastWorkout = onCopyLastWorkout
        self.onCopyPreviousSet = onCopyPreviousSet
        self.onDraftEdited = onDraftEdited
        self.onSetCompletionChanged = onSetCompletionChanged
        self.onInsertWarmUps = onInsertWarmUps
        self.onSetTypeChanged = onSetTypeChanged
        self.onSetLabelChanged = onSetLabelChanged
        self.onExerciseNameSuggestionSelected = onExerciseNameSuggestionSelected
        self.onSubstituteExercise = onSubstituteExercise
        self.onRevertSubstitution = onRevertSubstitution
        self.onDeleteExercise = onDeleteExercise
        self.onSaveProgress = onSaveProgress
        self.onSendFormCheck = onSendFormCheck
        self.allowsClientActions = allowsClientActions
        _isExpanded = State(initialValue: initiallyExpanded)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if groupedSummary {
                ExerciseMuscleThumbnail(
                    name: exercise.name,
                    approvedExercises: approvedExercises,
                    fallbackSystemName: "figure.strengthtraining.traditional",
                    width: nil,
                    height: 164
                )
                .frame(maxWidth: .infinity)
            }
            HStack(alignment: .top, spacing: 8) {
                Button {
                    withAnimation(.easeOut(duration: 0.18)) {
                        isExpanded.toggle()
                    }
                } label: {
                    HStack(alignment: .top, spacing: 9) {
                        if groupedSummary {
                            Text(exerciseLabel)
                                .font(FWBFont.sized(12).weight(.semibold))
                                .foregroundStyle(Color.fwbWarmWhite)
                                .frame(width: 28, height: 28)
                                .background(Color.fwbCard, in: RoundedRectangle(cornerRadius: 8))
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            if !groupedSummary && !exercise.code.isEmpty {
                                Text(exercise.code.uppercased())
                                    .font(FWBFont.footnote.bold())
                                    .tracking(0.8)
                                    .foregroundStyle(Color.fwbLime)
                            }
                            Text(exercise.name.isEmpty ? "Exercise" : exercise.name.fwbTitleCased)
                                .font(FWBFont.sized(17).weight(.semibold))
                                .foregroundStyle(Color.fwbWarmWhite)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                            if !exercise.prescription.isEmpty {
                                Text(exercise.prescription)
                                    .font(FWBFont.footnote)
                                    .foregroundStyle(Color.fwbMuted)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Text("\(completedSetCount) / \(workingDrafts.count) working sets completed")
                                .font(FWBFont.footnote.weight(.semibold))
                                .foregroundStyle(Color.fwbLime)
                                .fixedSize(horizontal: false, vertical: true)

                        }

                        Spacer()

                        Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                            .font(FWBFont.footnote.bold())
                            .foregroundStyle(Color.fwbMuted)
                            .padding(.top, 8)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(exercise.name), \(isExpanded ? "collapse" : "expand")")

                if let url = demoURL {
                    ExerciseVideoButton(exerciseName: exercise.name, url: url) {
                        Image(systemName: "play.rectangle")
                            .font(FWBFont.sized(16).weight(.semibold))
                            .foregroundStyle(Color.fwbLime)
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Watch \(exercise.name) demo")
                }

                Menu {
                    Button { isHistoryPresented = true } label: {
                        Label("Exercise history", systemImage: "clock.arrow.circlepath")
                    }
                    .accessibilityIdentifier("workout.exerciseHistory.\(accessibilityExerciseID)")
                    Button(action: onSubstituteExercise) {
                        Label("Substitute Exercise", systemImage: "arrow.left.arrow.right")
                    }
                    .accessibilityIdentifier("workout.substituteExercise.\(accessibilityExerciseID)")

                    if substitutedFromName != nil {
                        Button(action: onRevertSubstitution) {
                            Label("Restore Original Exercise", systemImage: "arrow.uturn.backward")
                        }
                        .accessibilityIdentifier("workout.revertSubstitution.\(accessibilityExerciseID)")
                    }

                    if allowsClientActions {
                        Button(action: onSendFormCheck) {
                            Label("Send form check", systemImage: "video.badge.plus")
                        }
                        .accessibilityIdentifier("formCheck.open.\(accessibilityExerciseID)")
                    }
                    if entryStyle == .strength && exercise.supportsBarbellCalculators {
                        Button { calculatorRequest = .plates } label: {
                            Label("Plate calculator", systemImage: "circle.grid.cross")
                        }
                        .accessibilityIdentifier("workout.plateCalculator.\(accessibilityExerciseID)")
                        Button { calculatorRequest = .warmUp } label: {
                            Label("Warm-up sets", systemImage: "flame")
                        }
                        .accessibilityIdentifier("workout.warmUpCalculator.\(accessibilityExerciseID)")
                        Button { calculatorRequest = .oneRepMax } label: {
                            Label("1RM calculator", systemImage: "gauge.with.dots.needle.67percent")
                        }
                        .accessibilityIdentifier("workout.oneRepMaxCalculator.\(accessibilityExerciseID)")
                    }
                    Button(action: onSaveProgress) {
                        Label(didSaveProgress ? "Progress saved" : "Save progress", systemImage: "tray.and.arrow.down")
                    }
                    .disabled(saveProgressDisabled || !hasExerciseEntry)
                    Button(role: .destructive, action: onDeleteExercise) {
                        Label("Remove Exercise", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(FWBFont.headline)
                        .foregroundStyle(Color.fwbWarmWhite)
                        .frame(width: 44, height: 44)
                        .background(Color.fwbSurface, in: RoundedRectangle(cornerRadius: FWBLayout.controlRadius, style: .continuous))
                }
                .accessibilityLabel("Exercise options")
                .accessibilityIdentifier("workout.exerciseOptions.\(exercise.id)")
            }

            if let substitutedFromName {
                WorkoutSubstitutionBanner(
                    originalName: substitutedFromName,
                    onRevert: onRevertSubstitution,
                    accessibilityExerciseID: accessibilityExerciseID
                )
            }

            if isExpanded {
                if let editableName {
                    ExerciseNameAutocompleteField(
                        text: editableName,
                        suggestions: suggestions,
                        suggestionMuscleLabels: suggestionMuscleLabels,
                        approvedExercises: approvedExercises,
                        onSuggestionSelected: onExerciseNameSuggestionSelected,
                        accessibilityIdentifier: "customWorkout.exercise.\(exercise.code)"
                    )
                }

                HStack(spacing: 6) {
                    Button {
                        withAnimation(.easeOut(duration: 0.18)) { areInstructionsExpanded.toggle() }
                    } label: {
                        Label("Instructions", systemImage: "info.circle")
                    }
                    .buttonStyle(LoggerCompactButtonStyle())
                    .accessibilityIdentifier("exercise.instructions.\(exercise.id)")
                    Spacer(minLength: 0)
                    Button { isHistoryPresented = true } label: {
                        Label("History", systemImage: "clock.arrow.circlepath")
                    }
                    .buttonStyle(LoggerCompactButtonStyle(electricBlue: true))
                    .accessibilityIdentifier("workout.exerciseHistoryShortcut.\(accessibilityExerciseID)")
                    copyLastWorkoutControl
                }

                if areInstructionsExpanded {
                    VStack(alignment: .leading, spacing: 7) {
                        ForEach(Array(exercise.instructionSteps.prefix(5).enumerated()), id: \.offset) { index, step in
                            Text("\(index + 1). \(step)")
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if !exercise.rest.isEmpty {
                            Text("Rest: \(exercise.rest)")
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .font(FWBFont.sized(12))
                    .foregroundStyle(Color.fwbMuted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                if !groupedSummary {
                let matchingDrafts = exerciseDrafts
                VStack(spacing: 6) {
                    LoggerTableHeadings(entryStyle: entryStyle)

                    ForEach(matchingDrafts) { draft in
                        WorkoutSetLogRow(
                            draft: binding(for: draft),
                            focusedField: $focusedField,
                            entryStyle: entryStyle,
                            preferredEffortScale: preferredEffortScale,
                            recommendedRepsPlaceholder: WorkoutProgressionIntegration.recommendedRepsPlaceholder(
                                for: exercise,
                                drafts: exerciseDrafts,
                                setNumber: draft.setNumber
                            ),
                            personalBestWeight: personalBestWeight,
                            previousResult: previousSets[draft.setNumber],
                            isPreviousHistoryLoading: isPreviousHistoryLoading,
                            canCopyPreviousSet: previousDraft(for: draft)?.containsEntry == true,
                            wasCopied: copiedDraftIDs.contains(draft.id),
                            onCompletionChanged: { isCompleted in
                                onSetCompletionChanged(draft, isCompleted)
                            },
                            onSetTypeChanged: { setType in
                                onSetTypeChanged(draft.id, setType)
                            },
                            onSetLabelChanged: { label in
                                onSetLabelChanged(draft.id, label)
                            },
                            onCopyPreviousSet: { requestCopyPreviousSet(draft) },
                            onDelete: { onDeleteSet(draft.id) }
                        )
                    }
                }

                if matchingDrafts.isEmpty {
                    Text("No sets yet. Add one when you’re ready.")
                        .font(FWBFont.footnote)
                        .foregroundStyle(Color.fwbMuted)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 14)
                }

                HStack(spacing: 10) {
                    Button(action: onAddSet) {
                        Label("Add set", systemImage: "plus")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(WorkoutSetActionButtonStyle(color: Color.blue))
                    .accessibilityIdentifier("workout.addSet.\(exercise.id)")

                    Button(role: .destructive) {
                        guard let lastDraft = matchingDrafts.last else { return }
                        onDeleteSet(lastDraft.id)
                    } label: {
                        Text("Delete set")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(WorkoutSetActionButtonStyle(color: Color.fwbRed))
                    .disabled(matchingDrafts.isEmpty)
                    .accessibilityIdentifier("workout.deleteLastSet.\(exercise.id)")
                }

                HStack(spacing: 6) {
                    Text(entryStyle == .mobility ? "\(formatted(totalTime)) sec · \(formatted(totalReps)) rounds" : "\(formatted(volume)) lb volume · \(formatted(totalReps)) reps")
                        .font(FWBFont.sized(11).weight(.medium))
                        .foregroundStyle(Color.fwbMuted)
                    Spacer(minLength: 4)
                    Button(action: onSaveProgress) {
                        Label(isSavingProgress ? "Saving…" : didSaveProgress ? "Saved" : "Save", systemImage: didSaveProgress ? "checkmark" : "tray.and.arrow.down")
                    }
                    .buttonStyle(LoggerCompactButtonStyle())
                    .disabled(saveProgressDisabled || !hasExerciseEntry)
                    .accessibilityIdentifier("workout.saveProgress.\(exercise.id)")
                }
                }

            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(groupedSummary ? 8 : 12)
        .background(groupedSummary ? Color.fwbSurface : Color.fwbCard, in: RoundedRectangle(cornerRadius: groupedSummary ? 12 : 20))
        .overlay { RoundedRectangle(cornerRadius: groupedSummary ? 12 : 20).stroke(Color.fwbLine, lineWidth: 1) }
        .overlay {
            if isGuidedCurrent && !groupedSummary {
                RoundedRectangle(cornerRadius: FWBLayout.controlRadius, style: .continuous).stroke(Color.fwbLime, lineWidth: 2)
            }
        }
        .onAppear {
            if isExerciseComplete { isExpanded = false }
        }
        .onChange(of: isExerciseComplete) { _, isComplete in
            withAnimation(.easeOut(duration: 0.18)) {
                isExpanded = !isComplete
            }
        }
        .onChange(of: isGuidedCurrent) { isCurrent in
            guard isCurrent, !groupedSummary else { return }
            withAnimation(.easeOut(duration: 0.18)) {
                isExpanded = true
            }
        }
        .onChange(of: isNavigationTarget) { _, isTarget in
            guard isTarget else { return }
            withAnimation(.easeOut(duration: 0.18)) {
                isExpanded = true
            }
        }
        .confirmationDialog(
            copyDialogTitle,
            isPresented: Binding(
                get: { pendingCopyRequest != nil },
                set: { if !$0 { pendingCopyRequest = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(copyDialogActionTitle) { performPendingCopy() }
            Button("Cancel", role: .cancel) { pendingCopyRequest = nil }
        } message: {
            Text(copyDialogMessage)
        }
        .sheet(item: $calculatorRequest) { kind in
            WorkoutCalculatorSheet(
                kind: kind,
                exerciseName: exercise.name,
                suggestedWorkingWeight: suggestedWorkingWeight,
                suggestedReps: suggestedReps,
                recommendedRepRange: WorkoutProgressionIntegration.recommendedRepRange(
                    for: exercise,
                    drafts: exerciseDrafts
                ),
                onUseRecommendedWeight: { weight, _ in
                    applyRecommendedWeight(weight)
                },
                onInsertWarmUps: onInsertWarmUps
            )
        }
        .sheet(isPresented: $isHistoryPresented) {
            NavigationStack {
                WorkoutExerciseHistoryScreen(exerciseName: exercise.name, sessions: historySessions,
                    exerciseIdentity: ExerciseHistoryIdentity(approvedExercises: approvedExercises))
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Done") { isHistoryPresented = false }
                        }
                    }
            }
        }
    }

    private var copyLastWorkoutControl: some View {
        Button { requestCopyLastWorkout() } label: {
            Label("Copy last", systemImage: "doc.on.doc")
        }
        .buttonStyle(LoggerCompactButtonStyle(accented: copySource != nil))
        .disabled(copySource == nil)
        .accessibilityLabel("Copy last workout")
        .accessibilityHint(copySource == nil ? copySourceDetail : "Copies saved values into editable, incomplete sets")
        .accessibilityIdentifier("workout.copyLastWorkout.\(accessibilityExerciseID)")
    }

    private var copySourceDetail: String {
        if isCopyHistoryLoading { return "Checking saved workout history…" }
        guard let copySource else { return "No earlier saved result for this exercise" }
        let count = copySource.records.count
        let setLabel = count == 1 ? "1 SET" : "\(count) SETS"
        let gymLabel = copySource.gymName ?? "GYM NOT RECORDED"
        return "FROM \(Self.copySourceDate(copySource.entryDate).uppercased()) · \(gymLabel.uppercased()) · \(setLabel)"
    }

    private var copyDialogTitle: String {
        switch pendingCopyRequest {
        case .lastWorkout: "Replace entered set values?"
        case .previousSet(_, let setNumber): "Replace Set \(setNumber)?"
        case nil: "Copy values?"
        }
    }

    private var copyDialogActionTitle: String {
        switch pendingCopyRequest {
        case .lastWorkout: "Copy Last Workout"
        case .previousSet: "Copy Previous Set"
        case nil: "Copy"
        }
    }

    private var copyDialogMessage: String {
        switch pendingCopyRequest {
        case .lastWorkout:
            "Saved set type, load, reps, time, effort, and notes replace matching entered sets. Copied sets stay editable and incomplete."
        case .previousSet(_, let setNumber):
            "Set \(setNumber) will use the previous set’s values and remain editable and incomplete."
        case nil:
            "Copied values remain editable."
        }
    }

    private func requestCopyLastWorkout() {
        guard let copySource else { return }
        if exerciseDrafts.contains(where: \.containsEntry) {
            pendingCopyRequest = .lastWorkout
        } else {
            onCopyLastWorkout(copySource)
        }
    }

    private func requestCopyPreviousSet(_ draft: WorkoutSetDraft) {
        guard previousDraft(for: draft)?.containsEntry == true else { return }
        if draft.containsEntry {
            pendingCopyRequest = .previousSet(draft.id, draft.setNumber)
        } else {
            onCopyPreviousSet(draft.id)
        }
    }

    private func performPendingCopy() {
        defer { pendingCopyRequest = nil }
        switch pendingCopyRequest {
        case .lastWorkout:
            if let copySource { onCopyLastWorkout(copySource) }
        case .previousSet(let id, _):
            onCopyPreviousSet(id)
        case nil:
            break
        }
    }

    private func previousDraft(for draft: WorkoutSetDraft) -> WorkoutSetDraft? {
        guard let offset = exerciseDrafts.firstIndex(where: { $0.id == draft.id }), offset > 0 else { return nil }
        return exerciseDrafts[offset - 1]
    }

    private static func copySourceDate(_ entryDate: String) -> String {
        let parser = DateFormatter()
        parser.calendar = Calendar(identifier: .gregorian)
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.dateFormat = "yyyy-MM-dd"
        guard let date = parser.date(from: entryDate) else { return entryDate }
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("MMM d")
        return formatter.string(from: date)
    }

    @ViewBuilder
    private var calculatorTools: some View {
        let buttons = Group {
            Button {
                calculatorRequest = .plates
            } label: {
                Label("PLATES", systemImage: "circle.grid.cross")
            }
            .buttonStyle(FWBSecondaryButtonStyle())
            .accessibilityLabel("Open plate calculator for \(exercise.name)")
            .accessibilityIdentifier("workout.plateCalculator.\(accessibilityExerciseID)")

            Button {
                calculatorRequest = .warmUp
            } label: {
                Label("WARM-UP", systemImage: "flame")
            }
            .buttonStyle(FWBSecondaryButtonStyle())
            .accessibilityLabel("Generate warm-up sets for \(exercise.name)")
            .accessibilityIdentifier("workout.warmUpCalculator.\(accessibilityExerciseID)")

            Button {
                calculatorRequest = .oneRepMax
            } label: {
                Label("1RM", systemImage: "gauge.with.dots.needle.67percent")
            }
            .buttonStyle(FWBSecondaryButtonStyle())
            .accessibilityLabel("Estimate one rep max for \(exercise.name)")
            .accessibilityIdentifier("workout.oneRepMaxCalculator.\(accessibilityExerciseID)")
        }

        if dynamicTypeSize.isAccessibilitySize {
            VStack(spacing: 10) { buttons }
        } else {
            HStack(spacing: 10) { buttons }
        }
    }

    private var exerciseDrafts: [WorkoutSetDraft] {
        drafts
            .filter { $0.exerciseCode == exercise.code && $0.exerciseName == exercise.name }
            .sorted { left, right in
                if left.isWarmUp != right.isWarmUp { return left.isWarmUp }
                if left.isWarmUp { return left.setNumber < right.setNumber }
                return left.setNumber < right.setNumber
            }
    }

    private var workingDrafts: [WorkoutSetDraft] {
        exerciseDrafts.filter { !$0.isWarmUp }
    }

    private var suggestedWorkingWeight: Double {
        workingDrafts.map(\.weightValue).filter { $0 > 0 }.max() ?? 0
    }

    private var suggestedReps: Int {
        guard let source = workingDrafts
            .filter({ $0.weightValue > 0 && $0.repsValue > 0 })
            .max(by: { $0.weightValue < $1.weightValue }) else { return 0 }
        return Int(source.repsValue.rounded())
    }

    private func applyRecommendedWeight(_ weight: Double) {
        let value = PlateCalculator.formatted(weight)
        for index in drafts.indices where drafts[index].exerciseCode == exercise.code
            && drafts[index].exerciseName == exercise.name
            && drafts[index].setType == .working
            && !drafts[index].isCompleted
            && drafts[index].weight.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            drafts[index].weight = value
            onDraftEdited(drafts[index].id)
        }
    }

    private var metricColumns: [GridItem] {
        Array(
            repeating: GridItem(.flexible(), spacing: 12),
            count: dynamicTypeSize.isAccessibilitySize ? 1 : 3
        )
    }

    private var accessibilityExerciseID: String {
        let source = exercise.code.isEmpty ? exercise.name : exercise.code
        return source
            .lowercased()
            .replacingOccurrences(of: " ", with: "-")
    }

    private var volume: Double {
        workingDrafts.reduce(0) { $0 + $1.volume }
    }

    private var totalTime: Double {
        workingDrafts.reduce(0) { $0 + $1.weightValue }
    }

    private var totalTimedSeconds: Double {
        exerciseDrafts
            .filter { $0.setType == .timed }
            .reduce(0) { $0 + $1.durationValue }
    }

    private var completedSetCount: Int {
        workingDrafts.filter(\.isCompleted).count
    }

    private var isExerciseComplete: Bool {
        !workingDrafts.isEmpty && workingDrafts.allSatisfy(\.isCompleted)
    }

    private var hasExerciseEntry: Bool {
        exerciseDrafts.contains(where: \.containsEntry)
    }

    private var totalReps: Double {
        workingDrafts
            .filter { entryStyle == .mobility || $0.setType.countsTowardWorkingMetrics }
            .reduce(0) { $0 + $1.repsValue }
    }

    private var averageWeight: Double {
        let weightedSets = workingDrafts.filter {
            $0.weightValue > 0 && (entryStyle == .mobility || $0.setType.countsTowardWorkingMetrics)
        }
        guard !weightedSets.isEmpty else { return 0 }
        return weightedSets.reduce(0) { $0 + $1.weightValue } / Double(weightedSets.count)
    }

    private func formatted(_ value: Double) -> String {
        value.rounded() == value ? String(Int(value)) : String(format: "%.1f", value)
    }

    private func binding(for snapshot: WorkoutSetDraft) -> Binding<WorkoutSetDraft> {
        Binding(
            get: { drafts.first(where: { $0.id == snapshot.id }) ?? snapshot },
            set: { updated in
                guard let index = drafts.firstIndex(where: { $0.id == snapshot.id }) else { return }
                if drafts[index] != updated { onDraftEdited(snapshot.id) }
                drafts[index] = updated
            }
        )
    }
}

private struct ExerciseInstructionsDisclosure: View {
    let exercise: Exercise
    @Binding var isExpanded: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeOut(duration: 0.18)) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "figure.strengthtraining.traditional")
                        .font(FWBFont.subheadline.weight(.bold))
                    Text("EXERCISE INSTRUCTIONS")
                        .font(FWBFont.footnote.weight(.semibold))
                        .tracking(0.7)
                    Spacer()
                    Image(systemName: isExpanded ? "minus" : "plus")
                        .font(FWBFont.footnote.weight(.semibold))
                }
                .foregroundStyle(Color.fwbLime)
                .padding(12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(exercise.name) instructions, \(isExpanded ? "collapse" : "expand")")
            .accessibilityIdentifier("exercise.instructions.\(exercise.id)")

            if isExpanded {
                FWBRule(color: Color.fwbLine.opacity(0.7))

                VStack(alignment: .leading, spacing: 12) {
                    ForEach(Array(exercise.instructionSteps.prefix(5).enumerated()), id: \.offset) { index, step in
                        HStack(alignment: .top, spacing: 10) {
                            Text("\(index + 1)")
                                .font(FWBFont.footnote.weight(.semibold))
                                .foregroundStyle(Color.fwbBrandPrimaryInk)
                                .frame(width: 22, height: 22)
                                .background(Color.fwbAccentFill, in: RoundedRectangle(cornerRadius: FWBLayout.controlRadius, style: .continuous))

                            Text(step)
                                .font(FWBFont.footnote)
                                .foregroundStyle(Color.fwbWarmWhite)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    if !exercise.rest.isEmpty {
                        Label("Rest: \(exercise.rest)", systemImage: "timer")
                            .font(FWBFont.footnote.weight(.semibold))
                            .foregroundStyle(Color.fwbMuted)
                    }
                }
                .padding(12)
            }
        }
        .background(Color.fwbSurface, in: RoundedRectangle(cornerRadius: FWBLayout.controlRadius, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: FWBLayout.controlRadius, style: .continuous).stroke(Color.fwbLine, lineWidth: 1) }
    }
}

private struct WorkoutSubstitutionBanner: View {
    let originalName: String
    let onRevert: () -> Void
    let accessibilityExerciseID: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.left.arrow.right")
                .font(FWBFont.subheadline.weight(.semibold))
                .foregroundStyle(Color.fwbBrandPrimaryInk)
                .frame(width: 34, height: 34)
                .background(Color.fwbAccentFill, in: RoundedRectangle(cornerRadius: FWBLayout.controlRadius, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text("SUBSTITUTED")
                    .font(FWBFont.footnote.weight(.semibold))
                    .tracking(0.9)
                    .foregroundStyle(Color.fwbLime)
                Text("In place of \(originalName)")
                    .font(FWBFont.footnote.weight(.semibold))
                    .foregroundStyle(Color.fwbWarmWhite)
                    .lineLimit(2)
            }

            Spacer(minLength: 4)

            Button("RESTORE", action: onRevert)
                .font(FWBFont.footnote.weight(.semibold))
                .tracking(0.6)
                .foregroundStyle(Color.fwbLime)
                .padding(.horizontal, 10)
                .frame(minHeight: 34)
                .overlay { RoundedRectangle(cornerRadius: FWBLayout.controlRadius, style: .continuous).stroke(Color.fwbLime, lineWidth: 1) }
                .accessibilityLabel("Restore \(originalName)")
                .accessibilityIdentifier("workout.revertSubstitution.\(accessibilityExerciseID).banner")
        }
        .padding(12)
        .background(Color.fwbSurface, in: RoundedRectangle(cornerRadius: FWBLayout.controlRadius, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: FWBLayout.controlRadius, style: .continuous).stroke(Color.fwbLime.opacity(0.75), lineWidth: 1) }
        .accessibilityIdentifier("workout.substitutionBadge.\(accessibilityExerciseID)")
    }
}

private struct TableHeading: View {
    let text: String
    let width: CGFloat?

    var body: some View {
        Text(text)
            .font(FWBFont.footnote.bold())
            .tracking(0.7)
            .foregroundStyle(Color.fwbMuted)
            .lineLimit(1)
            .minimumScaleFactor(0.65)
            .frame(maxWidth: width == nil ? .infinity : nil)
            .frame(width: width, alignment: .center)
    }
}

private struct WorkoutSetActionButtonStyle: ButtonStyle {
    let color: Color

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(FWBFont.sized(12).weight(.semibold))

            .foregroundStyle(color)
            .frame(minHeight: 44)
            .background(Color.fwbCard.opacity(configuration.isPressed ? 0.72 : 1), in: RoundedRectangle(cornerRadius: FWBLayout.controlRadius, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: FWBLayout.controlRadius, style: .continuous).stroke(color.opacity(0.9), lineWidth: 1) }
            .opacity(configuration.isPressed ? 0.82 : 1)
    }
}

private struct WorkoutSetLogRow: View {
    @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion
    @Environment(\.clientMotionDisabled) private var clientMotionDisabled
    @Binding var draft: WorkoutSetDraft
    @FocusState.Binding var focusedField: WorkoutLogFocus?
    let entryStyle: WorkoutEntryStyle
    let preferredEffortScale: WorkoutEffortScale
    let recommendedRepsPlaceholder: String?
    let personalBestWeight: Double?
    let previousResult: PreviousWorkoutResult?
    let isPreviousHistoryLoading: Bool
    let canCopyPreviousSet: Bool
    let wasCopied: Bool
    var groupCode: String? = nil
    let onCompletionChanged: (Bool) -> Void
    let onSetTypeChanged: (WorkoutSetType) -> Void
    let onSetLabelChanged: (String) -> Void
    let onCopyPreviousSet: () -> Void
    let onDelete: () -> Void
    @State private var isNoteVisible = false
    @State private var completionSweepProgress: CGFloat = -0.5
    @State private var completionCheckScale: CGFloat = 1

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                if let groupCode {
                    Button { onCompletionChanged(!draft.isCompleted) } label: {
                        Text(groupCode)
                            .font(FWBFont.sized(14).weight(.semibold))
                            .foregroundStyle(draft.isCompleted ? Color.black : Color.fwbWarmWhite)
                            .frame(width: 40, height: 44)
                            .background(draft.isCompleted ? Color.fwbAccentFill : Color.fwbSurface, in: RoundedRectangle(cornerRadius: 9))
                    }
                    .buttonStyle(.plain)
                    .disabled(!draft.containsEntry)
                    .accessibilityLabel("\(draft.exerciseName), \(setAccessibilityName), \(draft.isCompleted ? "reopen" : "mark complete")")
                } else {
                    EditableSetLabelField(draft: $draft, focus: $focusedField, onCommit: onSetLabelChanged)
                        .frame(width: 40)
                }

                Text(previousCompactValue)
                    .font(FWBFont.sized(11).weight(.medium))
                    .foregroundStyle(previousResult == nil ? Color.fwbMuted : Color.fwbWarmWhite)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .frame(width: 72, height: 44)
                    .accessibilityLabel(previousResult == nil ? "No previous set" : "Previous set \(previousCompactValue)")
                    .accessibilityIdentifier("workout.previousSet.\(draft.id)")

                if entryStyle == .strength && draft.setType == .timed {
                    NumericLogField(
                        placeholder: "0", suffix: "sec", text: $draft.duration,
                        focus: $focusedField, focusValue: .duration(draft.id),
                        onSubmit: { focusedField = .weight(draft.id) }
                    )
                    NumericLogField(
                        placeholder: suggestedWeightPlaceholder, suffix: "lb", text: $draft.weight,
                        focus: $focusedField, focusValue: .weight(draft.id),
                        onSubmit: { focusedField = nil }
                    )
                } else {
                    NumericLogField(
                        placeholder: suggestedWeightPlaceholder, suffix: entryStyle.firstSuffix, text: $draft.weight,
                        focus: $focusedField, focusValue: .weight(draft.id),
                        onSubmit: { focusedField = .reps(draft.id) }
                    )
                    NumericLogField(
                        placeholder: draft.setType == .working ? (recommendedRepsPlaceholder ?? "0") : "0",
                        suffix: entryStyle.secondSuffix,
                        text: $draft.reps,
                        focus: $focusedField, focusValue: .reps(draft.id),
                        onSubmit: { focusedField = nil }
                    )
                }

                Button {
                    guard draft.containsEntry || draft.isCompleted else { return }
                    onCompletionChanged(!draft.isCompleted)
                } label: {
                    Image(systemName: "checkmark")
                        .font(FWBFont.sized(14).weight(.semibold))
                        .foregroundStyle(draft.isCompleted ? Color.black : Color.fwbMuted)
                        .scaleEffect(draft.isCompleted ? completionCheckScale : 1)
                        .frame(width: 44, height: 44)
                        .background(draft.isCompleted ? Color.fwbAccentFill : Color.fwbSurface, in: RoundedRectangle(cornerRadius: 9))
                        .overlay { RoundedRectangle(cornerRadius: 9).stroke(Color.fwbLine, lineWidth: 1) }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(setAccessibilityName), \(draft.isCompleted ? "reopen" : "mark complete")")
                .accessibilityHint("Touch and hold for note, copy, set type, and delete options")
                .accessibilityIdentifier("workout.completeSet.\(draft.id)")
                .contextMenu {
                    setActions
                }
                .accessibilityAction(named: "Add note") { isNoteVisible = true; focusedField = .note(draft.id) }
                .accessibilityAction(named: "Copy previous set") { if canCopyPreviousSet { onCopyPreviousSet() } }
                .accessibilityAction(named: "Delete set", onDelete)

            }

            if isNoteVisible || !draft.notes.isEmpty {
                TextField("Note for this set", text: $draft.notes, axis: .vertical)
                    .font(FWBFont.sized(12))
                    .foregroundStyle(Color.fwbWarmWhite)
                    .focused($focusedField, equals: .note(draft.id))
                    .padding(8)
                    .frame(minHeight: 40)
                    .background(Color.fwbSurface, in: RoundedRectangle(cornerRadius: 8))
                    .accessibilityLabel("Set note")
            }

            if let message = draft.effortValidationMessage {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(FWBFont.sized(11))
                    .foregroundStyle(Color.fwbRed)
                    .accessibilityIdentifier("workout.effortError.\(draft.id)")
            }
            if wasCopied {
                Label("Copied · tap a field to edit", systemImage: "pencil")
                    .font(FWBFont.sized(10).weight(.medium))
                    .foregroundStyle(Color.fwbLime)
                    .accessibilityIdentifier("workout.copiedSet.\(draft.id)")
            }
        }
        .padding(.vertical, 2)
        .overlay {
            GeometryReader { proxy in
                LinearGradient(
                    colors: [.clear, Color.fwbLime.opacity(0.24), .clear],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(width: proxy.size.width * 0.42)
                .offset(x: proxy.size.width * completionSweepProgress)
            }
            .allowsHitTesting(false)
            .clipped()
            .opacity(accessibilityReduceMotion || clientMotionDisabled ? 0 : 1)
        }
        .onChange(of: draft.isCompleted) { _, isCompleted in
            guard isCompleted, !accessibilityReduceMotion, !clientMotionDisabled else { return }
            completionSweepProgress = -0.5
            completionCheckScale = 0.82
            Task { @MainActor in
                await Task.yield()
                withAnimation(.easeOut(duration: 0.62)) { completionSweepProgress = 1.15 }
                withAnimation(.spring(response: 0.32, dampingFraction: 0.58)) { completionCheckScale = 1 }
            }
        }
    }

    @ViewBuilder
    private var setActions: some View {
        Button { isNoteVisible = true; focusedField = .note(draft.id) } label: {
            Label("Add note", systemImage: "note.text")
        }
        Button(action: onCopyPreviousSet) {
            Label("Copy previous set", systemImage: "doc.on.doc")
        }
        .disabled(!canCopyPreviousSet)
        Menu("Set type") {
            ForEach(WorkoutSetType.allCases, id: \.self) { type in
                Button(type.title) { onSetTypeChanged(type) }
            }
        }
        Button(role: .destructive, action: onDelete) { Label("Delete set", systemImage: "trash") }
    }

    private var setAccessibilityName: String {
        draft.isWarmUp ? "Warm-up set \(draft.warmUpOrdinal ?? 1)" : "Set \(draft.setNumber)"
    }

    private var suggestedWeightPlaceholder: String {
        WorkoutLogPlaceholder.weight(
            setType: draft.setType,
            personalBest: personalBestWeight,
            previous: previousResult?.firstValue
        )
    }

    private var previousCompactValue: String {
        guard let previousResult else { return isPreviousHistoryLoading ? "…" : "—" }
        let first = PlateCalculator.formatted(previousResult.firstValue)
        let second = previousResult.secondValue.map(PlateCalculator.formatted) ?? "—"
        return "\(first) × \(second)"
    }
}

enum WorkoutLogPlaceholder {
    static let recommendationColor = Color.fwbInk.opacity(0.10)

    static func isRecommendation(_ placeholder: String) -> Bool {
        !placeholder.isEmpty && placeholder != "0"
    }

    static func weight(setType: WorkoutSetType, personalBest: Double?, previous: Double?) -> String {
        let suggestion = setType == .warmUp ? previous : (personalBest ?? previous)
        guard let suggestion, suggestion.isFinite, suggestion > 0 else { return "0" }
        return PlateCalculator.formatted(suggestion)
    }
}

private struct EditableSetLabelField: View {
    @Binding var draft: WorkoutSetDraft
    @FocusState.Binding var focus: WorkoutLogFocus?
    let onCommit: (String) -> Void
    @State private var label: String

    init(
        draft: Binding<WorkoutSetDraft>,
        focus: FocusState<WorkoutLogFocus?>.Binding,
        onCommit: @escaping (String) -> Void
    ) {
        _draft = draft
        _focus = focus
        self.onCommit = onCommit
        _label = State(initialValue: Self.displayLabel(for: draft.wrappedValue))
    }

    var body: some View {
        TextField("SET", text: $label)
            .textInputAutocapitalization(.characters)
            .autocorrectionDisabled()
            .multilineTextAlignment(.center)
            .font(FWBFont.sized(14).weight(.semibold))
            .foregroundStyle(Color.fwbWarmWhite)
            .focused($focus, equals: .set(draft.id))
            .frame(height: 44)
            .background(Color.fwbCard, in: RoundedRectangle(cornerRadius: FWBLayout.controlRadius, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: FWBLayout.controlRadius, style: .continuous).stroke(Color.fwbLine, lineWidth: 1) }
            .submitLabel(.done)
            .onSubmit(commit)
            .onChange(of: label) { nextValue in
                let sanitized = Self.sanitized(nextValue)
                if sanitized != nextValue {
                    label = sanitized
                }
            }
            .onChange(of: focus) { nextFocus in
                if nextFocus != .set(draft.id) {
                    commit()
                }
            }
            .onChange(of: draft.setNumber) { _ in
                guard focus != .set(draft.id) else { return }
                label = Self.displayLabel(for: draft)
            }
            .accessibilityLabel("Set label")
            .accessibilityHint("Enter W for warm-up or a number for a working set")
            .accessibilityIdentifier("workout.setLabel.\(draft.id)")
    }

    private func commit() {
        guard !label.isEmpty else {
            label = Self.displayLabel(for: draft)
            return
        }
        onCommit(label)
    }

    private static func displayLabel(for draft: WorkoutSetDraft) -> String {
        guard draft.isWarmUp else { return String(draft.setNumber) }
        let ordinal = draft.warmUpOrdinal ?? 1
        return ordinal > 1 ? "W\(ordinal)" : "W"
    }

    private static func sanitized(_ value: String) -> String {
        let normalized = value.uppercased()
        if normalized.contains("W") {
            return "W" + String(normalized.filter(\.isNumber).prefix(2))
        }
        return String(normalized.filter(\.isNumber).prefix(2))
    }
}

private struct WorkoutEffortLogField: View {
    @Binding var draft: WorkoutSetDraft
    let preferredScale: WorkoutEffortScale
    @FocusState.Binding var focus: WorkoutLogFocus?

    private var displayedScale: WorkoutEffortScale {
        draft.effortScale ?? preferredScale
    }

    var body: some View {
        HStack(spacing: 6) {
            Text(displayedScale.title)
                .font(FWBFont.caption.weight(.semibold))
                .tracking(0.4)
                .foregroundStyle(Color.fwbLime)

            TextField(displayedScale.rangeLabel, text: $draft.effort)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .font(FWBFont.subheadline.weight(.bold))
                .foregroundStyle(Color.fwbWarmWhite)
                .focused($focus, equals: .effort(draft.id))
                .accessibilityLabel("Set \(draft.setNumber) \(displayedScale.title)")
                .accessibilityHint(displayedScale.explanation)
                .accessibilityIdentifier("workout.effort.\(draft.id)")
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity)
        .frame(minHeight: 42)
        .background(Color.fwbSurface)
        .onChange(of: draft.effort) { nextValue in
            let sanitized = sanitizedNumber(nextValue)
            if sanitized != nextValue {
                draft.effort = sanitized
            }

            if sanitized.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                draft.effortScale = nil
            } else if draft.effortScale == nil {
                draft.effortScale = preferredScale
            }
        }
    }

    private func sanitizedNumber(_ value: String) -> String {
        var result = ""
        var hasDecimalSeparator = false

        for character in value.replacingOccurrences(of: ",", with: ".") {
            if character.isNumber {
                result.append(character)
            } else if character == ".", !hasDecimalSeparator {
                hasDecimalSeparator = true
                result.append(character)
            }
        }

        return String(result.prefix(5))
    }
}

private struct PreviousSetContext: View {
    let record: WorkoutHistoryRecord

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Text("LAST")
                .font(FWBFont.caption2.weight(.semibold))
                .tracking(0.7)
                .foregroundStyle(Color.fwbLime)
            Text(summary)
                .font(FWBFont.caption.weight(.semibold))
                .foregroundStyle(Color.fwbMuted)
                .lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.fwbCard)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Previous set: \(summary)")
    }

    private var summary: String {
        var parts: [String] = []
        if record.weightUsed > 0 {
            parts.append("\(WorkoutEffortDisplay.number(record.weightUsed)) lb")
        }
        if let reps = record.reps, reps > 0 {
            parts.append("\(WorkoutEffortDisplay.number(reps)) reps")
        }
        if let effortLabel = record.effortLabel {
            parts.append(effortLabel)
        }
        return parts.isEmpty ? "No weight or reps recorded" : parts.joined(separator: " · ")
    }
}

private enum WorkoutEffortDisplay {
    static func number(_ value: Double) -> String {
        value.rounded() == value ? String(Int(value)) : String(format: "%g", value)
    }
}

private struct PreviousSetResultView: View {
    let result: PreviousWorkoutResult?
    let entryStyle: WorkoutEntryStyle
    let isLoading: Bool

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 7) {
                label
                value
                Spacer(minLength: 4)
                if let result {
                    Text(Self.date(result.entryDate))
                        .font(FWBFont.sized(10))
                        .foregroundStyle(Color.fwbMuted)
                }
            }

            VStack(alignment: .leading, spacing: 3) {
                label
                value
                if let result {
                    Text(Self.date(result.entryDate))
                        .font(FWBFont.sized(10))
                        .foregroundStyle(Color.fwbMuted)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.fwbSurface.opacity(0.72))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private var label: some View {
        Text("Last")
            .font(FWBFont.sized(10).weight(.semibold))

            .foregroundStyle(Color.fwbLime)
            .lineLimit(1)
    }

    private var value: some View {
        Text(valueText)
            .font(FWBFont.sized(10).weight(.medium))
            .foregroundStyle(result == nil ? Color.fwbMuted : Color.fwbWarmWhite)
            .lineLimit(1)
    }

    private var valueText: String {
        guard let result else {
            return isLoading ? "Checking history…" : "No previous set"
        }

        let first = Self.number(result.firstValue)
        let second = result.secondValue.map(Self.number) ?? "—"
        switch entryStyle {
        case .strength:
            if result.firstValue <= 0 {
                return "Bodyweight × \(second) reps"
            }
            return "\(first) lb × \(second) reps"
        case .mobility:
            return "\(result.firstValue > 0 ? first : "—") sec × \(second) rounds"
        }
    }

    private var accessibilityText: String {
        guard let result else {
            return isLoading ? "Checking previous workout history" : "No previous result for this set"
        }
        return "Previous result, \(valueText), \(Self.date(result.entryDate))"
    }

    private static func number(_ value: Double) -> String {
        value.rounded() == value ? String(Int(value)) : String(format: "%.1f", value)
    }

    private static func date(_ value: String) -> String {
        guard let date = databaseDate.date(from: value) else { return value }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }

    private static let databaseDate: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()
}

private struct SetTypeMenu: View {
    let selection: WorkoutSetType
    let setID: UUID
    let setNumber: Int
    let onSelect: (WorkoutSetType) -> Void
    let onSelectTimed: () -> Void

    var body: some View {
        Menu {
            ForEach(WorkoutSetType.allCases, id: \.self) { setType in
                Button {
                    onSelect(setType)
                    if setType == .timed {
                        onSelectTimed()
                    }
                } label: {
                    if selection == setType {
                        Label(setType.title, systemImage: "checkmark")
                    } else {
                        Label(setType.title, systemImage: setType.systemImage)
                    }
                }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: selection.systemImage)
                    .font(FWBFont.caption2.weight(.semibold))
                Text(selection.compactTitle)
                    .font(FWBFont.caption2.weight(.semibold))
                    .tracking(0.35)
            }
            .foregroundStyle(typeColor)
            .frame(width: 76)
            .frame(minHeight: 44)
            .background(typeColor.opacity(selection == .working ? 0.04 : 0.12))
        }
        .accessibilityLabel("Set \(setNumber) type")
        .accessibilityValue(selection.title)
        .accessibilityHint("Choose Warm-up, Working, Drop, Failure, or Timed")
        .accessibilityIdentifier("workout.setType.\(setID.uuidString)")
    }

    private var typeColor: Color {
        switch selection {
        case .working: return .fwbMuted
        case .warmUp: return .fwbSetWarmUpText
        case .drop: return .fwbSetDropText
        case .failure: return .fwbRed
        case .timed: return .fwbSetTimedText
        }
    }

}

private struct NumericLogField: View {
    let placeholder: String
    let suffix: String
    @Binding var text: String
    @FocusState.Binding var focus: WorkoutLogFocus?
    let focusValue: WorkoutLogFocus
    let onSubmit: () -> Void
    @FocusState private var isFocused: Bool

    init(
        placeholder: String,
        suffix: String,
        text: Binding<String>,
        focus: FocusState<WorkoutLogFocus?>.Binding,
        focusValue: WorkoutLogFocus,
        onSubmit: @escaping () -> Void = {}
    ) {
        self.placeholder = placeholder
        self.suffix = suffix
        _text = text
        _focus = focus
        self.focusValue = focusValue
        self.onSubmit = onSubmit
    }

    var body: some View {
        let isRecommendation = (suffix == "lb" || suffix == "reps") && WorkoutLogPlaceholder.isRecommendation(placeholder)
        let promptColor = isRecommendation ? WorkoutLogPlaceholder.recommendationColor : Color.fwbMuted
        TextField("", text: $text, prompt: Text(placeholder).foregroundStyle(promptColor))
            .keyboardType(.decimalPad)
            .multilineTextAlignment(.center)
            .font(FWBFont.sized(14).weight(.semibold))
            .foregroundStyle(Color.fwbWarmWhite)
            .focused($isFocused)
            .submitLabel(.next)
            .onSubmit(onSubmit)
            .padding(.horizontal, 5)
        .frame(maxWidth: .infinity)
        .frame(minHeight: 44)
        .background(Color.fwbCard, in: RoundedRectangle(cornerRadius: FWBLayout.controlRadius, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: FWBLayout.controlRadius, style: .continuous).stroke(Color.fwbLine, lineWidth: 1) }
        .accessibilityIdentifier(focusValue.accessibilityIdentifier)
        .accessibilityHint(isRecommendation && text.isEmpty ? "Suggested: \(placeholder) \(suffix)" : suffix)
        .onAppear {
            isFocused = focus == focusValue
        }
        .onChange(of: focus) { nextFocus in
            let shouldFocus = nextFocus == focusValue
            if isFocused != shouldFocus {
                isFocused = shouldFocus
            }
        }
        .onChange(of: isFocused) { nextIsFocused in
            if nextIsFocused {
                if focus != focusValue {
                    focus = focusValue
                }
            } else if focus == focusValue {
                focus = nil
            }
        }
    }
}

private struct LoggerMetric: View {
    let title: String
    let value: String
    let suffix: String

    var body: some View {
        VStack(spacing: 3) {
            Text(title)
                .font(FWBFont.footnote.bold())
                .tracking(0.5)
                .foregroundStyle(Color.fwbMuted)
            Text(suffix.isEmpty ? value : "\(value) \(suffix)")
                .font(FWBFont.footnote.weight(.semibold))

                .foregroundStyle(Color.fwbWarmWhite)
                .lineLimit(1)
                .minimumScaleFactor(0.95)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct WorkoutSessionSummary: View {
    let entryStyle: WorkoutEntryStyle
    let exerciseCount: Int
    let completedSets: Int
    let totalSets: Int
    let totalReps: Double
    let totalVolume: Double
    let totalTimedSeconds: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("WORKOUT SUMMARY")
                        .font(FWBFont.footnote.bold())
                        .tracking(1)
                        .foregroundStyle(Color.fwbLime)
                    Text("Keep the session moving.")
                        .font(FWBFont.sized(17).weight(.semibold))

                }
                Spacer()
                Image(systemName: "figure.strengthtraining.traditional")
                    .font(FWBFont.title2)
                    .foregroundStyle(Color.fwbLime)
            }

            LazyVGrid(
                columns: [
                    GridItem(.flexible(), spacing: 10),
                    GridItem(.flexible(), spacing: 10)
                ],
                spacing: 10
            ) {
                SummaryBlock(title: "EXERCISES", value: "\(exerciseCount)")
                SummaryBlock(title: "SETS", value: "\(completedSets)/\(totalSets)")
                SummaryBlock(title: entryStyle == .mobility ? "ROUNDS" : "REPS", value: format(totalReps))
                SummaryBlock(
                    title: entryStyle == .mobility ? "TIME" : "VOLUME",
                    value: entryStyle == .mobility ? "\(format(totalVolume)) sec" : "\(format(totalVolume)) lb"
                )
                if entryStyle == .strength, totalTimedSeconds > 0 {
                    SummaryBlock(title: "TIMED WORK", value: "\(format(totalTimedSeconds)) sec")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fwbCard()
    }

    private func format(_ value: Double) -> String {
        value.rounded() == value ? String(Int(value)) : String(format: "%.1f", value)
    }
}

private struct SummaryBlock: View {
    let title: String
    let value: String

    var body: some View {
        VStack(spacing: 4) {
            Text(title)
                .font(FWBFont.footnote.bold())
                .tracking(0.4)
                .foregroundStyle(Color.fwbMuted)
                .lineLimit(1)
                .minimumScaleFactor(0.72)
            Text(value)
                .font(FWBFont.footnote.weight(.semibold))

                .foregroundStyle(Color.fwbWarmWhite)
                .lineLimit(1)
                .minimumScaleFactor(0.95)
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 62)
        .background(Color.fwbSurface, in: RoundedRectangle(cornerRadius: FWBLayout.controlRadius, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: FWBLayout.controlRadius, style: .continuous).stroke(Color.fwbLine, lineWidth: 1) }
    }
}

private struct LoggerEmptyState: View {
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "plus.square.dashed")
                .font(FWBFont.largeTitle)
                .foregroundStyle(Color.fwbLime)
            Text("Add your first exercise")
                .font(FWBFont.headline.weight(.semibold))
            Text("Build this workout as you go.")
                .font(FWBFont.footnote)
                .foregroundStyle(Color.fwbMuted)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct ExercisePickerGroupContext {
    let existingGroupExercises: [String]
    let minimumCount: Int
}

struct PlannedRoutineExercisePicker: View {
    let suggestions: [Exercise]
    let approvedExercises: [ApprovedExercise]
    let onAdd: ([String]) -> Void

    var body: some View {
        ExercisePickerSheet(
            request: ExerciseEditorRequest(mode: .add(.currentGroup)),
            suggestions: suggestions.map(\.name), suggestionMuscleLabels: [:],
            approvedExercises: approvedExercises, recentNames: [],
            groupFormat: .single, existingGroupExercises: [], minimumCount: 1, allowsFormatChange: false,
            isPlanningRoutine: true,
            onFormatChange: { _ in ExercisePickerGroupContext(existingGroupExercises: [], minimumCount: 1) },
            onSave: onAdd
        )
    }
}

private struct ExercisePickerSheet: View {
    private struct CatalogInput: Equatable, Sendable {
        let names: [String]
        let approvedExercises: [ApprovedExercise]
        let recentNames: [String]
    }

    private static let emptyCatalog = WorkoutExerciseBrowseCatalog(names: [], approvedExercises: [])
    private static let popularNames = [
        "Goblet Squat", "Dumbbell Bench Press", "Seated Cable Row", "Barbell Back Squat",
        "Romanian Deadlift", "Lat Pulldown", "Push-Up", "Dumbbell Shoulder Press"
    ]

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    let request: ExerciseEditorRequest
    let suggestionMuscleLabels: [String: String]
    let allowsFormatChange: Bool
    let isPlanningRoutine: Bool
    let isForWarmUp: Bool
    let prefersPopularExercises: Bool
    let onFormatChange: (CustomWorkoutFormat) -> ExercisePickerGroupContext
    let onSave: ([String]) -> Void
    private let catalogInput: CatalogInput
    @State private var loadedCatalog: WorkoutExerciseBrowseCatalog?

    @State private var groupFormat: CustomWorkoutFormat
    @State private var existingGroupExercises: [String]
    @State private var minimumCount: Int
    @State private var exerciseName = ""
    @State private var selectedCategory = "All"
    @State private var selectedMuscle: String?
    @State private var selectedEquipment: String?
    @State private var recentOnly = false
    @State private var popularOnly: Bool
    @State private var didChooseBrowseScope = false
    @State private var selectedExercises: [String] = []
    @State private var expandedExerciseFamilies: Set<String> = []
    @State private var replacementIndex: Int?
    @State private var showAddExerciseCardPrompt = false
    @State private var exerciseGuide: ExerciseMediaViewerRequest?
    @FocusState private var searchFocused: Bool

    init(request: ExerciseEditorRequest, suggestions: [String],
         suggestionMuscleLabels: [String: String], approvedExercises: [ApprovedExercise], recentNames: [String],
         groupFormat: CustomWorkoutFormat, existingGroupExercises: [String], minimumCount: Int,
         allowsFormatChange: Bool, isPlanningRoutine: Bool = false, isForWarmUp: Bool = false,
         prefersPopularExercises: Bool = false,
         onFormatChange: @escaping (CustomWorkoutFormat) -> ExercisePickerGroupContext,
         onSave: @escaping ([String]) -> Void) {
        self.request = request
        self.suggestionMuscleLabels = suggestionMuscleLabels
        catalogInput = CatalogInput(names: suggestions, approvedExercises: approvedExercises, recentNames: recentNames)
        self.allowsFormatChange = allowsFormatChange
        self.isPlanningRoutine = isPlanningRoutine
        self.isForWarmUp = isForWarmUp
        self.prefersPopularExercises = prefersPopularExercises
        self.onFormatChange = onFormatChange
        self.onSave = onSave
        _groupFormat = State(initialValue: groupFormat)
        _existingGroupExercises = State(initialValue: existingGroupExercises)
        _minimumCount = State(initialValue: minimumCount)
        if case .add = request.mode {
            _popularOnly = State(initialValue: prefersPopularExercises)
        } else {
            _popularOnly = State(initialValue: false)
        }
        if case .chooseName(_, let search) = request.mode {
            _exerciseName = State(initialValue: search)
        }
    }

    private var catalog: WorkoutExerciseBrowseCatalog {
        loadedCatalog ?? Self.emptyCatalog
    }

    private func prepareCatalog() async {
        let input = catalogInput
        let index = await Task.detached(priority: .userInitiated) {
            WorkoutExerciseBrowseCatalog(names: input.names, approvedExercises: input.approvedExercises,
                recentNames: input.recentNames)
        }.value
        guard !Task.isCancelled else { return }
        if loadedCatalog == nil, !prefersPopularExercises, !didChooseBrowseScope, case .add = request.mode {
            recentOnly = index.entries.contains { $0.recentRank != nil }
        }
        loadedCatalog = index
    }

    private var trimmedExerciseName: String {
        exerciseName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var pickerIconTint: Color {
        colorScheme == .dark ? .fwbLime : .fwbLightControlIcon
    }

    private var exactSuggestion: WorkoutExerciseBrowseCatalog.Entry? {
        catalog.exactMatch(for: trimmedExerciseName)
    }

    private var resolvedExerciseName: String {
        exactSuggestion?.canonicalName ?? trimmedExerciseName
    }

    private var currentExerciseName: String? {
        switch request.mode {
        case .add: return nil
        case .substitute(let exercise), .chooseName(let exercise, _): return exercise.name
        }
    }

    private var isGroupedAdd: Bool {
        guard case .add = request.mode else { return false }
        return true
    }

    private var canChangeFormat: Bool {
        guard allowsFormatChange, case .add = request.mode else { return false }
        return true
    }

    private var pendingCount: Int {
        selectedExercises.count
    }

    private var groupedSelectionPrompt: String {
        switch selectedExercises.count {
        case 0:
            return "Pick the first exercise"
        case 1 where minimumCount > 1:
            return "First exercise selected. Pick the second."
        case 2 where groupFormat == .circuit && minimumCount > 2:
            return "Second exercise selected. Pick the third."
        case 2 where groupFormat == .superset && canSave:
            return "Second exercise selected. Ready to add."
        case 3 where groupFormat == .circuit:
            return "Third exercise selected. Ready to add."
        default:
            if groupFormat == .superset && !canSave {
                return "Pick one more exercise to complete the next pair."
            }
            return "\(selectedExercises.count) \(selectedExercises.count == 1 ? "exercise" : "exercises") selected. Ready to add."
        }
    }

    private var excludedExerciseID: String? {
        guard case .substitute(let exercise) = request.mode else { return nil }
        return catalog.exactMatch(for: exercise.name)?.id
    }

    private var categoryOptions: [String] {
        ["All", "Program & history"] + ExerciseLibrary.categories
    }

    private var visibleEntries: [WorkoutExerciseBrowseCatalog.Entry] {
        let matches = catalog.visible(query: trimmedExerciseName, category: selectedCategory,
            muscle: selectedMuscle, equipment: selectedEquipment, recentOnly: recentOnly)
            .filter { $0.id != excludedExerciseID }
        guard prefersPopularExercises else { return matches }
        let matchingIDs = Set(matches.map(\.id))
        var promotedIDs: Set<String> = []
        let promoted = Self.popularNames.compactMap { name -> WorkoutExerciseBrowseCatalog.Entry? in
            guard let entry = catalog.exactMatch(for: name), matchingIDs.contains(entry.id),
                  promotedIDs.insert(entry.id).inserted else { return nil }
            return entry
        }
        if popularOnly && trimmedExerciseName.isEmpty {
            return promoted.isEmpty ? Array(matches.prefix(8)) : promoted
        }
        guard !trimmedExerciseName.isEmpty else { return matches }
        var ordered = matches.filter { !promotedIDs.contains($0.id) }
        ordered.insert(contentsOf: promoted, at: 0)
        if let exactSuggestion, let index = ordered.firstIndex(where: { $0.id == exactSuggestion.id }) {
            let exact = ordered.remove(at: index)
            ordered.insert(exact, at: 0)
        }
        return ordered
    }

    private func visibleSections(for entries: [WorkoutExerciseBrowseCatalog.Entry]) -> [WorkoutExerciseBrowseCatalog.Section] {
        if !trimmedExerciseName.isEmpty {
            return [.init(muscle: "Search results", entries: entries)]
        }
        if recentOnly {
            return [.init(muscle: "Recent", entries: entries.sorted {
                $0.useCount == $1.useCount
                    ? ($0.recentRank ?? Int.max) < ($1.recentRank ?? Int.max)
                    : $0.useCount > $1.useCount
            })]
        }
        if popularOnly {
            return [.init(muscle: "Popular exercises", entries: entries)]
        }
        guard selectedCategory == "All", selectedMuscle == nil,
              selectedEquipment == nil else { return catalog.sections(for: entries, selectedMuscle: selectedMuscle) }
        var preferred: [WorkoutExerciseBrowseCatalog.Section] = []
        var remaining = entries
        if let currentExerciseName,
           let current = catalog.exactMatch(for: currentExerciseName),
           !current.substitutionGroup.isEmpty {
            let alternatives = remaining.filter {
                $0.substitutionGroup == current.substitutionGroup && $0.canonicalName != current.canonicalName
            }
            if !alternatives.isEmpty {
                preferred.append(.init(muscle: "Suggested alternatives", entries: alternatives))
                let names = Set(alternatives.map(\.name))
                remaining.removeAll { names.contains($0.name) }
            }
        }
        let recent = remaining.filter { $0.recentRank != nil }
            .sorted { ($0.recentRank ?? Int.max) < ($1.recentRank ?? Int.max) }
            .prefix(8)
        if !recent.isEmpty {
            preferred.append(.init(muscle: "Recently used", entries: Array(recent)))
            let names = Set(recent.map(\.name))
            remaining.removeAll { names.contains($0.name) }
        }
        return preferred + catalog.sections(for: remaining)
    }

    private var availableMuscles: [String] {
        let excludedID = excludedExerciseID
        if excludedID == nil && selectedCategory == "All" { return catalog.muscleGroups }
        return catalog.muscles(for: catalog.entries.filter {
            $0.id != excludedID && (selectedCategory == "All" || $0.category == selectedCategory)
        })
    }

    private var canSave: Bool {
        if isGroupedAdd {
            return pendingCount >= minimumCount
                && (groupFormat != .superset || (pendingCount - minimumCount).isMultiple(of: 2))
        }
        guard !trimmedExerciseName.isEmpty else { return false }
        guard let currentExerciseName else { return true }
        return resolvedExerciseName.caseInsensitiveCompare(currentExerciseName) != .orderedSame
    }

    var body: some View {
        let displayedEntries = visibleEntries
        let displayedSections = visibleSections(for: displayedEntries)
        NavigationStack {
            ZStack {
                Color.fwbBackground.ignoresSafeArea()
                VStack(spacing: 0) {
                    pickerHeader
                    if isGroupedAdd {
                        groupedSelectionHeader
                            .padding(.horizontal, FWBLayout.pagePadding)
                            .padding(.bottom, 8)
                    }
                ScrollViewReader { scrollProxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 10) {
                            Image(systemName: "magnifyingglass")
                                .foregroundStyle(pickerIconTint)
                            TextField("Search exercises", text: $exerciseName)
                                .focused($searchFocused)
                                .textInputAutocapitalization(.words)
                                .autocorrectionDisabled()
                                .submitLabel(.search)
                                .foregroundStyle(Color.fwbWarmWhite)
                                .tint(Color.fwbLime)
                                .onSubmit {
                                    guard let entry = exactSuggestion,
                                          displayedEntries.contains(where: { $0.id == entry.id }) else {
                                        searchFocused = false
                                        return
                                    }
                                    chooseEntry(entry)
                                }
                                .onChange(of: exerciseName) { value in
                                    if !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                        recentOnly = false
                                        popularOnly = false
                                        didChooseBrowseScope = true
                                    }
                                }
                                .accessibilityIdentifier("workout.exercisePicker.name")
                                .accessibilityHint(instructionText)
                            if !exerciseName.isEmpty {
                                Button {
                                    exerciseName = ""
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(Color.fwbMuted)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Clear exercise search")
                            }
                            Menu {
                                ForEach(categoryOptions, id: \.self) { category in
                                    Button {
                                        selectedCategory = category
                                        selectedMuscle = nil
                                    } label: {
                                        if selectedCategory == category {
                                            Label(category, systemImage: "checkmark")
                                        } else {
                                            Text(category)
                                        }
                                    }
                                    .accessibilityIdentifier("workout.exercisePicker.category.\(category)")
                                }
                            } label: {
                                Image(systemName: selectedCategory == "All" && selectedEquipment == nil
                                      ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill")
                                    .font(FWBFont.subheadline.weight(.semibold))
                                    .foregroundStyle(pickerIconTint)
                                    .frame(width: 32, height: 32)
                                    .contentShape(Rectangle())
                            }
                            .accessibilityLabel("Filter exercises")
                            .accessibilityValue(selectedCategory)
                            .accessibilityHint("Choose an exercise category")
                            .accessibilityIdentifier("workout.exercisePicker.filter")
                        }
                        .padding(.horizontal, 12)
                        .frame(minHeight: 44)
                        .background(Color.fwbSurface, in: RoundedRectangle(cornerRadius: FWBLayout.controlRadius, style: .continuous))
                        .overlay { RoundedRectangle(cornerRadius: FWBLayout.controlRadius, style: .continuous).stroke(Color.fwbLime.opacity(0.45), lineWidth: 1) }
                        .id("exercisePickerSearch")

                        browseFilters

                        pickerResults(entries: displayedEntries, sections: displayedSections)

                        if case .substitute(let exercise) = request.mode {
                            Label(
                                "Replacing \(exercise.name) keeps its logged weights, reps, notes, and completed sets.",
                                systemImage: "arrow.left.arrow.right"
                            )
                            .font(FWBFont.footnote.weight(.semibold))
                            .foregroundStyle(Color.fwbMuted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(14)
                            .background(Color.fwbSurface, in: RoundedRectangle(cornerRadius: FWBLayout.controlRadius, style: .continuous))
                            .overlay { RoundedRectangle(cornerRadius: FWBLayout.controlRadius, style: .continuous).stroke(Color.fwbLine, lineWidth: 1) }
                        }

                        if loadedCatalog != nil && !isForWarmUp && !trimmedExerciseName.isEmpty
                            && exactSuggestion == nil && (isGroupedAdd || canSave) {
                            manualExerciseRow
                                .padding(.top, 8)
                        }

                    }
                    .padding(.horizontal, FWBLayout.pagePadding)
                    .padding(.top, 6)
                    .padding(.bottom, 16)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: searchFocused) { _, isFocused in
                    if isFocused {
                        withAnimation(.easeOut(duration: 0.2)) {
                            scrollProxy.scrollTo("exercisePickerSearch", anchor: .top)
                        }
                    }
                }
                }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .toolbar(.hidden, for: .navigationBar)
            .toolbar {
                if !trimmedExerciseName.isEmpty && !displayedEntries.isEmpty {
                    ToolbarItemGroup(placement: .keyboard) {
                        HStack(spacing: 6) {
                            ForEach(Array(displayedEntries.prefix(2))) { entry in
                                let isSelected = isGroupedAdd && selectedExerciseIndex(for: entry) != nil
                                Button {
                                    chooseEntry(entry)
                                } label: {
                                    HStack(spacing: 5) {
                                        Image(systemName: isSelected ? "checkmark" : "plus")
                                            .foregroundStyle(isSelected ? Color.black
                                                : (colorScheme == .light ? Color.fwbLightControlIcon : Color.fwbWarmWhite))
                                        Text(entry.displayName).lineLimit(1)
                                    }
                                    .font(FWBFont.sized(11).weight(.semibold))
                                    .foregroundStyle(isSelected ? Color.black : Color.fwbWarmWhite)
                                    .padding(.horizontal, 8)
                                    .frame(maxWidth: .infinity, minHeight: 34)
                                    .background(isSelected ? Color.fwbAccentFill : Color.fwbSurface,
                                                in: RoundedRectangle(cornerRadius: 9))
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("\(isSelected ? "Remove" : "Select") \(entry.displayName)")
                            }
                        }
                    }
                }
            }
        }
        .task(id: catalogInput) { await prepareCatalog() }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .sheet(item: $exerciseGuide) { request in
            ExerciseMediaViewer(request: request)
        }
        .alert(
            addExerciseConfirmationTitle,
            isPresented: $showAddExerciseCardPrompt
        ) {
            Button("Add to workout") {
                saveSelectedExercises()
            }
            Button("Keep choosing", role: .cancel) {}
        } message: {
            Text(addExerciseConfirmationMessage)
        }
    }

    private var addExerciseConfirmationTitle: String {
        selectedExercises.count == 1
            ? "Add this exercise to your workout?"
            : "Add these \(selectedExercises.count) exercises to your workout?"
    }

    private var addExerciseConfirmationMessage: String {
        let names = selectedExercises.map(WorkoutExerciseBrowseCatalog.displayName(for:)).joined(separator: ", ")
        guard groupFormat != .single else { return names }
        let grouping = groupFormat == .circuit ? "circuit" : "superset"
        let action = existingGroupExercises.isEmpty ? "start a new" : "join the current"
        return "\(names) will \(action) \(grouping)."
    }

    private var pickerHeader: some View {
        HStack {
            Button("Cancel") { dismiss() }
                .font(FWBFont.subheadline.weight(.semibold))
                .foregroundStyle(Color.fwbLime)
                .padding(.horizontal, 13)
                .frame(minHeight: 40)
                .background(Color.fwbSurface, in: Capsule())
                .overlay { Capsule().strokeBorder(Color.fwbLine) }
            Spacer(minLength: 0)
        }
        .overlay {
            if canChangeFormat {
                Menu {
                    ForEach(CustomWorkoutFormat.allCases) { format in
                        Button {
                            let context = onFormatChange(format)
                            groupFormat = format
                            existingGroupExercises = context.existingGroupExercises
                            minimumCount = context.minimumCount
                            replacementIndex = nil
                        } label: {
                            if groupFormat == format {
                                Label(format.title, systemImage: "checkmark")
                            } else {
                                Text(format.title)
                            }
                        }
                        .accessibilityIdentifier("workout.exercisePicker.format.\(format.rawValue)")
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text(groupFormat.title)
                        Image(systemName: "chevron.down")
                            .font(FWBFont.sized(11).weight(.bold))
                            .foregroundStyle(colorScheme == .dark ? Color.fwbWarmWhite : Color.fwbLightControlIcon)
                    }
                    .font(FWBFont.headline.weight(.semibold))
                    .foregroundStyle(Color.fwbWarmWhite)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel("Workout format, \(groupFormat.title)")
                .accessibilityHint("Choose Straight Sets, Superset, or Circuit")
                .accessibilityIdentifier("workout.exercisePicker.formatMenu")
            } else {
                Text(isPlanningRoutine || isForWarmUp ? "Exercise Library" : request.title)
                    .font(FWBFont.headline.weight(.semibold))
                    .foregroundStyle(Color.fwbWarmWhite)
                    .accessibilityAddTraits(.isHeader)
            }
        }
        .padding(.horizontal, FWBLayout.pagePadding)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        .background(Color.fwbBackground)
    }

    private var manualExerciseRow: some View {
        Button {
            if case .add = request.mode {
                applyGroupedSelection(resolvedExerciseName)
            } else {
                onSave([resolvedExerciseName])
                dismiss()
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "plus.circle.dashed")
                    .font(FWBFont.sized(20))
                    .foregroundStyle(Color.fwbLime)
                Text("Add “\(trimmedExerciseName)” as custom")
                    .font(FWBFont.footnote.weight(.semibold))
                    .foregroundStyle(Color.fwbWarmWhite)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .frame(minHeight: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(isGroupedAdd ? "workout.exercisePicker.queueTyped" : "workout.exercisePicker.save")
    }

    private func pickerResults(
        entries: [WorkoutExerciseBrowseCatalog.Entry],
        sections: [WorkoutExerciseBrowseCatalog.Section]
    ) -> some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            if loadedCatalog == nil {
                ProgressView("Preparing exercise library…")
                    .font(FWBFont.footnote)
                    .foregroundStyle(Color.fwbMuted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 12)
            } else if entries.isEmpty {
                Text("No matching exercises. Try another search or add a custom exercise.")
                    .font(FWBFont.footnote)
                    .foregroundStyle(Color.fwbMuted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 12)
            } else {
                ForEach(sections) { section in
                    Text(section.muscle.uppercased())
                        .font(FWBFont.sized(10).weight(.bold))
                        .tracking(0.6)
                        .foregroundStyle(Color.fwbMuted)
                        .frame(maxWidth: .infinity, minHeight: 22, alignment: .leading)
                    if !trimmedExerciseName.isEmpty || recentOnly || popularOnly ||
                        section.muscle == "Recently used" || section.muscle == "Suggested alternatives" {
                        ForEach(section.entries) { entry in
                            libraryEntryRow(entry, showsUseCount: section.muscle == "Recent" || section.muscle == "Recently used")
                            FWBRule()
                        }
                    } else {
                        ForEach(catalog.families(for: section.entries)) { family in
                            if family.entries.count == 1, let entry = family.entries.first {
                                libraryEntryRow(entry, showsUseCount: false)
                                FWBRule()
                            } else {
                                DisclosureGroup(isExpanded: exerciseFamilyExpansion("\(section.id)|\(family.id)")) {
                                    ForEach(family.entries) { entry in
                                        libraryEntryRow(entry, showsUseCount: false)
                                        FWBRule()
                                    }
                                } label: {
                                    HStack {
                                        Text(family.title)
                                            .font(FWBFont.subheadline.weight(.bold))
                                            .foregroundStyle(Color.fwbWarmWhite)
                                        Spacer(minLength: 6)
                                        Text("\(family.entries.count) variations")
                                            .font(FWBFont.caption.weight(.semibold))
                                            .foregroundStyle(Color.fwbLime)
                                    }
                                    .padding(.vertical, 8)
                                }
                                .tint(pickerIconTint)
                                .accessibilityLabel("\(family.title), \(family.entries.count) variations")
                            }
                        }
                    }
                }
            }
        }
        .accessibilityIdentifier("workout.exercisePicker.results")
    }

    private func exerciseFamilyExpansion(_ key: String) -> Binding<Bool> {
        Binding(
            get: { expandedExerciseFamilies.contains(key) },
            set: { expanded in
                if expanded { expandedExerciseFamilies.insert(key) }
                else { expandedExerciseFamilies.remove(key) }
            }
        )
    }

    private func usageLabel(_ count: Int) -> String {
        "Used \(count) \(count == 1 ? "time" : "times")"
    }

    private func selectedExerciseIndex(for entry: WorkoutExerciseBrowseCatalog.Entry) -> Int? {
        let entryKeys = Set([entry.name, entry.canonicalName].map(ExerciseNameIdentity.key(for:)))
        return selectedExercises.firstIndex { entryKeys.contains(ExerciseNameIdentity.key(for: $0)) }
    }

    private func chooseEntry(_ entry: WorkoutExerciseBrowseCatalog.Entry) {
        if case .add = request.mode {
            applyGroupedSelection(entry.canonicalName)
        } else {
            onSave([entry.canonicalName])
            dismiss()
        }
    }

    private func applyGroupedSelection(_ name: String) {
        let wasReady = canSave
        let key = ExerciseNameIdentity.key(for: name)
        let existingIndex = selectedExercises.firstIndex {
            ExerciseNameIdentity.key(for: $0) == key
        }
        if let target = replacementIndex, selectedExercises.indices.contains(target) {
            if let existingIndex, existingIndex != target {
                selectedExercises.swapAt(target, existingIndex)
            } else if existingIndex == nil {
                selectedExercises[target] = name
            }
            replacementIndex = nil
            searchFocused = false
        } else if let existingIndex {
            removeSelectedExercise(at: existingIndex)
        } else {
            selectedExercises.append(name)
            if groupFormat == .single && !isPlanningRoutine && !isForWarmUp && !prefersPopularExercises && canSave {
                promptToAddSelectedExercises()
            }
        }
        if groupFormat != .single {
            exerciseName = ""
            if !wasReady && canSave {
                promptToAddSelectedExercises()
            }
        }
    }

    private func promptToAddSelectedExercises() {
        searchFocused = false
        showAddExerciseCardPrompt = true
    }

    private func saveSelectedExercises() {
        guard canSave else { return }
        onSave(selectedExercises)
        dismiss()
    }

    private func removeSelectedExercise(at index: Int) {
        selectedExercises.remove(at: index)
        if let replacementIndex {
            if replacementIndex == index { self.replacementIndex = nil }
            else if replacementIndex > index { self.replacementIndex = replacementIndex - 1 }
        }
    }

    private func libraryEntryRow(_ entry: WorkoutExerciseBrowseCatalog.Entry, showsUseCount: Bool) -> some View {
        let isSelected = isGroupedAdd && selectedExerciseIndex(for: entry) != nil
        let action = replacementIndex != nil ? "Replace with" : isSelected ? "Remove" : "Use"
        let usage = showsUseCount ? ", \(usageLabel(entry.useCount))" : ""
        return WorkoutExerciseLibraryRow(
            entry: entry,
            approvedExercises: catalogInput.approvedExercises,
            muscleLabel: suggestionMuscleLabels[ExerciseNameIdentity.key(for: entry.name)] ?? entry.muscleSummary,
            selected: isSelected,
            selectionLabel: "\(action) \(entry.displayName), \(entry.muscleSummary)\(usage)",
            onOpenGuide: {
                searchFocused = false
                let exercise = Exercise(code: "", name: entry.name)
                let media = ExerciseMedia.preview(for: exercise, approvedExercises: catalogInput.approvedExercises)
                exerciseGuide = ExerciseMediaViewerRequest(exerciseName: entry.displayName, media: media)
            },
            onSelect: { chooseEntry(entry) }
        )
    }

    private var groupedSlotCount: Int {
        let base = groupFormat == .single ? 1 : groupFormat == .superset ? 2 : 3
        let filled = existingGroupExercises.count + selectedExercises.count
        return max(base, filled + (groupFormat == .circuit && filled >= base ? 1 : 0))
    }

    private var groupedSelectionHeader: some View {
        HStack(alignment: .top, spacing: 8) {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible())], spacing: 6) {
                    ForEach(0..<groupedSlotCount, id: \.self) { index in
                        let selectedIndex = index - existingGroupExercises.count
                        let isSelected = selectedExercises.indices.contains(selectedIndex)
                        let isNext = replacementIndex == nil
                            && index == existingGroupExercises.count + selectedExercises.count
                        let name = index < existingGroupExercises.count
                            ? existingGroupExercises[index]
                            : isSelected ? selectedExercises[selectedIndex] : "Exercise \(index + 1)"
                        let title = WorkoutExerciseBrowseCatalog.displayName(for: name)
                        HStack(spacing: 0) {
                            Button {
                                if isSelected {
                                    replacementIndex = selectedIndex
                                } else {
                                    replacementIndex = nil
                                }
                                exerciseName = ""
                                searchFocused = true
                            } label: {
                                HStack(spacing: 5) {
                                    if groupFormat == .circuit && index >= 3 && isNext {
                                        Image(systemName: "plus.circle.fill")
                                            .font(FWBFont.sized(15).weight(.semibold))
                                            .foregroundStyle(colorScheme == .dark ? Color.fwbGoldText : Color.fwbLightControlIcon)
                                    }
                                    if index < existingGroupExercises.count || isSelected {
                                        Text("\(index + 1)")
                                            .font(FWBFont.sized(11).weight(.bold))
                                            .foregroundStyle(Color.fwbWorkoutAccent)
                                    }
                                    Text(title)
                                        .font(FWBFont.sized(12).weight(.semibold))
                                        .foregroundStyle(index < existingGroupExercises.count || isSelected
                                            ? Color.fwbWarmWhite : isNext
                                                ? (colorScheme == .light ? Color.fwbBrandPrimaryInk : Color.fwbWarmWhite)
                                                : Color.fwbMuted)
                                        .lineLimit(2)
                                        .minimumScaleFactor(0.85)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .padding(.leading, 9)
                                .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(index < existingGroupExercises.count)
                            .accessibilityLabel(index < existingGroupExercises.count
                                ? title : isSelected ? "Replace \(title)" : "Pick exercise \(index + 1)")
                            .accessibilityValue(isNext ? "Next exercise" : "")
                            .accessibilityIdentifier("workout.exercisePicker.slot.\(index + 1)")

                            if isSelected {
                                Button {
                                    removeSelectedExercise(at: selectedIndex)
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(FWBFont.sized(12))
                                        .foregroundStyle(pickerIconTint)
                                        .frame(width: 28, height: 52)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Remove \(title)")
                                .accessibilityIdentifier("workout.exercisePicker.removeSlot.\(index + 1)")
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .background(isNext ? Color.fwbAccentFill.opacity(0.12) : Color.fwbSurface,
                                    in: RoundedRectangle(cornerRadius: 9))
                        .overlay {
                            RoundedRectangle(cornerRadius: 9)
                                .strokeBorder(replacementIndex == selectedIndex && isSelected
                                    ? Color.fwbGoldText : isNext ? Color.fwbGoldText
                                        : isSelected ? Color.fwbLime : Color.fwbLine,
                                    lineWidth: isNext ? 2 : 1)
                        }
                    }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                saveSelectedExercises()
            } label: {
                Text(isForWarmUp ? "Done" : "Add")
                    .font(FWBFont.footnote.weight(.bold))
                    .foregroundStyle(canSave ? Color.black : Color.fwbMuted)
                    .frame(width: 54, height: 52)
                    .background(canSave ? Color.fwbAccentFill : Color.fwbCard, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(!canSave)
            .accessibilityLabel(isForWarmUp ? "Done adding exercises" : "Add selected exercises")
            .accessibilityIdentifier("workout.exercisePicker.save")
        }
        .accessibilityIdentifier("workout.exercisePicker.groupedSelection")
    }

    private var instructionText: String {
        if isForWarmUp { return "Select exercises for your warm-up." }
        if isPlanningRoutine { return "Browse or search the exercise library to add exercises to your routine." }
        switch request.mode {
        case .add:
            if groupFormat == .single { return "Select exercises to add to your workout." }
            return "Choose \(minimumCount) exercises before adding them. Keep selecting to build a larger \(groupFormat == .circuit ? "circuit" : "set of superset pairs")."
        case .substitute:
            return "Choose a library alternative or type a manual name while keeping the program’s sets and rest time."
        case .chooseName:
            return "Browse by muscle or search for the exercise you want in this workout."
        }
    }

    private var browseFilters: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                browseScope
                browseFilterMenus
            }
            VStack(alignment: .leading, spacing: 2) {
                browseScope
                browseFilterMenus
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 2)
    }

    private var browseScope: some View {
        HStack(spacing: 6) {
            if prefersPopularExercises {
                browseButton("Popular", selected: popularOnly) {
                    popularOnly = true
                    recentOnly = false
                    exerciseName = ""
                    didChooseBrowseScope = true
                }
            }
            browseButton("Recent", selected: recentOnly) {
                recentOnly = true
                popularOnly = false
                didChooseBrowseScope = true
            }
                .disabled(!catalog.entries.contains { $0.recentRank != nil })
            browseButton("All", selected: !recentOnly && !popularOnly) {
                recentOnly = false
                popularOnly = false
                didChooseBrowseScope = true
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private var browseFilterMenus: some View {
        HStack(spacing: 6) {
            Menu {
                Picker("Equipment", selection: $selectedEquipment) {
                    Text("All equipment").tag(nil as String?)
                    ForEach(catalog.equipmentGroups, id: \.self) { equipment in
                        Text(equipment.replacingOccurrences(of: "_", with: " ").fwbTitleCased).tag(Optional(equipment))
                    }
                }
            } label: {
                filterLabel(selectedEquipment?.replacingOccurrences(of: "_", with: " ").fwbTitleCased ?? "Equipment")
            }
            .accessibilityLabel("Filter by equipment")
            .accessibilityValue(selectedEquipment?.replacingOccurrences(of: "_", with: " ").fwbTitleCased ?? "All equipment")
            .accessibilityIdentifier("workout.exercisePicker.equipment")

            Menu {
                Picker("Muscle", selection: $selectedMuscle) {
                    Text("All muscles").tag(nil as String?)
                    ForEach(availableMuscles, id: \.self) { muscle in
                        Text(muscle).tag(Optional(muscle))
                    }
                }
            } label: {
                filterLabel(selectedMuscle ?? "Muscle")
            }
            .accessibilityLabel("Filter by muscle")
            .accessibilityValue(selectedMuscle ?? "All muscles")
            .accessibilityIdentifier("workout.exercisePicker.muscle")
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private func filterLabel(_ title: String) -> some View {
        HStack(spacing: 4) {
            Text(title).lineLimit(1)
            Image(systemName: "chevron.down")
                .font(FWBFont.sized(9).weight(.bold))
                .foregroundStyle(pickerIconTint)
        }
        .font(FWBFont.footnote.weight(.semibold))
        .foregroundStyle(Color.fwbLime)
        .padding(.horizontal, 10)
        .frame(minHeight: 34)
        .background(Color.fwbSurface, in: Capsule())
        .overlay { Capsule().strokeBorder(Color.fwbLime.opacity(0.65)) }
    }

    private func browseButton(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(FWBFont.footnote.weight(.semibold))
                .foregroundStyle(selected ? Color.black : Color.fwbLime)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 14)
                .frame(minHeight: 34)
                .background(selected ? Color.fwbAccentFill : Color.fwbSurface, in: Capsule())
                .overlay { Capsule().strokeBorder(selected ? Color.fwbAccentFill : Color.fwbLime.opacity(0.65)) }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("workout.exercisePicker.browse.\(title)")
    }

}

private struct WorkoutExerciseLibraryRow: View {
    @Environment(\.colorScheme) private var colorScheme

    let entry: WorkoutExerciseBrowseCatalog.Entry
    let approvedExercises: [ApprovedExercise]
    let muscleLabel: String
    let selected: Bool
    let selectionLabel: String
    let onOpenGuide: () -> Void
    let onSelect: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Button(action: onOpenGuide) {
                ExerciseMuscleThumbnail(name: entry.name, approvedExercises: approvedExercises,
                    fallbackSystemName: entry.fallbackIconSymbol, width: 40, height: 40)
                    .frame(width: 44, height: 52)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Exercise guide for \(entry.displayName)")

            Button(action: onSelect) {
                selectionContent
                    .frame(minHeight: 52)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(selectionLabel)
        }
        .padding(.vertical, 4)
    }

    private var selectionContent: some View {
        let equipment = entry.equipment.replacingOccurrences(of: "_", with: " ").fwbTitleCased
        let showsEquipmentInName = entry.displayName != entry.canonicalName.fwbTitleCased
            || entry.displayName.hasSuffix(" (\(equipment))")
        let detail = showsEquipmentInName ? muscleLabel : [equipment, muscleLabel].filter { !$0.isEmpty }.joined(separator: " · ")
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.displayName)
                    .font(FWBFont.sized(15, relativeTo: .subheadline).weight(.bold))
                    .foregroundStyle(Color.fwbWarmWhite)
                    .lineLimit(2)
                Text(detail)
                    .font(FWBFont.sized(11))
                    .foregroundStyle(Color.fwbMuted)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if selected {
                Text("Selected")
                    .font(FWBFont.sized(11).weight(.bold))
                    .foregroundStyle(Color.black)
                    .padding(.horizontal, 9)
                    .frame(height: 28)
                    .background(Color.fwbAccentFill, in: Capsule())
                    .accessibilityHidden(true)
            } else {
                Image(systemName: "plus")
                    .font(FWBFont.sized(15).weight(.bold))
                    .foregroundStyle(colorScheme == .dark ? Color.black : Color.fwbLightControlIcon)
                    .frame(width: 30, height: 30)
                    .background(colorScheme == .dark ? Color.fwbLime : Color.fwbSurfaceSoft, in: Circle())
                    .accessibilityHidden(true)
            }
        }
    }
}

struct ExerciseMuscleBadge: View {
    let target: WorkoutMuscleTarget?
    let fallbackSymbol: String
    let size: CGFloat

    init(target: WorkoutMuscleTarget?, fallbackSymbol: String, size: CGFloat = 34) {
        self.target = target
        self.fallbackSymbol = fallbackSymbol
        self.size = size
    }

    var body: some View {
        Group {
            if let target {
                drawing(for: target)
            } else {
                Image(systemName: fallbackSymbol)
                    .font(FWBFont.sized(size * 0.46).weight(.bold))
                    .foregroundStyle(Color.fwbBrandPrimaryInk)
            }
        }
        .frame(width: size, height: size)
        .background(Color.fwbAccentFill,
            in: RoundedRectangle(cornerRadius: min(FWBLayout.controlRadius, size * 0.22), style: .continuous))
        .accessibilityHidden(true)
    }

    private func drawing(for target: WorkoutMuscleTarget) -> some View {
        let width = size * 0.86
        let height = size * 0.88
        let scale = CGAffineTransform(scaleX: width / 100, y: height / 100)
        let outline = Self.silhouette.applying(scale)

        return ZStack {
            outline.fill(Color.fwbBrandPrimaryInk)
            Self.highlight(for: target).applying(scale).fill(Color.fwbLime)
            Self.anatomy(for: target)
                .strokedPath(StrokeStyle(lineWidth: 1.5))
                .applying(scale)
                .fill(.white.opacity(0.28))
        }
        .frame(width: width, height: height)
        .clipShape(outline)
    }

    static let silhouette: Path = {
        var path = Path()
        path.addEllipse(in: CGRect(x: 43, y: 2, width: 14, height: 14))
        path.addRoundedRect(in: CGRect(x: 47, y: 15, width: 6, height: 9), cornerSize: CGSize(width: 2, height: 2))

        var torso = Path()
        torso.move(to: CGPoint(x: 38, y: 22))
        torso.addQuadCurve(to: CGPoint(x: 62, y: 22), control: CGPoint(x: 50, y: 18))
        torso.addQuadCurve(to: CGPoint(x: 66, y: 31), control: CGPoint(x: 69, y: 25))
        torso.addLine(to: CGPoint(x: 61, y: 60))
        torso.addQuadCurve(to: CGPoint(x: 39, y: 60), control: CGPoint(x: 50, y: 68))
        torso.addLine(to: CGPoint(x: 34, y: 31))
        torso.addQuadCurve(to: CGPoint(x: 38, y: 22), control: CGPoint(x: 31, y: 25))
        torso.closeSubpath()
        path.addPath(torso)

        var arm = Path()
        arm.move(to: CGPoint(x: 35, y: 24))
        arm.addQuadCurve(to: CGPoint(x: 26, y: 28), control: CGPoint(x: 28, y: 21))
        arm.addLine(to: CGPoint(x: 20, y: 48))
        arm.addLine(to: CGPoint(x: 15, y: 68))
        arm.addQuadCurve(to: CGPoint(x: 21, y: 72), control: CGPoint(x: 16, y: 75))
        arm.addLine(to: CGPoint(x: 28, y: 53))
        arm.addLine(to: CGPoint(x: 38, y: 31))
        arm.closeSubpath()
        path.addPath(arm)
        path.addPath(arm.applying(CGAffineTransform(translationX: 100, y: 0).scaledBy(x: -1, y: 1)))

        var leg = Path()
        leg.move(to: CGPoint(x: 39, y: 59))
        leg.addQuadCurve(to: CGPoint(x: 50, y: 63), control: CGPoint(x: 43, y: 57))
        leg.addLine(to: CGPoint(x: 48, y: 80))
        leg.addLine(to: CGPoint(x: 46, y: 97))
        leg.addLine(to: CGPoint(x: 39, y: 97))
        leg.addLine(to: CGPoint(x: 37, y: 79))
        leg.addLine(to: CGPoint(x: 35, y: 66))
        leg.closeSubpath()
        path.addPath(leg)
        path.addPath(leg.applying(CGAffineTransform(translationX: 100, y: 0).scaledBy(x: -1, y: 1)))
        return path
    }()

    static func highlight(for target: WorkoutMuscleTarget) -> Path {
        var path = Path()
        func pair(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) {
            path.addEllipse(in: CGRect(x: x, y: y, width: width, height: height))
            path.addEllipse(in: CGRect(x: 100 - x - width, y: y, width: width, height: height))
        }
        switch target {
        case .chest: pair(37, 27, 13, 11)
        case .back: pair(36, 28, 14, 25)
        case .shoulders: pair(30, 23, 11, 13)
        case .biceps: pair(25, 31, 10, 17)
        case .triceps: pair(23, 34, 10, 19)
        case .forearms: pair(17, 52, 10, 17)
        case .core:
            path.addRoundedRect(in: CGRect(x: 42, y: 39, width: 16, height: 17),
                cornerSize: CGSize(width: 4, height: 4))
        case .glutes: pair(38, 58, 12, 13)
        case .quads: pair(36, 67, 13, 17)
        case .hamstrings: pair(37, 69, 12, 15)
        case .calves: pair(38, 83, 10, 14)
        case .hips: pair(33, 56, 10, 12)
        case .neck:
            path.addEllipse(in: CGRect(x: 46, y: 16, width: 8, height: 9))
        case .fullBody:
            pair(32, 26, 12, 16)
            pair(38, 66, 11, 24)
            path.addEllipse(in: CGRect(x: 43, y: 37, width: 14, height: 18))
        }
        return path
    }

    private static func anatomy(for target: WorkoutMuscleTarget) -> Path {
        var path = Path()
        let rear = [WorkoutMuscleTarget.back, .triceps, .glutes, .hamstrings, .calves].contains(target)
        if rear {
            path.move(to: CGPoint(x: 50, y: 24))
            path.addLine(to: CGPoint(x: 50, y: 58))
            path.move(to: CGPoint(x: 37, y: 32))
            path.addQuadCurve(to: CGPoint(x: 48, y: 48), control: CGPoint(x: 39, y: 42))
            path.move(to: CGPoint(x: 63, y: 32))
            path.addQuadCurve(to: CGPoint(x: 52, y: 48), control: CGPoint(x: 61, y: 42))
        } else {
            path.move(to: CGPoint(x: 38, y: 35))
            path.addQuadCurve(to: CGPoint(x: 50, y: 38), control: CGPoint(x: 44, y: 40))
            path.addQuadCurve(to: CGPoint(x: 62, y: 35), control: CGPoint(x: 56, y: 40))
            path.move(to: CGPoint(x: 50, y: 39))
            path.addLine(to: CGPoint(x: 50, y: 56))
        }
        return path
    }
}

private struct LoggerStatusBanner: View {
    let text: String
    let icon: String
    let color: Color

    var body: some View {
        Label(text, systemImage: icon)
            .font(FWBFont.footnote.weight(.semibold))
            .foregroundStyle(color)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(Color.fwbSurface, in: RoundedRectangle(cornerRadius: FWBLayout.controlRadius, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: FWBLayout.controlRadius, style: .continuous).stroke(color.opacity(0.7), lineWidth: 1) }
    }
}

private struct ExerciseNameAutocompleteField: View {
    @Binding var text: String
    let suggestions: [String]
    let suggestionMuscleLabels: [String: String]
    let approvedExercises: [ApprovedExercise]
    var autoFocus = false
    var onSuggestionSelected: () -> Void = {}
    let accessibilityIdentifier: String

    @FocusState private var isFocused: Bool
    @State private var selectedSuggestionKey: String?

    private var matches: [String] {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        return ExerciseSuggestionLibrary.matches(query: text, within: suggestions)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if isFocused && selectedSuggestionKey != ExerciseNameIdentity.key(for: text) && !matches.isEmpty {
                VStack(spacing: 0) {
                    ForEach(matches, id: \.self) { suggestion in
                        Button {
                            selectedSuggestionKey = ExerciseNameIdentity.key(for: suggestion)
                            text = suggestion
                            onSuggestionSelected()
                            isFocused = false
                        } label: {
                            HStack(spacing: 10) {
                                ExerciseMuscleThumbnail(name: suggestion, approvedExercises: approvedExercises,
                                    fallbackSystemName: "figure.strengthtraining.traditional")
                                WorkoutExerciseSuggestionLabel(name: suggestion, muscleLabels: suggestionMuscleLabels)
                                Spacer()
                            }
                            .padding(.horizontal, 12)
                            .frame(minHeight: 42)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Use \(suggestion)")
                        .accessibilityIdentifier("workout.exercisePicker.suggestion.\(suggestionIdentifier(suggestion))")

                        if suggestion != matches.last {
                            FWBRule()
                        }
                    }
                }
                .background(Color.fwbSurface, in: RoundedRectangle(cornerRadius: FWBLayout.controlRadius, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: FWBLayout.controlRadius, style: .continuous).stroke(Color.fwbLine, lineWidth: 1) }
            }
            TextField("Exercise name", text: $text)
                .textInputAutocapitalization(.words)
                .focused($isFocused)
                .textFieldStyle(FWBTextFieldStyle())
                .accessibilityIdentifier(accessibilityIdentifier)
        }
        .onAppear {
            if autoFocus {
                isFocused = true
            }
        }
        .onChange(of: text) { updatedName in
            if selectedSuggestionKey != ExerciseNameIdentity.key(for: updatedName) {
                selectedSuggestionKey = nil
            }
        }
    }

    private func suggestionIdentifier(_ suggestion: String) -> String {
        suggestion
            .lowercased()
            .replacingOccurrences(of: " ", with: "-")
    }
}

// Blank slots belong to the builder UI until the user supplies a name. They never
// enter the persisted exercise or set arrays, so autosave cannot create empty logs.
private struct CustomBlankExerciseSlot: View {
    let number: Int
    var showsSetGrid = true
    var displayLabel: String? = nil
    let onChoose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(displayLabel ?? String(number))
                    .font(FWBFont.sized(12).weight(.semibold))
                    .frame(width: 28, height: 28)
                    .background(Color.fwbSurface, in: RoundedRectangle(cornerRadius: 8))
                Button(action: onChoose) {
                    HStack(spacing: 8) {
                        Image(systemName: "plus")
                        Text("Add exercise \(number)")
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                    }
                    .font(FWBFont.sized(14).weight(.semibold))
                    .foregroundStyle(Color.fwbLime)
                    .padding(.horizontal, 12)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(Color.fwbSurface, in: RoundedRectangle(cornerRadius: 10))
                    .overlay { RoundedRectangle(cornerRadius: 10).stroke(Color.fwbLime.opacity(0.7), lineWidth: 1) }
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens exercise search")
                .accessibilityIdentifier("customWorkout.blankExercise.\(number)")
            }
            .frame(minHeight: 44)
            if showsSetGrid {
                EmptyWorkoutSetGrid(labels: ["1", "2", "3"])
                Text("Choose an exercise name to enter your sets.")
                    .font(FWBFont.sized(11))
                    .foregroundStyle(Color.fwbMuted)
            }
        }
        .padding(12)
        .background(Color.fwbCard, in: RoundedRectangle(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).stroke(Color.fwbLine, lineWidth: 1) }
    }

}

// Read-only placeholders show the pending grid without presenting inactive
// text fields or buttons as editable workout entries.
private struct EmptyWorkoutSetGrid: View {
    let labels: [String]
    var firstTitle = "Set"

    var body: some View {
        VStack(spacing: 5) {
            LoggerTableHeadings(entryStyle: .strength, firstTitle: firstTitle)
            ForEach(Array(labels.enumerated()), id: \.offset) { _, label in
                HStack(spacing: 5) {
                    cell(label).frame(width: 40)
                    cell("—").frame(maxWidth: .infinity)
                    cell("—").frame(maxWidth: .infinity)
                    cell("—").frame(width: 48)
                    Image(systemName: "checkmark")
                        .font(FWBFont.sized(14).weight(.semibold))
                        .foregroundStyle(Color.fwbMuted.opacity(0.35))
                        .frame(width: 44, height: 44)
                        .background(Color.fwbSurface, in: RoundedRectangle(cornerRadius: 9))
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(labels.count) empty \(firstTitle == "Set" ? "sets" : "exercise rows")")
        .accessibilityHint("Choose an exercise name above to enter weight, reps, and reps in reserve.")
    }

    private func cell(_ label: String) -> some View {
        Text(label)
            .font(FWBFont.sized(13).weight(.medium))
            .foregroundStyle(Color.fwbMuted)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(Color.fwbSurface.opacity(0.65), in: RoundedRectangle(cornerRadius: 9))
            .overlay { RoundedRectangle(cornerRadius: 9).stroke(Color.fwbLine.opacity(0.6), lineWidth: 1) }
    }
}

private struct CompactWorkoutFooter: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.firstWorkoutTourTarget) private var firstWorkoutTourTarget
    @ScaledMetric(relativeTo: .body) private var controlHeight: CGFloat = 46

    let isFinishing: Bool
    let isFinishDisabled: Bool
    let isDiscardDisabled: Bool
    let isStartOverDisabled: Bool
    let onDiscard: () -> Void
    let onStartOver: () -> Void
    let onFinish: () -> Void

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                stackedActions
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        discardButton
                        startOverButton.fixedSize(horizontal: true, vertical: false)
                        finishButton.fixedSize(horizontal: true, vertical: false)
                    }
                    stackedActions
                }
            }
        }
    }

    private var stackedActions: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                discardButton
                startOverButton
            }
            finishButton
        }
    }

    private var startOverButton: some View {
        CompactWorkoutStartOverButton(isDisabled: isStartOverDisabled, action: onStartOver)
    }

    private var discardButton: some View {
        Button(role: .destructive, action: onDiscard) {
            Image(systemName: "trash")
                .font(.body.weight(.semibold))
                .frame(width: max(44, controlHeight), height: max(44, controlHeight))
        }
        .accessibilityLabel("Discard Workout")
        .accessibilityIdentifier("workout.discard")
        .buttonStyle(CompactWorkoutFooterButtonStyle(isSecondary: true))
        .disabled(isDiscardDisabled || firstWorkoutTourTarget != nil)
        .accessibilityHidden(firstWorkoutTourTarget != nil)
    }

    private var finishButton: some View {
        Button(action: onFinish) {
            HStack(spacing: 8) {
                if isFinishing {
                    ProgressView().tint(.black).accessibilityHidden(true)
                }
                Text(isFinishing ? "Finishing…" : "Finish Workout")
                    .font(.subheadline.weight(.bold))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 4)
            .frame(minWidth: 44, minHeight: max(44, controlHeight))
        }
        .buttonStyle(CompactWorkoutFooterButtonStyle(isSecondary: false))
        .disabled(isFinishDisabled || firstWorkoutTourTarget != nil)
        .accessibilityIdentifier("workout.finish")
        .firstWorkoutTourAnchor(.finish)
        .accessibilityHidden(firstWorkoutTourTarget != nil)
    }
}

private struct CompactWorkoutStartOverButton: View {
    @Environment(\.firstWorkoutTourTarget) private var firstWorkoutTourTarget
    @ScaledMetric(relativeTo: .body) private var controlHeight: CGFloat = 46

    let isDisabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label("Start Over", systemImage: "arrow.counterclockwise")
                .font(.subheadline.weight(.bold))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .frame(minWidth: 44, minHeight: max(44, controlHeight))
        }
        .buttonStyle(CompactWorkoutFooterButtonStyle(isSecondary: true))
        .disabled(isDisabled || firstWorkoutTourTarget != nil)
        .accessibilityIdentifier("workout.startOver")
        .accessibilityHidden(firstWorkoutTourTarget != nil)
    }
}

private struct CompactWorkoutFooterButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.firstWorkoutTourTarget) private var firstWorkoutTourTarget

    let isSecondary: Bool

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return configuration.label
            .foregroundStyle(isSecondary ? Color.fwbFocus : Color.fwbBrandPrimaryInk)
            .background(isSecondary ? Color.fwbSurfaceSoft : Color.fwbAccentFill, in: shape)
            .overlay {
                if isSecondary {
                    shape.strokeBorder(Color.fwbBorder, lineWidth: 1)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(shape)
            .opacity(isEnabled || (!isSecondary && firstWorkoutTourTarget == .finish)
                ? (configuration.isPressed ? 0.84 : 1) : 0.55)
    }
}

private struct LoggerCompactButtonStyle: ButtonStyle {
    var accented = false
    var electricBlue = false
    var allowWrap = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(FWBFont.sized(12).weight(.semibold))
            .lineLimit(allowWrap ? 2 : 1)
            .minimumScaleFactor(0.85)
            .foregroundStyle(accented ? Color.black : electricBlue ? Color.fwbLime : Color.fwbWarmWhite)
            .padding(.horizontal, 9)
            .frame(minHeight: 44)
            .background(accented ? Color.fwbAccentFill : Color.fwbSurface, in: RoundedRectangle(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).stroke(Color.fwbLine, lineWidth: 1) }
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

private struct LoggerTableHeadings: View {
    let entryStyle: WorkoutEntryStyle
    var firstTitle = "Set"
    var body: some View {
        HStack(spacing: 5) {
            Text(firstTitle)
                .font(FWBFont.sized(firstTitle == "Exercise" ? 9 : 10).weight(.semibold))
                .minimumScaleFactor(0.7)
                .frame(width: 40)
            Text("Previous").frame(width: 72)
            Text(entryStyle == .mobility ? "Seconds" : "Weight").frame(maxWidth: .infinity)
            Text(entryStyle == .mobility ? "Rounds" : "Reps").frame(maxWidth: .infinity)
            Image(systemName: "checkmark").frame(width: 44)
        }
        .font(FWBFont.sized(10).weight(.semibold))
        .foregroundStyle(Color.fwbMuted)
        .lineLimit(1)
        .padding(.vertical, 4)
        .accessibilityHidden(true)
    }
}

// Round calculations exclude the reserved 1000+ warm-up set numbers and preserve
// intentionally unequal assigned set counts. Kept pure for focused regression tests.
enum WorkoutRoundLayout {
    static func roundCount(exercises: [Exercise], drafts: [WorkoutSetDraft]) -> Int {
        workingDrafts(exercises: exercises, drafts: drafts).map(\.setNumber).max() ?? 0
    }

    static func lastRoundSetIDs(exercises: [Exercise], drafts: [WorkoutSetDraft]) -> Set<UUID> {
        let working = workingDrafts(exercises: exercises, drafts: drafts)
        guard let lastRound = working.map(\.setNumber).max() else { return [] }
        return Set(working.filter { $0.setNumber == lastRound }.map(\.id))
    }

    static func canComplete(_ draft: WorkoutSetDraft) -> Bool {
        draft.containsEntry && draft.effortValidationMessage == nil
            && (draft.setType != .timed || draft.durationValue > 0)
    }

    static func sections(exercises: [Exercise], assignments: [String: WorkoutGroupAssignment], preserveSingleGroups: Bool) -> [WorkoutSequenceSection] {
        WorkoutSequencePlanner.sections(exercises: exercises, assignments: assignments).map { section in
            let assignment = section.assignment ?? (preserveSingleGroups ? section.exercises.first.flatMap { assignments[$0.id] } : nil)
            return WorkoutSequenceSection(id: section.id, assignment: assignment, exercises: section.exercises)
        }
    }

    struct GroupSlot: Identifiable {
        let id: String
        let number: Int
        let section: WorkoutSequenceSection?
    }

    static func groupSlots(sections: [WorkoutSequenceSection], format: CustomWorkoutFormat) -> [GroupSlot] {
        let kind = format == .superset ? "SUPERSET" : "CIRCUIT"
        let prefix = "CUSTOM_\(kind)_"
        var numbered: [Int: WorkoutSequenceSection] = [:]
        var additional: [WorkoutSequenceSection] = []
        for section in sections {
            if let id = section.assignment?.id, id.hasPrefix(prefix),
               let number = Int(id.dropFirst(prefix.count)), number > 0,
               numbered[number] == nil {
                numbered[number] = section
            } else {
                additional.append(section)
            }
        }
        let maximum = max(5, numbered.keys.max() ?? 0)
        let slots = (1...maximum).map { number in
            GroupSlot(id: "\(prefix)\(number)", number: number, section: numbered[number])
        }
        return slots + additional.enumerated().map { index, section in
            GroupSlot(id: section.id, number: maximum + index + 1, section: section)
        }
    }

    static func circuitAssignments(exercises: [Exercise]) -> [String: WorkoutGroupAssignment] {
        let strengthExercises = exercises.filter { $0.code != "CARDIO" }
        return Dictionary(uniqueKeysWithValues: strengthExercises.enumerated().map { index, exercise in
            let number = index / 3 + 1
            return (exercise.id, WorkoutGroupAssignment(id: "CUSTOM_CIRCUIT_\(number)", kind: .circuit, label: "Circuit \(number)"))
        })
    }

    private static func workingDrafts(exercises: [Exercise], drafts: [WorkoutSetDraft]) -> [WorkoutSetDraft] {
        drafts.filter { draft in
            !draft.isWarmUp && exercises.contains { $0.code == draft.exerciseCode && $0.name == draft.exerciseName }
        }
    }
}

// A new plan is created once when Copy Workout is tapped. Its distinct title is
// also required for legacy date/title storage, independent of the fresh UUID.
struct WorkoutHistoryCopyPlan: Identifiable {
    static let focusPrefix = "Copied from "
    let id: UUID
    let workout: Workout
    let session: WorkoutHistorySession
    let confirmedGym: String?

    static func canRepeat(_ session: WorkoutHistorySession) -> Bool {
        session.records.contains(where: isCopyable)
    }

    static func mostRecentCompleted(in history: [WorkoutHistorySession]) -> WorkoutHistorySession? {
        history.lazy.compactMap { session -> (session: WorkoutHistorySession, completedAt: Date)? in
            guard canRepeat(session), let completedAt = session.records.compactMap(\.completedAt).max() else { return nil }
            return (session, completedAt)
        }.max { left, right in
            (left.session.entryDate, left.completedAt, left.session.id)
                < (right.session.entryDate, right.completedAt, right.session.id)
        }?.session
    }

    init(session: WorkoutHistorySession, confirmedGym: String? = nil) {
        let id = UUID()
        self.id = id
        self.session = session
        self.confirmedGym = confirmedGym
        let sourceExercises = Self.copyableExercises(session)
        let exercises = sourceExercises.enumerated().map { index, source in
            Exercise(
                code: source.isCardio ? "CARDIO" : String(format: "CW%02d", index + 1),
                name: source.name,
                prescription: "\(source.records.filter { !$0.isWarmUp }.count) sets",
                rest: ""
            )
        }
        workout = Workout(
            id: id,
            title: "Copy of \(session.workoutTitle.fwbWorkoutDisplayTitle) · \(id.uuidString.prefix(8).lowercased())",
            focus: "\(Self.focusPrefix)\(session.entryDate)",
            format: "custom",
            exercises: exercises
        )
    }

    static func initialGym(for source: WorkoutHistorySession?, defaultGym: String?,
                           confirmedGym: String? = nil) -> (name: String, wasChosen: Bool) {
        if let confirmedGym { return (WorkoutGym.cleaned(confirmedGym) ?? "", true) }
        guard let source else { return (defaultGym ?? "", false) }
        let knownGyms = WorkoutGym.history(recent: [], sessionGyms: source.records.map(\.gymName))
        guard knownGyms.count == 1, let gym = knownGyms.first else { return ("", false) }
        // Treat the gym of the workout the client chose to repeat as explicit.
        // Check-in can still prefill a copy whose source gym is unknown.
        return (gym, true)
    }

    static func referenceHistory(_ history: [WorkoutHistorySession], including source: WorkoutHistorySession?) -> [WorkoutHistorySession] {
        guard let source, !history.contains(where: { $0.id == source.id }) else { return history }
        return history + [source]
    }

    static func seedDrafts(session: WorkoutHistorySession, exercises: [Exercise]) -> [WorkoutSetDraft] {
        zip(copyableExercises(session), exercises).flatMap { source, exercise in
            var workingNumber = 0
            var warmUpNumber = 0
            return source.records.map { record in
                let setNumber: Int
                if record.isWarmUp {
                    warmUpNumber += 1
                    setNumber = WorkoutSetNumber.warmUp(warmUpNumber)
                } else {
                    workingNumber += 1
                    setNumber = workingNumber
                }
                return WorkoutSetDraft(
                    exercise: exercise,
                    setNumber: setNumber,
                    setType: record.resolvedSetType
                )
            }
        }
    }

    static func freshDrafts(_ drafts: [WorkoutSetDraft], exercises: [Exercise]) -> [WorkoutSetDraft] {
        drafts.map { draft in
            let exercise = exercises.first { $0.code == draft.exerciseCode && $0.name == draft.exerciseName }
                ?? Exercise(code: draft.exerciseCode, name: draft.exerciseName)
            return WorkoutSetDraft(
                exercise: exercise,
                setNumber: draft.setNumber,
                weight: draft.weight,
                reps: draft.reps,
                duration: draft.duration,
                notes: draft.notes,
                effortScale: draft.effortScale,
                effort: draft.effort,
                isCompleted: false,
                setType: draft.setType
            )
        }
    }

    private static func isCopyable(_ record: WorkoutHistoryRecord) -> Bool {
        (!record.isCardio || record.resolvedSetType == .timed)
            && record.exerciseCode.caseInsensitiveCompare("WARMUP") != .orderedSame
    }

    private static func copyableExercises(_ session: WorkoutHistorySession) -> [WorkoutHistoryExercise] {
        let records = session.records.filter(isCopyable)
        return WorkoutHistorySession(entryDate: session.entryDate, workoutTitle: session.workoutTitle, records: records).exercises
    }

}


private struct WorkoutLoggerActionSheet<Actions: View>: View {
    let title: String
    var message: String? = nil
    let onCancel: () -> Void
    @ViewBuilder let actions: Actions

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(title)
                    .font(FWBFont.title.weight(.bold))
                    .accessibilityAddTraits(.isHeader)
                if let message {
                    Text(message)
                        .font(FWBFont.body)
                        .fixedSize(horizontal: false, vertical: true)
                }
                actions
                Button("Cancel", role: .cancel, action: onCancel)
                    .buttonStyle(WorkoutLoggerSheetButtonStyle())
                    .accessibilityIdentifier("workout.cancelActionSheet")
            }
            .foregroundStyle(Color.fwbInk)
            .padding(20)
            .padding(.top, 8)
        }
        .background(Color.fwbBackground.ignoresSafeArea())
        .presentationBackground(Color.fwbBackground)
        .presentationDragIndicator(.visible)
    }
}

private struct WorkoutLoggerSheetButtonStyle: ButtonStyle {
    enum Kind { case normal, destructive, primary }
    var kind: Kind = .normal

    func makeBody(configuration: Configuration) -> some View {
        let foreground: Color = switch kind {
        case .normal: .fwbInk
        case .destructive: .fwbRed
        case .primary: .fwbBrandPrimaryInk
        }
        let fill: Color = switch kind {
        case .normal: .fwbCard
        case .destructive: .fwbBackground
        case .primary: .fwbAccentFill
        }
        configuration.label
            .font(FWBFont.body.weight(.semibold))
            .foregroundStyle(foreground)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: 44)
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
            .background(fill, in: RoundedRectangle(cornerRadius: 12))
            .overlay {
                if configuration.isPressed || kind == .destructive {
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(foreground, lineWidth: configuration.isPressed ? 2 : 1)
                }
            }
            .contentShape(Rectangle())
    }
}
