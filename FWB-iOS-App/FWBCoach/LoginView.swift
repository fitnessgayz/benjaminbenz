import SwiftUI

/// A remembered photo is only a shortcut to the credential form. Authentication
/// and the persisted session remain owned by SessionStore and the system Keychain.
struct LoginView: View {
    private struct SignInDestination: Identifiable {
        let id = UUID()
        let email: String
    }

    @ObservedObject var sessionStore: SessionStore
    @ObservedObject private var rememberedProfile: RememberedProfileStore
    @State private var destination: SignInDestination?
    @State private var isPresentingSignUp = false
    @State private var forgetError: String?

    @MainActor
    init(sessionStore: SessionStore, rememberedProfile: RememberedProfileStore? = nil) {
        self.sessionStore = sessionStore
        self.rememberedProfile = rememberedProfile ?? .shared
    }

    var body: some View {
        ZStack {
            FasciaBackground()
            ScrollView {
                VStack(spacing: 28) {
                    VStack(spacing: 12) {
                        FWBMark(size: 60).accessibilityHidden(true)
                        Text(FWBBrand.productName)
                            .font(FWBFont.title2.weight(.black))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .foregroundStyle(Color.fwbWarmWhite)
                        Text("Train with intention. Feel your progress.")
                            .font(FWBFont.subheadline)
                            .foregroundStyle(Color.fwbMuted)
                    }
                    .accessibilityElement(children: .combine)

                    VStack(spacing: 22) {
                        VStack(spacing: 7) {
                            Text(rememberedProfile.profile == nil ? "Welcome to \(FWBBrand.productName)" : "Welcome back")
                                .font(FWBFont.title2.weight(.bold))
                            Text(rememberedProfile.profile == nil ? "Sign in or request a new account." : "Tap your photo to sign in.")
                                .font(FWBFont.subheadline)
                                .foregroundStyle(Color.fwbMuted)
                        }

                        Button {
                            openSignIn(email: rememberedProfile.profile?.email ?? "")
                        } label: {
                            VStack(spacing: 14) {
                                ZStack(alignment: .bottomTrailing) {
                                    ProfilePhotoAvatar(data: rememberedProfile.profile?.photoData, size: 112)
                                    Image(systemName: "arrow.right")
                                        .font(FWBFont.body.weight(.bold))
                                        .foregroundStyle(Color.black)
                                        .frame(width: 34, height: 34)
                                        .background(Color.fwbAccentFill, in: Circle())
                                        .overlay { Circle().stroke(Color.fwbCard, lineWidth: 3) }
                                }
                                if let profile = rememberedProfile.profile {
                                    VStack(spacing: 4) {
                                        if let name = profile.displayName, !name.isEmpty {
                                            Text(name).font(FWBFont.headline.weight(.bold))
                                        }
                                        Text(profile.email)
                                            .font(FWBFont.subheadline)
                                            .foregroundStyle(Color.fwbMuted)
                                            .lineLimit(2)
                                    }
                                }
                                Text("Sign in")
                                    .font(FWBFont.headline.weight(.bold))
                                    .foregroundStyle(Color.fwbLime)
                            }
                            .frame(maxWidth: .infinity)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Sign in with your profile")
                        .accessibilityValue(rememberedProfile.profile?.email ?? "Client account")
                        .accessibilityHint("Opens the sign-in form.")
                        .accessibilityIdentifier("login.profile")

                        Text("You’ll stay signed in between visits.")
                            .font(FWBFont.footnote)
                            .foregroundStyle(Color.fwbMuted)
                    }
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Color.fwbWarmWhite)
                    .fwbCard(backgroundOpacity: 0.4)

                    Button("Sign up") { isPresentingSignUp = true }
                        .buttonStyle(FWBSecondaryButtonStyle())
                        .accessibilityIdentifier("login.signUp")

                    if rememberedProfile.profile != nil {
                        VStack(spacing: 18) {
                            Button("Use another account") { openSignIn(email: "") }
                                .font(FWBFont.subheadline.weight(.semibold))
                                .foregroundStyle(Color.fwbLime)
                                .accessibilityIdentifier("login.anotherAccount")
                            Button("Forget this profile on this device") {
                                forgetError = rememberedProfile.forget() ? nil
                                    : "This profile could not be removed from this device. Please try again."
                            }
                            .font(FWBFont.footnote)
                            .foregroundStyle(Color.fwbMuted)
                            .accessibilityIdentifier("login.forgetProfile")
                        }
                    }

                    if let forgetError {
                        Text(forgetError)
                            .font(FWBFont.footnote)
                            .foregroundStyle(Color.fwbRed)
                            .multilineTextAlignment(.center)
                    }

                    if destination == nil, let message = sessionStore.message {
                        Text(message)
                            .font(FWBFont.footnote)
                            .foregroundStyle(Color.fwbMuted)
                            .multilineTextAlignment(.center)
                    }
                    if sessionStore.canRetryAccess {
                        Button("Retry access") { Task { await sessionStore.retryAccess() } }
                            .font(FWBFont.subheadline.weight(.bold))
                            .foregroundStyle(Color.fwbLime)
                            .disabled(sessionStore.isSubmitting)
                            .accessibilityIdentifier("login.retry-access")
                    }

                    Link(destination: AppConfiguration.clientWebPortalURL) {
                        Label("Use \(FWBBrand.productName) on the web", systemImage: "globe")
                            .font(FWBFont.footnote.weight(.semibold))
                            .foregroundStyle(Color.fwbMuted)
                    }
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 36)
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
            }
        }
        .sheet(item: $destination) { destination in
            NavigationStack {
                CredentialsLoginView(sessionStore: sessionStore, initialEmail: destination.email)
            }
            .tint(Color.fwbLime)
        }
        .sheet(isPresented: $isPresentingSignUp) {
            NavigationStack { ClientSignupRequestView() }
                .tint(Color.fwbLime)
        }
    }

    private func openSignIn(email: String) {
        sessionStore.message = nil
        destination = SignInDestination(email: email)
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
            FasciaBackground()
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
                            TextField("Name", text: $name)
                                .textContentType(.name)
                                .accessibilityIdentifier("signup.name")
                            TextField("Email", text: $email)
                                .textContentType(.emailAddress)
                                .keyboardType(.emailAddress)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .accessibilityIdentifier("signup.email")
                            TextField("Phone (optional)", text: $phone)
                                .textContentType(.telephoneNumber)
                                .keyboardType(.phonePad)
                                .accessibilityIdentifier("signup.phone")
                            TextField("What are your goals? (optional)", text: $goals, axis: .vertical)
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
        .navigationTitle("Sign up")
        .navigationBarTitleDisplayMode(.inline)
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
                        Image(systemName: "key.fill")
                            .font(.system(size: 32, weight: .bold))
                            .foregroundStyle(Color.black)
                            .frame(width: 64, height: 64)
                            .background(Color.fwbAccentFill, in: Circle())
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
                        SecureField("New password", text: $password)
                            .textContentType(.newPassword)
                            .focused($focusedField, equals: .password)
                            .submitLabel(.next)
                            .onSubmit { focusedField = .confirmation }
                            .accessibilityIdentifier("password.new")
                        SecureField("Confirm new password", text: $confirmation)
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
            .scrollDismissesKeyboard(.interactively)
        }
        .navigationTitle(isRecovery ? "Reset password" : "Password")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Color.fwbBackground, for: .navigationBar)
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

private struct CredentialsLoginView: View {
    private enum Field: Hashable {
        case email
        case password
    }

    @ObservedObject var sessionStore: SessionStore
    @AppStorage(AuthSessionPreference.keepSignedInKey) private var keepSignedIn = true
    @Environment(\.dismiss) private var dismiss
    @State private var email = ""
    @State private var password = ""
    @FocusState private var focusedField: Field?

    private var gold: Color { .fwbBrandPrimary }
    private var cardColor: Color { Color(red: 0.09, green: 0.09, blue: 0.10) }
    private var fieldColor: Color { Color(red: 0.045, green: 0.045, blue: 0.05) }
    private var supportingText: Color { Color(white: 0.73) }
    private var borderColor: Color { Color(white: 0.43) }

    init(sessionStore: SessionStore, initialEmail: String) {
        self.sessionStore = sessionStore
        _email = State(initialValue: initialEmail)
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            RadialGradient(
                colors: [gold.opacity(0.17), gold.opacity(0.045), .clear],
                center: .top, startRadius: 1, endRadius: 270
            )
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)

            ScrollView {
                VStack(spacing: 22) {
                    brandHeader
                    loginForm
                    webAccess
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 24)
                .frame(maxWidth: 480)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .foregroundStyle(Color.white)
        .tint(gold)
        .environment(\.colorScheme, .dark)
        .navigationTitle("Sign in")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .toolbarBackground(Color.black, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Close") { dismiss() }
                    .disabled(sessionStore.isSubmitting)
                    .accessibilityIdentifier("login.close")
            }
        }
        .interactiveDismissDisabled(sessionStore.isSubmitting)
    }

    private var brandHeader: some View {
        VStack(spacing: 7) {
            FWBMark(size: 72).accessibilityHidden(true)

            Text(FWBBrand.productName)
                .font(.largeTitle.weight(.black))
                .tracking(2)
                .foregroundStyle(Color.white)

            Text("Train with intention.")
                .font(.subheadline)
                .foregroundStyle(supportingText)
        }
        .multilineTextAlignment(.center)
        .accessibilityElement(children: .combine)
    }

    private var loginForm: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Sign in")
                    .font(.title2.weight(.bold))
                    .accessibilityAddTraits(.isHeader)

                Text("Use the same email and password as the web app.")
                    .font(.subheadline)
                    .foregroundStyle(supportingText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(spacing: 13) {
                labeledField("Email", field: .email) {
                    TextField("Email", text: $email, prompt: Text("you@example.com").foregroundStyle(supportingText))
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
                    SecureField("Password", text: $password, prompt: Text("Enter your password").foregroundStyle(supportingText))
                        .textContentType(.password)
                        .focused($focusedField, equals: .password)
                        .submitLabel(.go)
                        .onSubmit { signIn() }
                        .accessibilityLabel("Password")
                        .accessibilityIdentifier("login.password")
                }
            }

            Toggle(isOn: $keepSignedIn) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Keep me signed in")
                        .font(.subheadline.weight(.semibold))
                    Text("Recommended on your personal iPhone.")
                        .font(.caption)
                        .foregroundStyle(supportingText)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .tint(gold)
            .accessibilityIdentifier("login.keepSignedIn")

            if let message = sessionStore.message {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(message.contains("sent") ? gold : Color(red: 1, green: 0.56, blue: 0.56))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.updatesFrequently)
                    .accessibilityIdentifier("login.message")
            }

            if sessionStore.canRetryAccess {
                Button("Retry access") { Task { await sessionStore.retryAccess() } }
                    .font(.subheadline.weight(.bold))
                    .frame(minHeight: 44)
                    .disabled(sessionStore.isSubmitting)
                    .accessibilityIdentifier("login.retry-access")
            }

            Button(action: signIn) {
                HStack(spacing: 8) {
                    if sessionStore.isSubmitting {
                        ProgressView()
                            .tint(.black)
                            .accessibilityHidden(true)
                    }
                    Text(sessionStore.isSubmitting ? "Signing in…" : "Sign in")
                }
            }
            .buttonStyle(FWBPrimaryButtonStyle())
            .disabled(sessionStore.isSubmitting)
            .accessibilityIdentifier("login.submit")

            Button("Forgot password?") {
                focusedField = nil
                Task { await sessionStore.sendPasswordReset(email: email) }
            }
            .font(.subheadline.weight(.semibold))
            .disabled(sessionStore.isSubmitting)
            .frame(maxWidth: .infinity, minHeight: 44)
            .accessibilityIdentifier("login.reset")
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardColor, in: RoundedRectangle(cornerRadius: 22))
        .overlay {
            RoundedRectangle(cornerRadius: 22).strokeBorder(borderColor, lineWidth: 1)
                .allowsHitTesting(false)
        }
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
                .background(fieldColor, in: RoundedRectangle(cornerRadius: 12))
                .overlay {
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(focusedField == field ? gold : borderColor, lineWidth: 1)
                        .allowsHitTesting(false)
                }
        }
    }

    private var webAccess: some View {
        Link(destination: AppConfiguration.clientWebPortalURL) {
            Label("Use \(FWBBrand.productName) on the web", systemImage: "globe")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(supportingText)
                .multilineTextAlignment(.center)
                .frame(minHeight: 44)
        }
    }

    private func signIn() {
        guard !sessionStore.isSubmitting else { return }
        focusedField = nil
        Task {
            await sessionStore.signIn(
                email: email,
                password: password,
                intent: .client,
                keepSignedIn: keepSignedIn
            )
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
            .preferredColorScheme(.light)
    }
}
#endif
