import EditRunKit
import SwiftUI

/// The `linuxCode` workspace (Phase 3): Files edits the local folder, Terminal
/// is the linked Aurelius server's live console, and Chat is the AI agent
/// (existing Appwright providers) that edits, syncs, restarts, reads logs and
/// auto-fixes — with an approval gate by default. No local VM is involved.
struct LinuxWorkspaceView: View {
    let projectDir: URL
    let projectName: String
    let settings: AgentSettingsModel
    var onOpenSettings: (() -> Void)? = nil

    @State private var tab: Tab = .files
    @StateObject private var console = PterodactylConsoleManager()
    @State private var linkedServerID: String?
    @State private var linkedServerName: String?
    @State private var showingServerPicker = false
    @AppStorage("aiServerAutoControl") private var autoRun = false

    private enum Tab: String, CaseIterable {
        case chat = "Chat"
        case terminal = "Terminal"
        case files = "Files"

        var symbol: String {
            switch self {
            case .chat: "sparkles"
            case .terminal: "terminal"
            case .files: "folder"
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Workspace", selection: $tab) {
                ForEach(Tab.allCases, id: \.self) { tab in
                    Label(tab.rawValue, systemImage: tab.symbol).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.vertical, 8)

            serverPillRow

            switch tab {
            case .files:
                LinuxFilesView(projectDir: projectDir)
            case .chat:
                LinuxAgentChatView(projectDir: projectDir, console: console,
                                   settings: settings, onOpenSettings: onOpenSettings)
            case .terminal:
                AureliusConsoleView(projectDir: projectDir,
                                    linkedServerID: linkedServerID,
                                    linkedServerName: linkedServerName,
                                    console: console,
                                    onConnectRequest: { showingServerPicker = true },
                                    onOpenSettings: onOpenSettings)
            }
        }
        .navigationTitle(projectName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Toggle("Auto-Run & Auto-Fix", isOn: $autoRun)
                    Text(autoRun
                         ? "The agent runs and stops servers without asking."
                         : "The agent asks before deploying or changing server power.")
                } label: {
                    Label(autoRun ? "Auto-Run On" : "Auto-Run", systemImage: "gearshape")
                }
            }
        }
        .sheet(isPresented: $showingServerPicker) {
            ServerPickerSheet(projectDir: projectDir, onPick: { server in
                linkedServerID = server.identifier
                linkedServerName = server.name
                connectIfLinked()
            }, onOpenSettings: onOpenSettings)
        }
        .onAppear {
            reloadLink()
            connectIfLinked()
        }
        .onDisappear { console.disconnect() }
    }

    private var serverPillRow: some View {
        HStack(spacing: 8) {
            Button { showingServerPicker = true } label: {
                HStack(spacing: 6) {
                    Circle()
                        .fill(linkedServerID == nil ? Color.gray : statusColor)
                        .frame(width: 9, height: 9)
                    Text(linkedServerName ?? "Connect Server")
                        .lineLimit(1)
                    if linkedServerID != nil {
                        Text(console.serverStatus.displayName)
                            .foregroundStyle(.secondary)
                    }
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .font(.callout.weight(.medium))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Capsule().fill(Color.secondary.opacity(0.12)))
            }
            .buttonStyle(.plain)
            Spacer()
        }
        .padding(.horizontal)
        .padding(.bottom, 8)
    }

    private var statusColor: Color {
        switch console.serverStatus {
        case .running: .green
        case .starting: .yellow
        case .stopping: .orange
        case .offline: .red
        case .unknown: .gray
        }
    }

    private func reloadLink() {
        let metadata = ProjectMetadataStore.metadata(in: projectDir)
        linkedServerID = metadata?.linkedServerID
        linkedServerName = metadata?.linkedServerName
    }

    private func connectIfLinked() {
        guard let linkedServerID, let client = AureliusCredentials.client() else { return }
        Task { await console.connect(client: client, serverID: linkedServerID) }
    }
}

/// File list + editor bound directly to the project's iOS folder — the same
/// files the VM (Phase 2) and the Pterodactyl deploy (Phase 3) will read.
private struct LinuxFilesView: View {
    let projectDir: URL

    @State private var files: [String] = []
    @State private var selected: String?
    @State private var text: String = ""
    @State private var saveTask: Task<Void, Never>?

    var body: some View {
        NavigationSplitView {
            List(files, id: \.self, selection: $selected) { name in
                Label(name, systemImage: symbol(for: name))
                    .tag(name as String?)
                    .font(.body.monospaced())
            }
            .navigationTitle("Files")
        } detail: {
            Group {
                if selected != nil {
                    TextEditor(text: $text)
                        .font(.system(.body, design: .monospaced))
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .onChange(of: text) { _, new in scheduleSave(new) }
                } else {
                    ContentUnavailableView("No File Selected", systemImage: "doc",
                                           description: Text("Pick a file to edit it. Changes save to the project folder automatically."))
                }
            }
        }
        .onAppear(perform: reload)
        .onChange(of: selected) { _, name in load(name) }
        .onDisappear { flush() }
    }

    private func reload() {
        let excluded: Set<String> = ["project.json", "last-build.json", "last-launch.json"]
        let allowed: Set<String> = ["swift", "py", "js", "mjs", "ts", "go", "md", "txt", "toml", "json", "html", "css"]
        let names = (try? FileManager.default.contentsOfDirectory(atPath: projectDir.path)) ?? []
        files = names
            .filter { !excluded.contains($0) && !$0.hasPrefix(".") && allowed.contains(($0 as NSString).pathExtension.lowercased()) }
            .sorted()
        if selected == nil { selected = files.first }
    }

    private func symbol(for name: String) -> String {
        switch (name as NSString).pathExtension.lowercased() {
        case "py", "js", "mjs", "ts", "go": "chevron.left.forwardslash.chevron.right"
        case "md", "txt": "doc.text"
        case "json", "toml": "list.bullet.rectangle"
        default: "doc"
        }
    }

    private func load(_ name: String?) {
        flush()
        guard let name else { text = ""; return }
        text = (try? String(contentsOf: projectDir.appendingPathComponent(name), encoding: .utf8)) ?? ""
    }

    private func scheduleSave(_ newText: String) {
        guard let selected else { return }
        saveTask?.cancel()
        saveTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            try? Data(newText.utf8).write(to: projectDir.appendingPathComponent(selected), options: .atomic)
        }
    }

    private func flush() {
        guard let selected, !text.isEmpty || selected != nil else { return }
        saveTask?.cancel()
        try? Data(text.utf8).write(to: projectDir.appendingPathComponent(selected), options: .atomic)
    }
}
