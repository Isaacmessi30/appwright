import SwiftUI

/// The Terminal tab: live console of the linked Aurelius server, power
/// controls, Deploy All, and a command line. Talks to Pterodactyl's Client API
/// + Wings WebSocket via `PterodactylConsoleManager`.
struct AureliusConsoleView: View {
    let projectDir: URL
    let linkedServerID: String?
    let linkedServerName: String?
    @ObservedObject var console: PterodactylConsoleManager
    var onConnectRequest: (() -> Void)? = nil
    var onOpenSettings: (() -> Void)? = nil

    @State private var commandText = ""
    @State private var isBusy = false
    @State private var errorText: String?

    private var client: PterodactylClient? { AureliusCredentials.client() }

    var body: some View {
        Group {
            if linkedServerID == nil {
                ContentUnavailableView {
                    Label("No Server Linked", systemImage: "server.rack")
                } description: {
                    Text("Link one of your paid Aurelius servers to this project to see its live console here. Files you deploy are zipped (without .workstation.json, .git or .env files) and extracted on the server.")
                } actions: {
                    Button("Connect Server") { onConnectRequest?() }
                        .buttonStyle(.borderedProminent)
                }
            } else {
                VStack(spacing: 0) {
                    controlBar
                    Divider()
                    logView
                    Divider()
                    commandBar
                }
            }
        }
    }

    private var controlBar: some View {
        HStack(spacing: 8) {
            statusPill
            Spacer()
            if isBusy { ProgressView() }
            Button("Start") { runPower("start") }
            Button("Restart") { runPower("restart") }
            Button("Stop") { runPower("stop") }
            Button("Deploy All") { deployAll() }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
        }
        .font(.callout)
        .padding(.horizontal)
        .padding(.vertical, 8)
        .disabled(client == nil || isBusy)
    }

    private var statusPill: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(statusColor)
                .frame(width: 9, height: 9)
            Text(linkedServerName ?? console.serverStatus.displayName)
                .lineLimit(1)
            Text(console.serverStatus.displayName)
                .foregroundStyle(.secondary)
        }
        .font(.caption.weight(.medium))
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

    private var logView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(console.lines.enumerated()), id: \.offset) { index, line in
                        Text(line)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .id(index)
                    }
                    if console.lines.isEmpty {
                        Group {
                            if let errorText {
                                Text(errorText).foregroundStyle(.red)
                            } else if !console.isConnected {
                                Text("Not connected to the server console. Start the server, or reopen this tab to reconnect.")
                                    .foregroundStyle(.secondary)
                            } else {
                                Text("Connected. Waiting for console output…")
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .font(.system(.caption, design: .monospaced))
                    }
                }
                .padding(12)
            }
            .onChange(of: console.lines.count) { _, count in
                if count > 0 {
                    withAnimation(.snappy) { proxy.scrollTo(count - 1, anchor: .bottom) }
                }
            }
        }
    }

    private var commandBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "chevron.right")
                .foregroundStyle(.secondary)
                .font(.caption.weight(.bold))
            TextField("Send a command to the server…", text: $commandText)
                .font(.system(.body, design: .monospaced))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.send)
                .onSubmit(sendCommand)
            Button("Send", action: sendCommand)
                .disabled(client == nil || commandText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
    }

    // MARK: - Actions

    private func runPower(_ action: String) {
        guard let client, let linkedServerID else { return }
        isBusy = true
        Task {
            do {
                try await client.power(serverID: linkedServerID, action: action)
                errorText = nil
            } catch {
                errorText = error.localizedDescription
            }
            isBusy = false
        }
    }

    private func deployAll() {
        guard let client, let linkedServerID else { return }
        isBusy = true
        Task {
            do {
                try await client.deployProjectZip(serverID: linkedServerID, projectDirectory: projectDir)
                if console.serverStatus != .running {
                    try await client.power(serverID: linkedServerID, action: "start")
                }
                errorText = nil
            } catch {
                errorText = error.localizedDescription
            }
            isBusy = false
        }
    }

    private func sendCommand() {
        guard let client, let linkedServerID else { return }
        let command = commandText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !command.isEmpty else { return }
        commandText = ""
        Task {
            do {
                try await client.sendConsoleCommand(serverID: linkedServerID, command: command)
                errorText = nil
            } catch {
                errorText = error.localizedDescription
            }
        }
    }
}
