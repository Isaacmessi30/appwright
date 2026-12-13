import Foundation

/// The user's Aurelius/Pterodactyl connection: panel URL + their own personal
/// Client API key (`ptlc_...`). Both live in the Keychain (via the existing
/// `KeychainKeyStore`, readable only while unlocked, never migrated off the
/// device). The Client API key is the END USER's own key for their paid
/// account — an admin/Application key must never be stored here or shipped.
enum AureliusCredentials {
    static let clientKeyStore = KeychainKeyStore(
        service: "studio.blackpaw.appwright.aurelius", account: "client-api-key")
    static let panelURLStore = KeychainKeyStore(
        service: "studio.blackpaw.appwright.aurelius", account: "panel-url")

    /// Shown as the placeholder/default if the user has not set one yet.
    static let defaultPanelURL = URL(string: "https://panel.aureliushosting.com")!

    static func panelURL() -> URL {
        let saved: String? = (try? panelURLStore.readKey()) ?? nil
        if let saved, let url = URL(string: saved), url.scheme == "https" || url.scheme == "http" {
            return url
        }
        return defaultPanelURL
    }

    static func save(panelURL: URL, clientKey: String) throws {
        try panelURLStore.saveKey(panelURL.absoluteString)
        let trimmed = clientKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            try clientKeyStore.saveKey(trimmed)
        }
    }

    static func savePanelURL(_ url: URL) throws {
        try panelURLStore.saveKey(url.absoluteString)
    }

    static func clientKey() -> String? {
        (try? clientKeyStore.readKey()).flatMap { $0.isEmpty ? nil : $0 }
    }

    static func hasClientKey() -> Bool { clientKey() != nil }

    static func deleteClientKey() throws { try clientKeyStore.deleteKey() }

    /// A ready client when both halves are configured, else nil.
    static func client() -> PterodactylClient? {
        guard let key = clientKey() else { return nil }
        return PterodactylClient(baseURL: panelURL(), apiKey: key)
    }
}
