import Foundation

/// Live console state for one linked server, fed by the Wings WebSocket.
///
/// Two buffers are kept: `lines` for display (ANSI kept, capped at 500) and
/// `plainLines` — ANSI-stripped, last 200 lines — which is what the AI agent
/// reads via the `read_server_logs` tool to diagnose crashes.
@MainActor
final class PterodactylConsoleManager: ObservableObject {
    enum ServerPowerState: String, Equatable {
        case running, starting, stopping, offline, unknown

        var displayName: String {
            switch self {
            case .running: "Running"
            case .starting: "Starting"
            case .stopping: "Stopping"
            case .offline: "Offline"
            case .unknown: "Unknown"
            }
        }

        init(wingsStatus: String) {
            switch wingsStatus.lowercased() {
            case "running": self = .running
            case "starting", "installing": self = .starting
            case "stopping": self = .stopping
            case "offline", "stopped": self = .offline
            default: self = .unknown
            }
        }
    }

    @Published private(set) var serverStatus: ServerPowerState = .unknown
    @Published private(set) var lines: [String] = []
    @Published private(set) var isConnected = false
    @Published private(set) var lastError: String?

    private(set) var plainLines: [String] = []

    private var socket: URLSessionWebSocketTask?
    private var receiveTask: Task<Void, Never>?
    private var generation = 0
    private var client: PterodactylClient?
    private var serverID: String?

    /// The last `n` ANSI-stripped log lines for the agent (n capped at 200).
    func recentPlainLogLines(_ n: Int) -> [String] {
        Array(plainLines.suffix(max(0, min(n, 200))))
    }

    func connect(client: PterodactylClient, serverID: String) async {
        disconnect()
        generation += 1
        let gen = generation
        self.client = client
        self.serverID = serverID
        do {
            let credentials = try await client.websocketCredentials(serverID: serverID)
            guard gen == generation else { return }
            openSocket(url: credentials.socket, token: credentials.token, generation: gen)
        } catch {
            guard gen == generation else { return }
            lastError = error.localizedDescription
            serverStatus = .unknown
        }
    }

    func disconnect() {
        generation += 1
        receiveTask?.cancel()
        receiveTask = nil
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        isConnected = false
        client = nil
        serverID = nil
    }

    private func openSocket(url: URL, token: String, generation gen: Int) {
        var request = URLRequest(url: url)
        // Wings checks the Origin against the panel it was minted from.
        if let client {
            request.setValue(client.baseURL.absoluteString, forHTTPHeaderField: "Origin")
        }
        let task = URLSession.shared.webSocketTask(with: request)
        socket = task
        task.resume()
        sendAuth(token: token)
        isConnected = true
        lastError = nil
        receiveTask = Task { [weak self] in
            await self?.receiveLoop(task: task, generation: gen)
        }
    }

    private func sendAuth(token: String) {
        let payload = "{\"event\":\"auth\",\"args\":[\(Self.jsonString(token))]}"
        socket?.send(.string(payload)) { _ in }
    }

    private func receiveLoop(task: URLSessionWebSocketTask, generation gen: Int) async {
        while gen == generation {
            do {
                let message = try await task.receive()
                guard gen == generation else { return }
                if case .string(let text) = message {
                    handle(text)
                }
            } catch {
                guard gen == generation else { return }
                isConnected = false
                lastError = error.localizedDescription
                return
            }
        }
    }

    private func handle(_ text: String) {
        guard let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let event = object["event"] as? String,
              let args = object["args"] as? [Any]
        else { return }
        switch event {
        case "console output":
            for arg in args.compactMap({ $0 as? String }) {
                for line in arg.components(separatedBy: "\n") where !line.isEmpty {
                    lines.append(line)
                    plainLines.append(Self.stripANSI(line))
                }
            }
            if lines.count > 500 { lines.removeFirst(lines.count - 500) }
            if plainLines.count > 200 { plainLines.removeFirst(plainLines.count - 200) }
        case "status":
            if let status = args.first as? String {
                serverStatus = ServerPowerState(wingsStatus: status)
            }
        case "token expiring", "token expired":
            refreshToken(generation: gen_current())
        case "auth success":
            isConnected = true
        default:
            break
        }
    }

    /// The generation of the live connection (guards token refresh racing a
    /// disconnect/reconnect).
    private func gen_current() -> Int { generation }

    private func refreshToken(generation gen: Int) {
        guard let client, let serverID else { return }
        Task { @MainActor [weak self] in
            guard let self, gen == generation else { return }
            do {
                let credentials = try await client.websocketCredentials(serverID: serverID)
                guard gen == generation else { return }
                // Re-authenticate on the SAME socket; Wings rotates the JWT
                // without dropping the connection.
                sendAuth(token: credentials.token)
            } catch {
                lastError = error.localizedDescription
            }
        }
    }

    // MARK: - Helpers

    private static func jsonString(_ value: String) -> String {
        let data = try! JSONSerialization.data(withJSONObject: [value])
        let wrapped = String(data: data, encoding: .utf8) ?? "\"\""
        // "[\"<value>\"]" -> "\"<value>\""
        return String(wrapped.dropFirst().dropLast())
    }

    /// Strips ANSI escape sequences (colours, cursor moves) scalar by scalar —
    /// no regex, so it behaves identically on every toolchain.
    static func stripANSI(_ text: String) -> String {
        var result = ""
        let scalars = Array(text.unicodeScalars)
        var index = 0
        while index < scalars.count {
            let scalar = scalars[index]
            if scalar == "\u{1B}", index + 1 < scalars.count {
                let next = scalars[index + 1]
                if next == "[" {
                    index += 2
                    while index < scalars.count {
                        let s = scalars[index]
                        index += 1
                        // Final byte of a CSI sequence is 0x40...0x7E.
                        if s.value >= 0x40 && s.value <= 0x7E { break }
                    }
                    continue
                } else if next == "]" {
                    index += 2
                    while index < scalars.count {
                        if scalars[index].value == 0x07 { index += 1; break }
                        if scalars[index] == "\u{1B}", index + 1 < scalars.count, scalars[index + 1] == "\\" {
                            index += 2; break
                        }
                        index += 1
                    }
                    continue
                }
            }
            result.unicodeScalars.append(scalar)
            index += 1
        }
        return result
    }
}
