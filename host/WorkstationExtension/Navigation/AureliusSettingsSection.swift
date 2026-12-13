import SwiftUI

/// Settings › Aurelius Hosting (Pterodactyl): the user's panel URL and their
/// own personal Client API key (`ptlc_...`). The key is stored only in the
/// Keychain (see `AureliusCredentials`); the section works with the Readable
/// fields blanked out after saving, and never echoes the key back.
struct AureliusSettingsSection: View {
    @State private var panelURLText: String = ""
    @State private var clientKeyText: String = ""
    @State private var hasSavedKey = false
    @State private var resultMessage: String?
    @State private var isTesting = false

    var body: some View {
        Section {
            TextField("Panel URL", text: $panelURLText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
            SecureField(hasSavedKey ? "Client API Key (saved)" : "Client API Key (ptlc_…)", text: $clientKeyText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()

            Button("Save") { save() }
                .disabled(panelURLText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

            Button {
                Task { await testConnection() }
            } label: {
                if isTesting { ProgressView() }
                Text("Test Connection")
            }
            .disabled(isTesting || (!hasSavedKey && clientKeyText.isEmpty))

            if hasSavedKey {
                Button("Remove Saved Key", role: .destructive) {
                    try? AureliusCredentials.deleteClientKey()
                    hasSavedKey = false
                    resultMessage = "Removed."
                }
            }

            if let resultMessage {
                Text(resultMessage)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("Aurelius Hosting (Pterodactyl)")
        } footer: {
            Text("Connect your own paid Aurelius account with a personal Client API key (Account → API Keys in the panel). The app never asks for an admin key, and bot tokens you deploy stay out of project files. Linux/Code projects link to one of your servers from their workspace.")
        }
        .onAppear {
            panelURLText = AureliusCredentials.panelURL().absoluteString
            hasSavedKey = AureliusCredentials.hasClientKey()
        }
    }

    private func save() {
        let trimmed = panelURLText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), url.scheme == "https" || url.scheme == "http" else {
            resultMessage = "Enter a valid panel URL, like https://panel.aureliushosting.com"
            return
        }
        do {
            try AureliusCredentials.save(panelURL: url, clientKey: clientKeyText)
            hasSavedKey = AureliusCredentials.hasClientKey()
            clientKeyText = ""
            resultMessage = hasSavedKey ? "Saved to Keychain." : "Panel URL saved."
        } catch {
            resultMessage = "Could not save: \(error.localizedDescription)"
        }
    }

    private func testConnection() async {
        isTesting = true
        defer { isTesting = false }
        // Persist what is typed so the test uses exactly what the user sees.
        save()
        guard let client = AureliusCredentials.client() else {
            resultMessage = "Add a Client API key first (Account → API Keys in the panel)."
            return
        }
        do {
            let servers = try await client.listServers()
            resultMessage = servers.isEmpty
                ? "Connected. No servers on this account yet."
                : "Connected. \(servers.count) server\(servers.count == 1 ? "" : "s") available."
        } catch {
            resultMessage = "Connection failed: \(error.localizedDescription)"
        }
    }
}
