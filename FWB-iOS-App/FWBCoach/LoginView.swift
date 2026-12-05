import SwiftUI

struct LoginView: View {
    private enum Field: Hashable {
        case email
        case password
    }

    @ObservedObject var sessionStore: SessionStore
    @ObservedObject private var rememberedProfile: RememberedProfileStore
    @AppStorage(AuthSessionPreference.keepSignedInKey) private var keepSignedIn = true
    @State private var email = ""
    @State private var password = ""
    @State private var isPresentingSignUp = false
    @State private var forgetError: String?
    @FocusState private var focusedField: Field?

    @MainActor
    init(sessionStore: SessionStore, rememberedProfile: RememberedProfileStore? = nil) {
        self.sessionStore = sessionStore
        self.rememberedProfile = rememberedProfile ?? .shared
    }

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    brandHeader
                    credentialForm
                    accountLinks
                    Spacer(minLength: 8)
                    webAccess
                }
                .padding(.horizontal, 24)
                .padding(.top, 26)
                .padding(.bottom, 12)
                .frame(maxWidth: 448, minHeight: geometry.size.height, alignment: .topLeading)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .background(Color.fwbCanvas.ignoresSafeArea())
        .foregroundStyle(Color.fwbInk)
        .tint(Color.fwbFocus)
        .sheet(isPresented: $isPresentingSignUp) {
            NavigationStack { ClientSignupRequestView() }
                .tint(Color.fwbFocus)
                .preferredColorScheme(.dark)
        }
        .preferredColorScheme(.dark)
    }

    private var brandHeader: some View {
        HStack(spacing: 10) {
            FWBMark(size: 42).accessibilityHidden(true)
            Text(FWBBrand.productName)
                .font(.title2.weight(.heavy))
                .tracking(1.6)
            Spacer(minLength: 0)
            if rememberedProfile.profile != nil {
                Menu {
                    Button("Use another account", systemImage: "person.crop.circle") {
                        forgetError = nil
                        prepareCredentials(email: "", focus: .email)
                    }
                    .accessibilityIdentifier("login.anotherAccount")

                    Button("Forget this profile on this device", systemImage: "trash", role: .destructive) {
                        forgetProfile()
                    }
                    .accessibilityIdentifier("login.forgetProfile")
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Color.fwbTextMuted)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .disabled(sessionStore.isSubmitting)
                .accessibilityLabel("Account options")
                .accessibilityIdentifier("login.accountOptions")
            }
        }
    }

    private var credentialForm: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Sign in")
                .fwbPageTitleHighlight()
                .font(.largeTitle.weight(.bold))
                .padding(.bottom, 3)
                .accessibilityAddTraits(.isHeader)

            labeledField("Email", field: .email) {
                TextField("Email", text: $email, prompt: Text(verbatim: "you@example.com").foregroundStyle(Color.fwbTextMuted))
                    .textContentType(.emailAddress)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($focusedField, equals: .email)
                    .submitLabel(.next)
                    .onSubmit { focusedField = .password }
                    .accessibilityLabel("Email")
                    .accessibilityIdentifier("login.email")
            }

            labeledField("Password", field: .password) {
                SecureField("Password", text: $password, prompt: Text("Enter your password").foregroundStyle(Color.fwbTextMuted))
                    .textContentType(.password)
                    .focused($focusedField, equals: .password)
                    .submitLabel(.go)
                    .onSubmit { signIn() }
                    .accessibilityLabel("Password")
                    .accessibilityIdentifier("login.password")
            }

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) {
                    persistenceToggle
                    resetButton
                }
                .fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: 0) {
                    persistenceToggle
                    resetButton
                }
            }

            if let message = forgetError ?? sessionStore.message {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(forgetError == nil ? Color.fwbTextMuted : Color.fwbRed)
                    .accessibilityAddTraits(.updatesFrequently)
                    .accessibilityIdentifier("login.message")
            }

            if sessionStore.canRetryAccess {
                Button("Retry access") {
                    focusedField = nil
                    Task { await sessionStore.retryAccess() }
                }
                .font(.subheadline.weight(.bold))
                .frame(minHeight: 44)
                .disabled(sessionStore.isSubmitting)
                .accessibilityIdentifier("login.retry-access")
            }

            Button(action: signIn) {
                HStack(spacing: 8) {
                    if sessionStore.isSubmitting {
                        ProgressView()
                            .tint(Color.fwbBrandPrimaryInk)
                            .accessibilityHidden(true)
                    }
                    Text(sessionStore.isSubmitting ? "Signing in…" : "Sign in")
                }
            }
            .buttonStyle(FWBPrimaryButtonStyle())
            .disabled(sessionStore.isSubmitting)
            .accessibilityIdentifier("login.submit")
        }
    }

    private var persistenceToggle: some View {
        Toggle("Keep me signed in", isOn: $keepSignedIn)
            .font(.footnote)
            .tint(Color.fwbActionTint)
            .frame(minHeight: 44)
            .disabled(sessionStore.isSubmitting)
            .accessibilityIdentifier("login.keepSignedIn")
    }

    private var resetButton: some View {
        Button("Forgot password?") {
            forgetError = nil
            focusedField = nil
            Task { await sessionStore.sendPasswordReset(email: email) }
        }
        .font(.footnote.weight(.semibold))
        .frame(minHeight: 44)
        .disabled(sessionStore.isSubmitting)
        .accessibilityIdentifier("login.reset")
    }

    private var accountLinks: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 20) { accountActions }
                .fixedSize(horizontal: true, vertical: false)
            VStack(spacing: 0) { accountActions }
        }
        .font(.subheadline.weight(.semibold))
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .disabled(sessionStore.isSubmitting)
    }

    @ViewBuilder
    private var accountActions: some View {
        if let profile = rememberedProfile.profile {
            let firstName = profile.displayName?.split(whereSeparator: \.isWhitespace).first
            Button(firstName.map { "Continue as \($0)" } ?? "Use saved account") {
                forgetError = nil
                prepareCredentials(email: profile.email, focus: .password)
            }
            .frame(minHeight: 44)
            .accessibilityHint("Fills in your saved email.")
            .accessibilityIdentifier("login.profile")
        }

        Button("Sign up") {
            focusedField = nil
            isPresentingSignUp = true
        }
        .frame(minHeight: 44)
        .accessibilityIdentifier("login.signUp")
    }

    private var webAccess: some View {
        Link(destination: AppConfiguration.clientWebPortalURL) {
            Label("Use \(FWBBrand.productName) on the web", systemImage: "globe")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color.fwbTextMuted)
                .multilineTextAlignment(.center)
                .frame(minHeight: 44)
        }
        .frame(maxWidth: .infinity)
    }

    private func labeledField<Content: View>(
        _ title: String, field: Field, @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .accessibilityHidden(true)
            content()
                .font(.body)
                .textFieldStyle(.plain)
                .padding(.horizontal, 13)
                .padding(.vertical, 11)
                .frame(minHeight: 50)
                .background(Color.fwbSurfaceSoft, in: RoundedRectangle(cornerRadius: 12))
                .overlay {
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(focusedField == field ? Color.fwbFocus : Color.fwbInputBorder, lineWidth: 1)
                        .allowsHitTesting(false)
                }
                .disabled(sessionStore.isSubmitting)
        }
    }

    private func prepareCredentials(email: String, focus: Field) {
        self.email = email
        password = ""
        sessionStore.message = nil
        focusedField = focus
    }

    private func forgetProfile() {
        let cachedEmail = rememberedProfile.profile?.email
        let didForget = rememberedProfile.forget()
        if email == cachedEmail { prepareCredentials(email: "", focus: .email) }
        forgetError = didForget ? nil : "This profile could not be removed from this device. Please try again."
    }

    private func signIn() {
        guard !sessionStore.isSubmitting else { return }
        forgetError = nil
        focusedField = nil
        Task {
            await sessionStore.signIn(email: email, password: password, intent: .client, keepSignedIn: keepSignedIn)
        }
    }
}

struct ClientSignupRequest: Encodable {
    let name: String
    let email: String
    let phone: String
    let goals: String

    init(name: String, email: String, phone: String, goals: String) {
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.email = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        self.phone = phone.trimmingCharacters(in: .whitespacesAndNewlines)
        self.goals = goals.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var isValid: Bool {
        (2...120).contains(name.count) && email.count <= 180 &&
        email.range(of: #"^[^\s@]+@[^\s@]+\.[^\s@]+$"#, options: .regularExpression) != nil &&
        phone.count <= 60 && goals.count <= 2000
    }
}

struct ClientSignupService {
    private struct Response: Decodable { let error: String? }

    var session: URLSession = .shared
    var endpoint = AppConfiguration.supabaseURL.appendingPathComponent("functions/v1/request-client-access")
    var apiKey = AppConfiguration.supabasePublishableKey

    func submit(_ signup: ClientSignupRequest) async throws {
        guard signup.isValid else { throw SignupError.invalidDetails }
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue(apiKey, forHTTPHeaderField: "apikey")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(signup)
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let detail = try? JSONDecoder().decode(Response.self, from: data)
            throw SignupError.server(detail?.error ?? "Could not send your request. Please try again.")
        }
    }

    enum SignupError: LocalizedError {
        case invalidDetails
        case server(String)

        var errorDescription: String? {
            switch self {
            case .invalidDetails: "Add your name and a valid email."
            case .server(let message): message
            }
        }
    }
}

private struct ClientSignupRequestView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var email = ""
    @State private var phone = ""
    @State private var goals = ""
    @State private var isSubmitting = false
    @State private var isSubmitted = false
    @State private var errorMessage: String?

    var body: some View {
        ZStack {
            Color.fwbCanvas.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    FWBMark(size: 64)
                    Text(isSubmitted ? "Request received" : "Sign up for \(FWBBrand.productName)")
                        .font(FWBFont.title2.weight(.black))
                        .foregroundStyle(Color.fwbWarmWhite)
                    Text(isSubmitted
                         ? "Benjamin will review your request. If approved, you’ll get an email with a secure link to set up your account."
                         : "Tell Benjamin a little about yourself. He’ll review your request before you get access to the app.")
                        .font(FWBFont.subheadline)
                        .foregroundStyle(Color.fwbMuted)

                    if isSubmitted {
                        Button("Done") { dismiss() }
                            .buttonStyle(FWBPrimaryButtonStyle())
                    } else {
                        VStack(spacing: 12) {
                            TextField("Name", text: $name, prompt: Text("Name").foregroundStyle(Color.fwbTextMuted))
                                .textContentType(.name)
                                .accessibilityIdentifier("signup.name")
                            TextField("Email", text: $email, prompt: Text("Email").foregroundStyle(Color.fwbTextMuted))
                                .textContentType(.emailAddress)
                                .keyboardType(.emailAddress)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .accessibilityIdentifier("signup.email")
                            TextField("Phone (optional)", text: $phone, prompt: Text("Phone (optional)").foregroundStyle(Color.fwbTextMuted))
                                .textContentType(.telephoneNumber)
                                .keyboardType(.phonePad)
                                .accessibilityIdentifier("signup.phone")
                            TextField(
                                "What are your goals? (optional)",
                                text: $goals,
                                prompt: Text("What are your goals? (optional)").foregroundStyle(Color.fwbTextMuted),
                                axis: .vertical
                            )
                                .lineLimit(3...5)
                                .accessibilityIdentifier("signup.goals")
                        }
                        .textFieldStyle(FWBTextFieldStyle())

                        if let errorMessage {
                            Text(errorMessage)
                                .font(FWBFont.footnote)
                                .foregroundStyle(Color.fwbRed)
                        }

                        Button {
                            Task { await submit() }
                        } label: {
                            if isSubmitting { ProgressView().tint(.black) }
                            else { Text("Send sign-up request") }
                        }
                        .buttonStyle(FWBPrimaryButtonStyle())
                        .disabled(isSubmitting)
                        .accessibilityIdentifier("signup.submit")
                    }
                }
                .padding(24)
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
            }
        }
        .fwbInlinePageTitle(Text("Sign up"))
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Close") { dismiss() }.disabled(isSubmitting)
            }
        }
        .interactiveDismissDisabled(isSubmitting)
    }

    private func submit() async {
        let signup = ClientSignupRequest(name: name, email: email, phone: phone, goals: goals)
        guard signup.isValid else {
            errorMessage = "Add your name and a valid email."
            return
        }
        isSubmitting = true
        errorMessage = nil
        defer { isSubmitting = false }
        do {
            try await ClientSignupService().submit(signup)
            isSubmitted = true
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct PasswordChangeView: View {
    @ObservedObject var sessionStore: SessionStore
    let isRecovery: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var confirmation = ""
    @FocusState private var focusedField: Field?

    private enum Field { case password, confirmation }

    init(sessionStore: SessionStore, isRecovery: Bool = false) {
        self.sessionStore = sessionStore
        self.isRecovery = isRecovery
    }

    var body: some View {
        ZStack {
            Color.fwbBackground.ignoresSafeArea()
            ScrollView {
                VStack(spacing: 24) {
                    VStack(spacing: 10) {
                        if isRecovery {
                            FWBMark(size: 64).accessibilityHidden(true)
                        } else {
                            Image(systemName: "key.fill")
                                .font(.system(size: 32, weight: .bold))
                                .foregroundStyle(Color.black)
                                .frame(width: 64, height: 64)
                                .background(Color.fwbAccentFill, in: Circle())
                        }
                        Text(isRecovery ? "Choose a new password" : "Change your password")
                            .font(FWBFont.title2.weight(.black))
                            .foregroundStyle(Color.fwbWarmWhite)
                        Text(isRecovery
                             ? "Create a new password before returning to your account."
                             : "Your new password will work in both the app and on the web.")
                            .font(FWBFont.subheadline)
                            .foregroundStyle(Color.fwbMuted)
                            .multilineTextAlignment(.center)
                    }

                    VStack(spacing: 16) {
                        SecureField("New password", text: $password, prompt: Text("New password").foregroundStyle(Color.fwbTextMuted))
                            .textContentType(.newPassword)
                            .focused($focusedField, equals: .password)
                            .submitLabel(.next)
                            .onSubmit { focusedField = .confirmation }
                            .accessibilityIdentifier("password.new")
                        SecureField(
                            "Confirm new password",
                            text: $confirmation,
                            prompt: Text("Confirm new password").foregroundStyle(Color.fwbTextMuted)
                        )
                            .textContentType(.newPassword)
                            .focused($focusedField, equals: .confirmation)
                            .submitLabel(.done)
                            .onSubmit { updatePassword() }
                            .accessibilityIdentifier("password.confirmation")
                    }
                    .textFieldStyle(FWBTextFieldStyle())

                    if let message = sessionStore.passwordMessage {
                        Text(message)
                            .font(FWBFont.footnote)
                            .foregroundStyle(message.contains("updated") ? Color.fwbLime : Color.fwbRed)
                            .multilineTextAlignment(.center)
                            .accessibilityIdentifier("password.message")
                    }

                    Button(action: updatePassword) {
                        HStack {
                            if sessionStore.isSubmitting { ProgressView().tint(.black) }
                            Text(sessionStore.isSubmitting ? "Updating…" : "Update password")
                        }
                    }
                    .buttonStyle(FWBPrimaryButtonStyle())
                    .disabled(sessionStore.isSubmitting)
                    .accessibilityIdentifier("password.submit")
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 36)
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
            }
            .observesClientTabDockScroll()
            .scrollDismissesKeyboard(.interactively)
        }
        .fwbInlinePageTitle(Text(isRecovery ? "Reset password" : "Password & Security"))
        .toolbarBackground(Color.fwbBackground, for: .navigationBar)
        .preferredColorScheme(isRecovery ? .dark : nil)
        .interactiveDismissDisabled(sessionStore.isSubmitting)
        .onAppear { sessionStore.clearPasswordMessage() }
    }

    private func updatePassword() {
        focusedField = nil
        Task {
            let didUpdate = await sessionStore.changePassword(
                password,
                confirmation: confirmation,
                isRecovery: isRecovery
            )
            if didUpdate, !isRecovery { dismiss() }
        }
    }
}

#Preview {
    LoginView(sessionStore: SessionStore())
}

#if DEBUG
/// Synthetic, local-only state for verifying profile entry without a live login.
struct ProfileLoginAuditView: View {
    @StateObject private var sessionStore = SessionStore()
    @StateObject private var rememberedProfile: RememberedProfileStore

    init() {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("fwb-profile-login-audit-\(UUID().uuidString).json")
        let store = RememberedProfileStore(fileURL: url)
        store.remember(
            account: SignedInAccount(
                id: UUID(uuidString: "A11D17A0-0000-4000-8000-000000000002")!,
                email: "preview.client@example.com"
            ), displayName: "Alex"
        )
        _rememberedProfile = StateObject(wrappedValue: store)
    }

    var body: some View {
        LoginView(sessionStore: sessionStore, rememberedProfile: rememberedProfile)
    }
}
#endif
