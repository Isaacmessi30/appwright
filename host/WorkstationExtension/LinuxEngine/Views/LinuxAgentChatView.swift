import EditRunKit
import SwiftUI

/// The Chat tab: Appwright's configured AI provider (Settings → Providers)
/// editing local files, syncing to the linked Aurelius server, and fixing
/// crashes from the live console — through `LinuxAgentController`, with tool
/// cards and an approval card for power/deploy actions.
struct LinuxAgentChatView: View {
    let projectDir: URL
    let console: PterodactylConsoleManager
    let settings: AgentSettingsModel
    var onOpenSettings: (() -> Void)? = nil

    @StateObject private var controller: LinuxAgentController
    @State private var promptText = ""

    init(projectDir: URL, console: PterodactylConsoleManager,
         settings: AgentSettingsModel, onOpenSettings: (() -> Void)? = nil) {
        self.projectDir = projectDir
        self.console = console
        self.settings = settings
        self.onOpenSettings = onOpenSettings
        _controller = StateObject(wrappedValue: LinuxAgentController(
            projectDir: projectDir, console: console, settings: settings))
    }

    var body: some View {
        VStack(spacing: 0) {
            if !settings.canRunAgent {
                HStack(spacing: 8) {
                    Image(systemName: "key.slash").foregroundStyle(.orange)
                    Text("Add an AI provider key in Settings to use the agent.")
                        .font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button("Settings") { onOpenSettings?() }
                }
                .padding(.horizontal)
                .padding(.vertical, 8)
                Divider()
            }

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        if controller.entries.isEmpty {
                            ContentUnavailableView {
                                Label("Server Agent", systemImage: "sparkles")
                            } description: {
                                Text("Ask the agent to fix your bot: it edits files here, syncs them to your linked Aurelius server, restarts it, reads the console, and fixes errors. Power and deploy actions ask you first unless Auto-Run is on (toolbar menu).")
                            }
                            .padding(.top, 40)
                        }
                        ForEach(controller.entries) { entry in
                            entryRow(entry).id(entry.id)
                        }
                        if let pending = controller.pendingApproval {
                            approvalCard(pending)
                                .id("approval-\(pending.id)")
                        }
                        if !controller.streamingText.isEmpty {
                            bubble(text: controller.streamingText, isUser: false)
                                .id("streaming")
                        }
                    }
                    .padding()
                }
                .onChange(of: controller.entries.count) { _, _ in
                    scrollToLatest(proxy)
                }
                .onChange(of: controller.pendingApproval?.id) { _, _ in
                    if let pending = controller.pendingApproval {
                        withAnimation { proxy.scrollTo("approval-\(pending.id)", anchor: .bottom) }
                    }
                }
            }

            Divider()
            inputBar
        }
    }

    private func scrollToLatest(_ proxy: ScrollViewProxy) {
        if let last = controller.entries.last {
            withAnimation { proxy.scrollTo(last.id, anchor: .bottom) }
        }
    }

    @ViewBuilder private func entryRow(_ entry: LinuxAgentController.Entry) -> some View {
        switch entry.kind {
        case .user:
            bubble(text: entry.text, isUser: true)
        case .assistant:
            bubble(text: entry.text, isUser: false)
        case .error:
            Label(entry.text, systemImage: "exclamationmark.triangle")
                .font(.callout)
                .foregroundStyle(.red)
        case .tool:
            Label(entry.text, systemImage: "wrench.and.screwdriver")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Capsule().fill(Color.secondary.opacity(0.12)))
        case .approval:
            VStack(alignment: .leading, spacing: 6) {
                Text(entry.text).font(.callout)
                if let approved = entry.approved {
                    Label(approved ? "Approved" : "Denied",
                          systemImage: approved ? "checkmark.circle" : "xmark.circle")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("Waiting for your decision…").font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color.orange.opacity(0.12)))
        }
    }

    private func bubble(text: String, isUser: Bool) -> some View {
        HStack {
            if isUser { Spacer(minLength: 40) }
            Text(text)
                .textSelection(.enabled)
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 16)
                        .fill(isUser ? Color.accentColor.opacity(0.2) : Color.secondary.opacity(0.12)))
            if !isUser { Spacer(minLength: 40) }
        }
    }

    private func approvalCard(_ pending: LinuxAgentController.PendingApproval) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(pending.title, systemImage: "hand.raised")
                .font(.headline)
            Text(pending.detail).font(.callout).foregroundStyle(.secondary)
            HStack {
                Button("Approve") { controller.resolveApproval(true) }
                    .buttonStyle(.borderedProminent)
                Button("Deny", role: .destructive) { controller.resolveApproval(false) }
                    .buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(RoundedRectangle(cornerRadius: 14).fill(Color.orange.opacity(0.15)))
    }

    private var inputBar: some View {
        HStack(spacing: 8) {
            TextField("Ask the agent to fix, deploy, or restart…", text: $promptText, axis: .vertical)
                .lineLimit(1...4)
                .submitLabel(.send)
                .onSubmit(send)
            Button(action: send) {
                if controller.isRunning { ProgressView() } else { Image(systemName: "arrow.up.circle.fill") }
            }
            .font(.title3)
            .disabled(controller.isRunning || promptText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
    }

    private func send() {
        let prompt = promptText
        promptText = ""
        Task { await controller.send(prompt: prompt) }
    }
}
