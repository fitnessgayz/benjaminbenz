import Foundation
import Supabase

enum AppConfiguration {
    static let requiredAccountRole: AccountRole = .client
    static let supabaseURL = URL(string: "https://qukdfjeupjhpthfbaonv.supabase.co")!
    static let supabasePublishableKey = "sb_publishable_qeOpd7yy_l0K2iwm7ri6VA_EqD7NOjy"
    static let coachEmail = "benjaminbenz.fit@gmail.com"

    static let clientWebPortalURL = URL(string: "https://benjaminbenz.com/client-dashboard.html")!
    static let publicWebsiteURL = URL(string: "https://gruntr.app/")!
    static let passwordResetURL = URL(string: "fwb://auth/password-reset")!
    static let supportEmail = "fwb@benjaminbenz.com"
    static let supportURL = URL(string: "mailto:\(supportEmail)?subject=GRUNTR%20support")!
    static let spotterSupportURL = URL(string: "mailto:support@gruntr.app?subject=GRUNTR%20Spotter%20support")!
    static let accountDeletionURL = supabaseURL.appendingPathComponent("functions/v1/delete-account")

    static func isPasswordResetURL(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "fwb"
            && url.host?.lowercased() == "auth"
            && url.path == "/password-reset"
    }

    static let supabase = SupabaseClient(
        supabaseURL: supabaseURL,
        supabaseKey: supabasePublishableKey,
        options: SupabaseClientOptions(
            auth: .init(
                storage: appAuthStorage,
                emitLocalSessionAsInitialSession: true
            )
        )
    )

    private static var appAuthStorage: any AuthLocalStorage {
        #if targetEnvironment(simulator)
        SimulatorAuthStorage()
        #else
        KeychainLocalStorage(service: "com.benjaminbenz.fwb.auth")
        #endif
    }
}

enum AuthSessionPreference {
    static let keepSignedInKey = "auth.keepSignedIn"

    static var keepSignedIn: Bool {
        get {
            guard UserDefaults.standard.object(forKey: keepSignedInKey) != nil else { return true }
            return UserDefaults.standard.bool(forKey: keepSignedInKey)
        }
        set { UserDefaults.standard.set(newValue, forKey: keepSignedInKey) }
    }
}

#if targetEnvironment(simulator)
private struct SimulatorAuthStorage: AuthLocalStorage {
    private func namespaced(_ key: String) -> String {
        "com.benjaminbenz.fwb.simulator-auth.\(key)"
    }

    func store(key: String, value: Data) throws {
        UserDefaults.standard.set(value, forKey: namespaced(key))
    }

    func retrieve(key: String) throws -> Data? {
        UserDefaults.standard.data(forKey: namespaced(key))
    }

    func remove(key: String) throws {
        UserDefaults.standard.removeObject(forKey: namespaced(key))
    }
}
#endif
