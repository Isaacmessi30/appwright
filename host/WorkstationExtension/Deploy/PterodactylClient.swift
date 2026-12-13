import Foundation

/// Aurelius/Pterodactyl **Client API** (`ptlc_...` keys only — the end user's
/// own personal key for their paid account).
///
/// Security model, non-negotiable: an Aurelius admin/Application key must
/// never be embedded in a distributed IPA or stored by this code. The key the
/// caller passes in is the user's; this client never persists it (see
/// `AureliusCredentials` for Keychain storage), and bot tokens are only ever
/// pushed as startup variables at deploy, never written into zips or sidecars.
struct PterodactylClient {
    /// Panel base URL, e.g. https://panel.aureliushosting.com (no trailing slash needed).
    let baseURL: URL
    let apiKey: String
    let session: URLSession

    init(baseURL: URL, apiKey: String, session: URLSession = .shared) {
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.session = session
    }

    struct Server: Codable, Identifiable, Hashable {
        let identifier: String
        let uuid: String
        let name: String
        let node: String?
        /// Panel-reported state ("running", "starting", ...); nil when the
        /// panel omits it. The WebSocket `status` event is authoritative live.
        let status: String?
        var id: String { identifier }
    }

    private struct ListResponse<T: Codable>: Codable { let data: [Item<T>] }
    private struct Item<T: Codable>: Codable { let attributes: T }

    enum ClientError: Error, LocalizedError {
        case http(status: Int, body: String)
        case missingUploadURL
        case zipFailed

        var errorDescription: String? {
            switch self {
            case .http(let status, let body): return "Panel returned HTTP \(status): \(body)"
            case .missingUploadURL: return "The panel did not return a signed upload URL."
            case .zipFailed: return "Could not archive the project folder."
            }
        }
    }

    // MARK: - Servers

    /// GET /api/client — the caller's servers.
    func listServers() async throws -> [Server] {
        let data = try await get(path: "/api/client")
        return try JSONDecoder().decode(ListResponse<Server>.self, from: data).data.map(\.attributes)
    }

    /// Alias kept from the Phase 1 skeleton.
    func servers() async throws -> [Server] { try await listServers() }

    // MARK: - Files

    /// POST /api/client/servers/{id}/files/write?file={path} — raw UTF-8 body.
    /// The fast single-file sync used after each AI edit.
    func writeFile(serverID: String, remotePath: String, content: String) async throws {
        let encoded = remotePath.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? remotePath
        var request = URLRequest(url: url("/api/client/servers/\(serverID)/files/write?file=\(encoded)"))
        request.httpMethod = "POST"
        authorize(&request)
        request.setValue("text/plain; charset=utf-8", forHTTPHeaderField: "Content-Type")
        let (data, response) = try await session.upload(for: request, from: Data(content.utf8))
        try check(response, data: data)
    }

    /// The one-time signed upload URL for a server's file manager.
    /// POST /api/client/servers/{id}/files/upload
    func uploadURL(forServer serverID: String) async throws -> URL {
        struct Response: Codable { let attributes: Attributes }
        struct Attributes: Codable { let url: String }
        let data = try await request(path: "/api/client/servers/\(serverID)/files/upload", method: "POST", body: nil)
        let urlString = try JSONDecoder().decode(Response.self, from: data).attributes.url
        guard let url = URL(string: urlString) else { throw ClientError.missingUploadURL }
        return url
    }

    /// POSTs the archive to a signed upload URL as multipart/form-data. The
    /// signed URL is the credential — no Authorization header is sent.
    func upload(data: Data, fileName: String, to url: URL) async throws {
        let boundary = "AppwrightBoundary-\(UUID().uuidString)"
        var body = Data()
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"files\"; filename=\"\(fileName)\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: application/zip\r\n\r\n".data(using: .utf8)!)
        body.append(data)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        let (responseData, response) = try await session.upload(for: request, from: body)
        try check(response, data: responseData)
    }

    /// POST /api/client/servers/{id}/files/decompress (extract an uploaded zip).
    func decompress(serverID: String, directory: String, file: String) async throws {
        struct Body: Codable { let root: String; let file: String }
        _ = try await request(
            path: "/api/client/servers/\(serverID)/files/decompress", method: "POST",
            body: try JSONEncoder().encode(Body(root: directory, file: file)))
    }

    /// Zips the local project folder (excluding the sidecar, `.git/`, and any
    /// `.env*` file — secrets never travel inside the archive), uploads it to
    /// the Wings signed URL, and decompresses it at `remoteDirectory`.
    func deployProjectZip(serverID: String, projectDirectory: URL,
                          remoteDirectory: String = "/") async throws {
        let archive = try Self.makeProjectArchive(from: projectDirectory)
        defer { try? FileManager.default.removeItem(at: archive) }
        let signed = try await uploadURL(forServer: serverID)
        try await upload(data: Data(contentsOf: archive), fileName: "project.zip", to: signed)
        try await decompress(serverID: serverID, directory: remoteDirectory, file: "project.zip")
    }

    /// Builds the deploy zip in a staging folder so exclusions are honoured
    /// exactly. Returns the archive URL (caller deletes it).
    static func makeProjectArchive(from projectDirectory: URL) throws -> URL {
        let fm = FileManager.default
        let staging = fm.temporaryDirectory
            .appendingPathComponent("appwright-deploy-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        let excludedTopLevel: Set<String> = [AppConstants.sidecarFileName, ".git", "agent", "Attachments", ".build"]
        let enumerator = fm.enumerator(at: projectDirectory, includingPropertiesForKeys: [.isRegularFileKey])
        while let file = enumerator?.nextObject() as? URL {
            guard (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
            let relative = file.path
                .dropFirst(projectDirectory.path.count)
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let components = relative.split(separator: "/").map(String.init)
            guard let first = components.first, !excludedTopLevel.contains(first) else { continue }
            let name = file.lastPathComponent
            guard !components.contains(".git"), !name.hasPrefix(".env") else { continue }
            let destination = staging.appendingPathComponent(relative)
            try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: file, to: destination)
        }
        let archive = fm.temporaryDirectory
            .appendingPathComponent("appwright-project-\(UUID().uuidString).zip")
        // In-process zip: NSFileCoordinator's .forUploading reading accessor
        // materialises a zip of the staging folder (no zip binary on iOS, and
        // FileManager.zipItem is unavailable to this target). The accessor URL
        // is only valid inside the closure, so copy it out there.
        // `error:` is inout for the duration of the call, so the accessor
        // closure must report its own failure through a separate box.
        var coordinationError: NSError?
        var copyError: NSError?
        var zipped: URL?
        NSFileCoordinator(filePresenter: nil).coordinate(
            readingItemAt: staging, options: [.forUploading], error: &coordinationError
        ) { packagedURL in
            do {
                try fm.copyItem(at: packagedURL, to: archive)
                zipped = archive
            } catch {
                copyError = error as NSError
            }
        }
        try? fm.removeItem(at: staging)
        if let coordinationError { throw coordinationError }
        if let copyError { throw copyError }
        guard let zipped else { throw ClientError.zipFailed }
        return zipped
    }

    // MARK: - Power, variables, commands

    /// POST /api/client/servers/{id}/power — "start" | "stop" | "restart" | "kill".
    func power(serverID: String, action: String) async throws {
        struct Body: Codable { let signal: String }
        _ = try await request(
            path: "/api/client/servers/\(serverID)/power", method: "POST",
            body: try JSONEncoder().encode(Body(signal: action)))
    }

    /// POST /api/client/servers/{id}/command — send a line to the console.
    func sendConsoleCommand(serverID: String, command: String) async throws {
        struct Body: Codable { let command: String }
        _ = try await request(
            path: "/api/client/servers/\(serverID)/command", method: "POST",
            body: try JSONEncoder().encode(Body(command: command)))
    }

    /// POST /api/client/servers/{id}/settings — push startup (egg) variables.
    /// Bot tokens travel ONLY here, never inside the zip.
    func setStartupVariables(serverID: String, variables: [String: String]) async throws {
        _ = try await request(
            path: "/api/client/servers/\(serverID)/settings", method: "POST",
            body: try JSONEncoder().encode(variables))
    }

    /// Single-variable convenience over `setStartupVariables`.
    func updateStartupVariable(serverID: String, key: String, value: String) async throws {
        try await setStartupVariables(serverID: serverID, variables: [key: value])
    }

    // MARK: - WebSocket console credentials

    struct WebSocketCredentials {
        let socket: URL
        let token: String
    }

    /// GET /api/client/servers/{id}/websocket — short-lived JWT + socket URL.
    /// The socket lives on Wings, a different host than the panel: pass
    /// `socket` through verbatim, never derive it from the panel URL.
    func websocketCredentials(serverID: String) async throws -> WebSocketCredentials {
        struct Response: Codable { let attributes: Attributes }
        struct Attributes: Codable { let socket: String; let token: String }
        let data = try await get(path: "/api/client/servers/\(serverID)/websocket")
        let attrs = try JSONDecoder().decode(Response.self, from: data).attributes
        guard let socket = URL(string: attrs.socket) else { throw ClientError.missingUploadURL }
        return WebSocketCredentials(socket: socket, token: attrs.token)
    }

    // MARK: - Plumbing

    private func url(_ path: String) -> URL {
        // Paths may already carry a query string (files/write?file=...).
        if path.contains("?"), baseURL.absoluteString.contains("?") == false {
            var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)!
            let split = path.split(separator: "?", maxSplits: 1)
            components.path = "/" + String(split[0]).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            components.query = String(split[1])
            return components.url ?? baseURL.appendingPathComponent(path)
        }
        return baseURL.appendingPathComponent(path)
    }

    private func authorize(_ request: inout URLRequest) {
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
    }

    private func check(_ response: URLResponse, data: Data) throws {
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw ClientError.http(
                status: http.statusCode,
                body: String(data: data, encoding: .utf8) ?? "")
        }
    }

    private func get(path: String) async throws -> Data {
        try await request(path: path, method: "GET", body: nil)
    }

    private func request(path: String, method: String, body: Data?) async throws -> Data {
        var request = URLRequest(url: url(path))
        request.httpMethod = method
        authorize(&request)
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        let (data, response) = try await session.data(for: request)
        try check(response, data: data)
        return data
    }
}
