import EditRunKit
import Foundation

/// Drives Appwright's existing AI providers (`AgentBackend` via
/// `LiveBackends.make`, so DeepSeek/OpenAI/Claude/OpenRouter/custom presets —
/// OpenCode Go, Gemini, Groq — all work) with Linux/server tools instead of the
/// Swift build tools.
///
/// Safety: `server_power` and `deploy_project` require approval unless the
/// `aiServerAutoControl` preference ("Auto-Run & Auto-Fix") is on, and each
/// user message gets at most 5 tool-call rounds, so a crash loop cannot spin
/// forever or burn credits.
@MainActor
final class LinuxAgentController: ObservableObject {
    struct Entry: Identifiable {
        enum Kind { case user, assistant, tool, error, approval }
        let id = UUID()
        let kind: Kind
        var text: String
        /// Set once an approval card is answered.
        var approved: Bool?
    }

    struct PendingApproval: Identifiable {
        let id = UUID()
        let entryID: UUID
        let title: String
        let detail: String
    }

    @Published private(set) var entries: [Entry] = []
    @Published private(set) var isRunning = false
    @Published private(set) var streamingText = ""
    @Published private(set) var pendingApproval: PendingApproval?

    private let projectDir: URL
    private let console: PterodactylConsoleManager
    private let settings: AgentSettingsModel
    private var messages: [AgentMessage] = []
    private var approvalContinuation: CheckedContinuation<Bool, Never>?

    /// Hard cap on tool-call rounds per user message.
    static let maxToolRounds = 5

    init(projectDir: URL, console: PterodactylConsoleManager, settings: AgentSettingsModel) {
        self.projectDir = projectDir
        self.console = console
        self.settings = settings
    }

    // MARK: - Sending

    func send(prompt: String) async {
        guard !isRunning else { return }
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard let model = settings.model else {
            append(.error, "No model selected. Pick one in Settings → Model.")
            return
        }
        guard let key = settings.loadKey(for: model.provider) else {
            append(.error, "No API key for \(model.provider.displayName). Add one in Settings → Providers.")
            return
        }
        isRunning = true
        defer { isRunning = false }
        append(.user, trimmed)
        messages.append(AgentMessage(role: .user, content: [.text(trimmed)]))

        let backend = LiveBackends.make(key: key, model: model)
        do {
            for _ in 0..<Self.maxToolRounds {
                let turn = try await backend.turn(
                    system: Self.systemPrompt(projectDir: projectDir),
                    messages: messages,
                    tools: Self.toolSpecs
                ) { [weak self] delta in
                    if case .text(let piece) = delta {
                        Task { @MainActor in self?.streamingText += piece }
                    }
                }
                streamingText = ""
                messages.append(AgentMessage(role: .assistant, content: turn.content))
                let spoken = turn.content.compactMap { block -> String? in
                    if case .text(let text) = block { return text }
                    return nil
                }.joined()
                if !spoken.isEmpty { append(.assistant, spoken) }

                let calls = turn.content.compactMap { block -> (id: String, name: String, input: JSONValue?)? in
                    if case .toolUse(let id, let name, let input, _) = block { return (id, name, input) }
                    return nil
                }
                guard !calls.isEmpty else { return }

                var results: [ContentBlock] = []
                for call in calls {
                    let outcome = await execute(name: call.name, input: call.input)
                    append(.tool, outcome.cardText)
                    results.append(.toolResult(toolUseID: call.id, text: outcome.resultText, isError: outcome.isError))
                }
                messages.append(AgentMessage(role: .user, content: results))
            }
            append(.error, "Stopped after \(Self.maxToolRounds) tool rounds to avoid an infinite fix loop. Send another message to continue.")
        } catch {
            streamingText = ""
            append(.error, "The model's request failed: \(error.localizedDescription)")
        }
    }

    /// Answers the currently shown approval card.
    func resolveApproval(_ approved: Bool) {
        guard let pending = pendingApproval else { return }
        pendingApproval = nil
        if let index = entries.firstIndex(where: { $0.id == pending.entryID }) {
            entries[index].approved = approved
        }
        approvalContinuation?.resume(returning: approved)
        approvalContinuation = nil
    }

    // MARK: - Tools

    private struct ToolOutcome {
        var resultText: String
        var cardText: String
        var isError = false
    }

    private func execute(name: String, input: JSONValue?) async -> ToolOutcome {
        let arg = { (key: String) -> String in input?[key]?.stringValue ?? "" }
        switch name {
        case "list_files":
            let files = localFiles()
            return ToolOutcome(resultText: files.joined(separator: "\n"),
                               cardText: "Listed \(files.count) files")

        case "read_file":
            let path = arg("path")
            guard let url = localURL(for: path) else {
                return ToolOutcome(resultText: "Invalid path: \(path)", cardText: "read_file failed", isError: true)
            }
            let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            return ToolOutcome(resultText: String(text.prefix(20_000)),
                               cardText: "Read \(path)")

        case "write_file":
            let path = arg("path")
            let content = input?["content"]?.stringValue ?? ""
            guard let url = localURL(for: path) else {
                return ToolOutcome(resultText: "Invalid path: \(path)", cardText: "write_file failed", isError: true)
            }
            do {
                try FileManager.default.createDirectory(
                    at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(content.utf8).write(to: url, options: .atomic)
            } catch {
                return ToolOutcome(resultText: "Write failed: \(error.localizedDescription)",
                                   cardText: "write_file failed", isError: true)
            }
            // Auto-sync the single file to the linked server, if any.
            if let client = AureliusCredentials.client(),
               let serverID = ProjectMetadataStore.metadata(in: projectDir)?.linkedServerID {
                do {
                    try await client.writeFile(serverID: serverID, remotePath: path, content: content)
                    return ToolOutcome(resultText: "Wrote \(path) locally and synced to the server.",
                                       cardText: "Edited \(path) → Synced to Server")
                } catch {
                    return ToolOutcome(resultText: "Wrote \(path) locally. Server sync failed: \(error.localizedDescription)",
                                       cardText: "Edited \(path) (sync failed)")
                }
            }
            return ToolOutcome(resultText: "Wrote \(path) locally. No server linked, so nothing was synced.",
                               cardText: "Edited \(path)")

        case "deploy_project":
            guard let linked = linkedServer() else { return ToolOutcome(resultText: "No server linked.", cardText: "deploy_project failed", isError: true) }
            guard await requireApproval(title: "Deploy project?",
                                        detail: "Upload \(localFiles().count) files to \"\(linked.name)\" and restart its contents from the zip.") else {
                return ToolOutcome(resultText: "The user denied deploy_project.", cardText: "Deploy denied by user", isError: true)
            }
            do {
                try await linked.client.deployProjectZip(serverID: linked.id, projectDirectory: projectDir)
                return ToolOutcome(resultText: "Project deployed to \(linked.name).",
                                   cardText: "Deployed to \(linked.name)")
            } catch {
                return ToolOutcome(resultText: "Deploy failed: \(error.localizedDescription)",
                                   cardText: "Deploy failed", isError: true)
            }

        case "server_power":
            let action = arg("action")
            guard ["start", "restart", "stop", "kill"].contains(action) else {
                return ToolOutcome(resultText: "Invalid action: \(action)", cardText: "server_power failed", isError: true)
            }
            guard let linked = linkedServer() else { return ToolOutcome(resultText: "No server linked.", cardText: "server_power failed", isError: true) }
            guard await requireApproval(title: "Server power: \(action)?",
                                        detail: "Send \"\(action)\" to \"\(linked.name)\".") else {
                return ToolOutcome(resultText: "The user denied server_power.", cardText: "Power \"\(action)\" denied by user", isError: true)
            }
            do {
                try await linked.client.power(serverID: linked.id, action: action)
                return ToolOutcome(resultText: "Sent \"\(action)\" to \(linked.name). Watch read_server_logs for output.",
                                   cardText: "Server \(action): \(linked.name)")
            } catch {
                return ToolOutcome(resultText: "Power action failed: \(error.localizedDescription)",
                                   cardText: "server_power failed", isError: true)
            }

        case "server_send_command":
            let command = arg("command")
            guard let linked = linkedServer() else { return ToolOutcome(resultText: "No server linked.", cardText: "server_send_command failed", isError: true) }
            do {
                try await linked.client.sendConsoleCommand(serverID: linked.id, command: command)
                return ToolOutcome(resultText: "Sent command to \(linked.name): \(command)",
                                   cardText: "Sent: \(command)")
            } catch {
                return ToolOutcome(resultText: "Send failed: \(error.localizedDescription)",
                                   cardText: "server_send_command failed", isError: true)
            }

        case "read_server_logs":
            let requested = input?["lines"]?.intValue ?? 50
            let lines = console.recentPlainLogLines(requested)
            let text = lines.isEmpty
                ? "(No console output yet. Start the server, wait a few seconds, then read again.)"
                : lines.joined(separator: "\n")
            return ToolOutcome(resultText: text, cardText: "Read \(lines.count) lines of logs")

        default:
            return ToolOutcome(resultText: "Unknown tool: \(name)", cardText: "\(name) failed", isError: true)
        }
    }

    private func linkedServer() -> (client: PterodactylClient, id: String, name: String)? {
        guard let metadata = ProjectMetadataStore.metadata(in: projectDir),
              let id = metadata.linkedServerID,
              let client = AureliusCredentials.client()
        else { return nil }
        return (client, id, metadata.linkedServerName ?? id)
    }

    /// Approval for the consequential tools, unless Auto-Run & Auto-Fix is on.
    private func requireApproval(title: String, detail: String) async -> Bool {
        if UserDefaults.standard.bool(forKey: "aiServerAutoControl") { return true }
        let entry = append(.approval, "\(title) \(detail)")
        return await withCheckedContinuation { continuation in
            approvalContinuation = continuation
            pendingApproval = PendingApproval(entryID: entry.id, title: title, detail: detail)
        }
    }

    private func append(_ kind: Entry.Kind, _ text: String) -> Entry {
        let entry = Entry(kind: kind, text: text)
        entries.append(entry)
        return entry
    }

    // MARK: - Local files

    private func localURL(for relativePath: String) -> URL? {
        let path = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !path.isEmpty, !path.hasPrefix("/"), !path.split(separator: "/").contains("..") else { return nil }
        return projectDir.appendingPathComponent(path)
    }

    private func localFiles() -> [String] {
        let excludedTopLevel: Set<String> = [AppConstants.sidecarFileName, ".git", "agent", "Attachments", ".build", "project.json", "last-build.json", "last-launch.json"]
        let enumerator = FileManager.default.enumerator(atPath: projectDir.path)
        var result: [String] = []
        while let relative = enumerator?.nextObject() as? String {
            let components = relative.split(separator: "/").map(String.init)
            guard let first = components.first, !excludedTopLevel.contains(first),
                  !components.contains(".git"),
                  !relative.hasPrefix(".")
            else { continue }
            result.append(relative)
        }
        return result.sorted()
    }

    // MARK: - Prompt & tool specs

    private static func systemPrompt(projectDir: URL) -> String {
        """
        You are a coding agent working on a general-purpose code project (a bot or script) stored in a folder on the user's iPhone. The project is deployed to the user's own Aurelius/Pterodactyl game/bot server, whose live console you can read.

        Rules:
        - Use list_files and read_file before editing. Keep edits small and complete.
        - write_file saves locally AND syncs that file to the linked server automatically.
        - After fixing a crash: deploy_project if you changed files the server does not have yet, then server_power restart, wait, then read_server_logs to verify. Diagnose from the actual traceback lines; do not guess.
        - server_power and deploy_project may ask the user for approval; a denial result means stop that action and explain instead of retrying it.
        - Never print, invent, or embed API keys or bot tokens. Tokens live in server startup variables, not in code.
        - You have at most \(maxToolRounds) tool rounds for this message; be efficient.
        """
    }

    private static func schema(_ properties: [(key: String, type: String, description: String)],
                               required: [String]) -> JSONValue {
        let members: [JSONValue.Member] = properties.map { pair in
            JSONValue.Member(key: pair.key, value: JSONValue.object([
                JSONValue.Member(key: "type", value: .string(pair.type)),
                JSONValue.Member(key: "description", value: .string(pair.description)),
            ]))
        }
        return JSONValue.object([
            JSONValue.Member(key: "type", value: .string("object")),
            JSONValue.Member(key: "properties", value: JSONValue.object(members)),
            JSONValue.Member(key: "required", value: .array(required.map { JSONValue.string($0) })),
        ])
    }

    static let toolSpecs: [ToolSpec] = [
        ToolSpec(name: "list_files",
                 description: "List files in the local project folder (relative paths).",
                 inputSchema: schema([], required: [])),
        ToolSpec(name: "read_file",
                 description: "Read a local project file by relative path.",
                 inputSchema: schema([("path", "string", "Relative path, e.g. main.py")], required: ["path"])),
        ToolSpec(name: "write_file",
                 description: "Write a local project file (creating folders as needed) and sync it to the linked server if one is connected.",
                 inputSchema: schema([("path", "string", "Relative path"),
                                      ("content", "string", "Complete new file contents")],
                                     required: ["path", "content"])),
        ToolSpec(name: "deploy_project",
                 description: "Zip the whole project (excluding .workstation.json, .git and .env files), upload it to the linked server and extract it there. Asks the user first unless auto-run is on.",
                 inputSchema: schema([], required: [])),
        ToolSpec(name: "server_power",
                 description: "Start, restart, stop or kill the linked server. Asks the user first unless auto-run is on.",
                 inputSchema: schema([("action", "string", "start | restart | stop | kill")], required: ["action"])),
        ToolSpec(name: "server_send_command",
                 description: "Send a command line to the linked server's console.",
                 inputSchema: schema([("command", "string", "The command line")], required: ["command"])),
        ToolSpec(name: "read_server_logs",
                 description: "Read the last N lines (max 200) of the server's live console output, ANSI-stripped, to diagnose crashes.",
                 inputSchema: schema([("lines", "integer", "How many recent lines, up to 200")], required: ["lines"])),
    ]
}
