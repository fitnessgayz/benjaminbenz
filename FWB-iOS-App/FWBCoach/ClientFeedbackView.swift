import ImageIO
import MessageUI
import PhotosUI
import SwiftUI

struct ClientFeedbackView: View {
    @Environment(\.openURL) private var openURL
    @State private var details = ""
    @State private var selectedPhotos: [PhotosPickerItem] = []
    @State private var preparedPhotos: [PhotosPickerItem] = []
    @State private var screenshots: [Data] = []
    @State private var sheet: DeliverySheet?
    @State private var photoError: String?
    @State private var deliveryStatus: String?

    private enum DeliverySheet: String, Identifiable {
        case mail, share
        var id: String { rawValue }
    }

    private let subject = "GRUNTR bug or suggestion"
    private var message: String { details.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isPreparingPhotos: Bool { selectedPhotos != preparedPhotos }

    private var reportBody: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Unknown"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "Unknown"
        return "\(message)\n\nGRUNTR \(version) (\(build)) · iOS \(UIDevice.current.systemVersion)"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Tell us what happened or what you’d like to see in GRUNTR. A screenshot can help us understand the issue.")
                    .font(FWBFont.body)
                    .foregroundStyle(Color.fwbMuted)

                VStack(alignment: .leading, spacing: 8) {
                    Text("Details")
                        .font(FWBFont.headline)
                    TextEditor(text: $details)
                        .font(FWBFont.body)
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 150)
                        .padding(8)
                        .fwbCardSurface()
                        .accessibilityLabel("Details")
                        .accessibilityIdentifier("feedback.details")
                }

                attachments

                Button("Continue to email", action: prepareDelivery)
                    .buttonStyle(FWBPrimaryButtonStyle())
                    .disabled(message.isEmpty || isPreparingPhotos)
                    .accessibilityIdentifier("feedback.continueToEmail")
                Text("Your report opens in an email draft with your app version. You can review it before sending.")
                    .font(FWBFont.footnote)
                    .foregroundStyle(Color.fwbMuted)
                if let deliveryStatus {
                    Text(deliveryStatus)
                        .font(FWBFont.footnote)
                        .foregroundStyle(Color.fwbWarmWhite)
                        .accessibilityAddTraits(.updatesFrequently)
                }
            }
            .foregroundStyle(Color.fwbWarmWhite)
            .padding(FWBLayout.pagePadding)
            .frame(maxWidth: 580)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color.fwbBackground.ignoresSafeArea())
        .fwbInlinePageTitle(Text("Report a bug or suggestion"))
        .task(id: selectedPhotos) { await prepareScreenshots(from: selectedPhotos) }
        .sheet(item: $sheet) { delivery in
            switch delivery {
            case .mail:
                FeedbackMailComposer(subject: subject, body: reportBody, screenshots: screenshots, onFinish: finishMail)
            case .share:
                FeedbackShareSheet(message: "To: \(AppConfiguration.supportEmail)\nSubject: \(subject)\n\n\(reportBody)",
                                   screenshots: screenshots)
            }
        }
    }

    private var attachments: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Screenshots (optional)")
                .font(FWBFont.headline)
            PhotosPicker(selection: $selectedPhotos, maxSelectionCount: 3, matching: .images) {
                Label(screenshots.isEmpty ? "Add screenshots" : "Change screenshots", systemImage: "photo.badge.plus")
            }
            .buttonStyle(FWBSecondaryButtonStyle(accent: .fwbActionTint))

            if isPreparingPhotos {
                ProgressView("Preparing screenshots…")
            } else if !screenshots.isEmpty {
                Text("Screenshots attached: \(screenshots.count)")
                    .font(FWBFont.footnote)
                    .foregroundStyle(Color.fwbMuted)
                Button("Remove screenshots", role: .destructive) { selectedPhotos = [] }
                    .font(FWBFont.subheadline)
                    .frame(minHeight: 44)
            }
            if let photoError {
                Text(photoError)
                    .font(FWBFont.footnote)
                    .foregroundStyle(Color.fwbMuted)
            }
        }
    }

    private func prepareScreenshots(from selection: [PhotosPickerItem]) async {
        var images: [Data] = []
        for item in selection {
            guard !Task.isCancelled else { return }
            if let data = try? await item.loadTransferable(type: Data.self),
               let jpeg = Self.screenshotJPEG(from: data) {
                images.append(jpeg)
            }
        }
        guard !Task.isCancelled, selection == selectedPhotos else { return }
        screenshots = images
        photoError = images.count == selection.count ? nil : "Some screenshots couldn’t be attached. You can select them again or continue."
        preparedPhotos = selection
    }

    private nonisolated static func screenshotJPEG(from data: Data) -> Data? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        let thumbnailOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1600
        ]
        // Encode the image pixels without carrying over photo library metadata.
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary) else { return nil }
        return UIImage(cgImage: image).jpegData(compressionQuality: 0.85)
    }

    private func prepareDelivery() {
        deliveryStatus = nil
        if MFMailComposeViewController.canSendMail() {
            sheet = .mail
            return
        }

        var email = URLComponents(url: AppConfiguration.supportURL, resolvingAgainstBaseURL: false)
        email?.queryItems = [URLQueryItem(name: "subject", value: subject), URLQueryItem(name: "body", value: reportBody)]
        if screenshots.isEmpty, let url = email?.url, url.absoluteString.utf8.count <= 2_000 {
            openURL(url) { accepted in
                if !accepted { shareReport() }
            }
        } else {
            shareReport()
        }
    }

    private func shareReport() {
        deliveryStatus = "Choose an email app in the share sheet and send your report to \(AppConfiguration.supportEmail)."
        sheet = .share
    }

    private func finishMail(_ result: MFMailComposeResult) {
        sheet = nil
        switch result {
        case .sent:
            details = ""
            selectedPhotos = []
            deliveryStatus = "Thanks. Your report was sent."
        case .failed:
            deliveryStatus = "The email couldn’t be sent. Your report is still here so you can try again."
        default:
            break
        }
    }
}

private struct FeedbackMailComposer: UIViewControllerRepresentable {
    let subject: String
    let body: String
    let screenshots: [Data]
    let onFinish: (MFMailComposeResult) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    func makeUIViewController(context: Context) -> MFMailComposeViewController {
        let composer = MFMailComposeViewController()
        composer.mailComposeDelegate = context.coordinator
        composer.setToRecipients([AppConfiguration.supportEmail])
        composer.setSubject(subject)
        composer.setMessageBody(body, isHTML: false)
        for (index, screenshot) in screenshots.enumerated() {
            composer.addAttachmentData(screenshot, mimeType: "image/jpeg", fileName: "GRUNTR-screenshot-\(index + 1).jpg")
        }
        return composer
    }

    func updateUIViewController(_ composer: MFMailComposeViewController, context: Context) {}

    final class Coordinator: NSObject, MFMailComposeViewControllerDelegate {
        let onFinish: (MFMailComposeResult) -> Void

        init(onFinish: @escaping (MFMailComposeResult) -> Void) { self.onFinish = onFinish }

        func mailComposeController(_ controller: MFMailComposeViewController,
                                   didFinishWith result: MFMailComposeResult, error: Error?) {
            onFinish(result)
        }
    }
}

private struct FeedbackShareSheet: UIViewControllerRepresentable {
    let message: String
    let screenshots: [Data]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        var items: [Any] = [message]
        items.append(contentsOf: screenshots.compactMap { UIImage(data: $0) })
        return UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

#Preview {
    NavigationStack { ClientFeedbackView() }
}
