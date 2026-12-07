import ContactsUI
import MessageUI
import SwiftUI
import Supabase

enum CommunityContactAddress {
    case email(String)
    case phone(String)

    @MainActor var canComposeInvite: Bool {
        switch self {
        case .email: MFMailComposeViewController.canSendMail()
        case .phone: MFMessageComposeViewController.canSendText()
        }
    }
}

struct CommunityContactsView: View {
    let accountID: UUID
    let hasSquadProfile: Bool

    @State private var discoverable: Bool?
    @State private var updatingPreference = false
    @State private var preferenceError: String?
    @State private var contactDiscoveryUnavailable = false
    @State private var showingContacts = false
    @State private var pickedEmail: String?
    @State private var searchedEmail: String?
    @State private var match: ContactMatch?
    @State private var isLookingUp = false
    @State private var lookupError: String?
    @State private var showingInvite = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if hasSquadProfile {
                    Text("Choose a contact’s email to look for them on GRUNTR. Only Squad members who opt in can appear.")
                        .font(FWBFont.subheadline).foregroundStyle(Color.fwbMuted)
                    Button("Find from Contacts", systemImage: "magnifyingglass") {
                        pickedEmail = nil
                        showingContacts = true
                    }
                    .buttonStyle(FWBPrimaryButtonStyle())
                    .disabled(isLookingUp || contactDiscoveryUnavailable)
                    .accessibilityIdentifier("contacts.find")
                    lookupResult
                } else {
                    Text("Set up your Social profile to find people and connect on Squad.")
                        .font(FWBFont.subheadline).foregroundStyle(Color.fwbMuted)
                }
                Button("Invite a friend", systemImage: "person.badge.plus") {
                    showingInvite = true
                }
                .buttonStyle(FWBSecondaryButtonStyle())
                .disabled(isLookingUp)
                .accessibilityIdentifier("contacts.invite")

                if hasSquadProfile {
                    Divider()
                    Toggle("Let people find me by my GRUNTR email", isOn: Binding(
                        get: { discoverable ?? false },
                        set: { value in Task { await changePreference(value) } }
                    ))
                    .disabled(discoverable == nil || updatingPreference || contactDiscoveryUnavailable)
                    .accessibilityIdentifier("contacts.discoverable")
                    if let preferenceError {
                        Text(preferenceError).font(FWBFont.footnote).foregroundStyle(Color.fwbRed)
                        if discoverable == nil || contactDiscoveryUnavailable {
                            Button("Retry") { Task { await changePreference(nil) } }
                        }
                    }
                }
            }
            .frame(maxWidth: 520, alignment: .leading)
            .padding(FWBLayout.pagePadding)
            .frame(maxWidth: .infinity)
        }
        .fwbInlinePageTitle(Text("Find & Invite Friends"))
        .background(Color.fwbBackground.ignoresSafeArea())
        .task { if hasSquadProfile { await changePreference(nil) } }
        .sheet(isPresented: $showingContacts, onDismiss: lookupPickedContact) {
            CommunityContactPicker(allowsPhone: false) { address in
                if case .email(let email) = address { pickedEmail = email }
                showingContacts = false
            }
        }
        .sheet(isPresented: $showingInvite) {
            InviteFriendView(accountID: accountID, recipient: match == nil && lookupError == nil
                ? searchedEmail.map(CommunityContactAddress.email) : nil)
        }
    }

    @ViewBuilder
    private var lookupResult: some View {
        if isLookingUp {
            ProgressView("Checking your contact…")
        } else if let lookupError {
            Text(lookupError).font(FWBFont.footnote).foregroundStyle(Color.fwbRed)
        } else if let match {
            VStack(alignment: .leading, spacing: 8) {
                Label(match.name, systemImage: "person.crop.circle")
                    .font(FWBFont.headline.weight(.bold))
                switch match.relationship {
                case .available:
                    Button("Add to Squad", systemImage: "person.badge.plus") {
                        guard let searchedEmail else { return }
                        Task { await lookUp(searchedEmail, requesting: match.id) }
                    }
                    .buttonStyle(FWBSecondaryButtonStyle())
                case .accepted: Text("In your Squad")
                case .sent: Text("Squad request sent")
                case .incoming: Text("Check your Squad requests to respond.")
                }
            }
            .accessibilityIdentifier("contacts.lookupResult")
        } else if searchedEmail != nil {
            Text("No discoverable member found. You can still send this contact an invite.")
                .font(FWBFont.subheadline).foregroundStyle(Color.fwbMuted)
        }
    }

    private func lookupPickedContact() {
        guard let email = pickedEmail else { return }
        pickedEmail = nil
        Task { await lookUp(email) }
    }

    private func lookUp(_ email: String, requesting member: UUID? = nil) async {
        guard !isLookingUp else { return }
        isLookingUp = true
        defer { isLookingUp = false }
        searchedEmail = email
        lookupError = nil
        match = nil
        do {
            let transport = try await SupabaseAutoWorkoutSharing().authenticatedTransport(owner: accountID)
            let matches: [ContactMatch] = try await transport.rpc("community_lookup_contact",
                params: Lookup(email: email, request: member != nil, expectedMember: member)).execute().value
            guard !Task.isCancelled, AppConfiguration.supabase.auth.currentUser?.id == accountID else { return }
            match = matches.first
            if member != nil, let match, match.relationship != .available {
                announceSquadRelationshipChange(owner: accountID, member: match.id)
            }
        } catch let error as PostgrestError where error.code == "PT429" {
            lookupError = "Too many contact lookups. Try again later."
        } catch {
            lookupError = "Contact search is unavailable. You can still send an invite."
        }
    }

    private func changePreference(_ newValue: Bool?) async {
        guard !updatingPreference else { return }
        updatingPreference = true
        defer { updatingPreference = false }
        preferenceError = nil
        do {
            let transport = try await SupabaseAutoWorkoutSharing().authenticatedTransport(owner: accountID)
            let preference: Bool
            if let newValue {
                preference = try await transport.rpc("community_contact_discovery_preference",
                    params: ["p_enabled": newValue]).execute().value
            } else {
                preference = try await transport.rpc("community_contact_discovery_preference").execute().value
            }
            guard !Task.isCancelled, AppConfiguration.supabase.auth.currentUser?.id == accountID else { return }
            discoverable = preference
            contactDiscoveryUnavailable = false
        } catch let error as PostgrestError where error.code == "PGRST202" {
            guard !Task.isCancelled, AppConfiguration.supabase.auth.currentUser?.id == accountID else { return }
            contactDiscoveryUnavailable = true
            preferenceError = "Contact discovery is temporarily unavailable. You can still invite a friend."
        } catch {
            guard !Task.isCancelled, AppConfiguration.supabase.auth.currentUser?.id == accountID else { return }
            preferenceError = newValue == nil
                ? "Couldn’t load your contact discovery setting."
                : "Couldn’t save your contact discovery setting. Try again."
        }
    }

    private struct Lookup: Encodable {
        let email: String
        let request: Bool
        let expectedMember: UUID?
        enum CodingKeys: String, CodingKey {
            case email = "p_email", request = "p_request", expectedMember = "p_expected_member"
        }
    }

    private struct ContactMatch: Decodable {
        enum Relationship: String, Decodable { case available, accepted, sent, incoming }
        let id: UUID
        let name: String
        let relationship: Relationship
        enum CodingKeys: String, CodingKey { case id = "user_id", name = "display_name", relationship }
    }
}

struct CommunityContactPicker: UIViewControllerRepresentable {
    let allowsPhone: Bool
    let onPick: (CommunityContactAddress?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    func makeUIViewController(context: Context) -> CNContactPickerViewController {
        let picker = CNContactPickerViewController()
        let keys = allowsPhone ? [CNContactEmailAddressesKey, CNContactPhoneNumbersKey] : [CNContactEmailAddressesKey]
        picker.delegate = context.coordinator
        picker.displayedPropertyKeys = keys
        picker.predicateForEnablingContact = allowsPhone
            ? NSPredicate(format: "emailAddresses.@count > 0 OR phoneNumbers.@count > 0")
            : NSPredicate(format: "emailAddresses.@count > 0")
        picker.predicateForSelectionOfContact = NSPredicate(value: false)
        picker.predicateForSelectionOfProperty = NSPredicate(format: "key IN %@", keys)
        return picker
    }

    func updateUIViewController(_ controller: CNContactPickerViewController, context: Context) {}

    final class Coordinator: NSObject, CNContactPickerDelegate {
        let onPick: (CommunityContactAddress?) -> Void

        init(onPick: @escaping (CommunityContactAddress?) -> Void) { self.onPick = onPick }

        func contactPickerDidCancel(_ picker: CNContactPickerViewController) { onPick(nil) }

        func contactPicker(_ picker: CNContactPickerViewController, didSelect property: CNContactProperty) {
            if property.key == CNContactEmailAddressesKey, let email = property.value as? String {
                onPick(.email(email))
            } else if property.key == CNContactPhoneNumbersKey, let phone = property.value as? CNPhoneNumber {
                onPick(.phone(phone.stringValue))
            } else {
                onPick(nil)
            }
        }
    }
}

struct ContactInviteDraft: Identifiable {
    let id = UUID()
    let address: CommunityContactAddress
    let body: String
}

struct ContactInviteComposer: UIViewControllerRepresentable {
    let draft: ContactInviteDraft
    let onFinish: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    func makeUIViewController(context: Context) -> UIViewController {
        switch draft.address {
        case .email(let email):
            let composer = MFMailComposeViewController()
            composer.mailComposeDelegate = context.coordinator
            composer.setToRecipients([email])
            composer.setSubject("Join me on GRUNTR")
            composer.setMessageBody(draft.body, isHTML: false)
            return composer
        case .phone(let number):
            let composer = MFMessageComposeViewController()
            composer.messageComposeDelegate = context.coordinator
            composer.recipients = [number]
            composer.body = draft.body
            return composer
        }
    }

    func updateUIViewController(_ controller: UIViewController, context: Context) {}

    final class Coordinator: NSObject, MFMailComposeViewControllerDelegate, MFMessageComposeViewControllerDelegate {
        let onFinish: (Bool) -> Void

        init(onFinish: @escaping (Bool) -> Void) { self.onFinish = onFinish }

        func mailComposeController(_ controller: MFMailComposeViewController,
                                   didFinishWith result: MFMailComposeResult, error: Error?) {
            onFinish(result == .sent || result == .saved)
        }

        func messageComposeViewController(_ controller: MFMessageComposeViewController,
                                          didFinishWith result: MessageComposeResult) {
            onFinish(result == .sent)
        }
    }
}
