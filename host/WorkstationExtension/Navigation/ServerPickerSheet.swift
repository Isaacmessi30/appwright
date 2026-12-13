import SwiftUI

/// Pick which of the user's paid Aurelius servers this project deploys to.
/// Picking writes the link into the project's `.workstation.json` sidecar
/// (identifier + name only — never a key).
struct ServerPickerSheet: View {
    let projectDir: URL
    var onPick: ((PterodactylClient.Server) -> Void)? = nil
    var onOpenSettings: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var servers: [PterodactylClient.Server] = []
    @State private var loadError: String?
    @State private var isLoading = true
    @State private var linkedID: String?

    private var hasCredentials: Bool { AureliusCredentials.hasClientKey() }

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Link Server")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                }
        }
        .presentationDetents([.medium, .large])
        .onAppear {
            linkedID = ProjectMetadataStore.metadata(in: projectDir)?.linkedServerID
            if hasCredentials { Task { await load() } } else { isLoading = false }
        }
    }

    @ViewBuilder private var content: some View {
        if !hasCredentials {
            ContentUnavailableView {
                Label("No Aurelius Connection", systemImage: "key.slash")
            } description: {
                Text("Add your panel URL and personal Client API key in Settings first. The key stays in your Keychain and is only used to talk to your own servers.")
            } actions: {
                Button("Open Settings") {
                    dismiss()
                    onOpenSettings?()
                }
                .buttonStyle(.borderedProminent)
            }
        } else if isLoading {
            ProgressView("Loading your servers…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let loadError {
            ContentUnavailableView {
                Label("Couldn't Load Servers", systemImage: "exclamationmark.triangle")
            } description: {
                Text(loadError)
            } actions: {
                Button("Retry") { Task { await load() } }
                    .buttonStyle(.bordered)
                Button("Open Settings") {
                    dismiss()
                    onOpenSettings?()
                }
                .buttonStyle(.bordered)
            }
        } else if servers.isEmpty {
            ContentUnavailableView("No Servers", systemImage: "server.rack",
                                   description: Text("Your Aurelius account has no servers yet. Create one in the panel, then come back."))
        } else {
            List {
                if linkedID != nil {
                    Section {
                        Button("Unlink Server", role: .destructive) {
                            try? ProjectMetadataStore.setLinkedServer(id: nil, name: nil, in: projectDir)
                            dismiss()
                        }
                    }
                }
                Section("Your Servers") {
                    ForEach(servers) { server in
                        Button {
                            try? ProjectMetadataStore.setLinkedServer(
                                id: server.identifier, name: server.name, in: projectDir)
                            onPick?(server)
                            dismiss()
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(server.name).font(.body).foregroundStyle(.primary)
                                    Text(server.node.map { "Node: \($0)" } ?? server.uuid)
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if server.identifier == linkedID {
                                    Image(systemName: "checkmark").foregroundStyle(.green)
                                }
                                if let status = server.status {
                                    Text(status).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        guard let client = AureliusCredentials.client() else {
            loadError = "No Client API key is saved."
            return
        }
        do {
            servers = try await client.listServers()
            loadError = nil
        } catch {
            loadError = error.localizedDescription
        }
    }
}
