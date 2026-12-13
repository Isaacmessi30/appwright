import Foundation

/// Which workspace a project opens in. Stored in a `.workstation.json` sidecar
/// inside the project folder (see `ProjectMetadataStore`), so the original
/// Appwright manifest (`project.json`) and its Swift pipeline stay untouched.
/// A project with no sidecar is an existing Appwright project: `.iosSwift`.
enum ProjectType: String, Codable, CaseIterable, Identifiable {
    case iosSwift = "ios_swift"
    case linuxCode = "linux_code"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .iosSwift: "iOS App"
        case .linuxCode: "Linux / Code"
        }
    }

    var symbolName: String {
        switch self {
        case .iosSwift: "swift"
        case .linuxCode: "terminal"
        }
    }
}

/// The sidecar's contents: `{ "type": ..., "createdAt": <ISO8601>, ... }`.
/// The link fields are optional and absent in sidecars written before Phase 3,
/// so old files decode unchanged. They hold a Pterodactyl server *identifier*
/// and display name only — never an API key or a bot token.
struct WorkstationMetadata: Codable {
    let type: ProjectType
    let createdAt: String
    var linkedServerID: String?
    var linkedServerName: String?
}

/// Reads and writes `.workstation.json` sidecars.
enum ProjectMetadataStore {
    static func sidecarURL(in projectDir: URL) -> URL {
        projectDir.appendingPathComponent(AppConstants.sidecarFileName)
    }

    /// The full sidecar, nil when missing or unreadable.
    static func metadata(in projectDir: URL) -> WorkstationMetadata? {
        guard let data = try? Data(contentsOf: sidecarURL(in: projectDir)) else { return nil }
        return try? JSONDecoder().decode(WorkstationMetadata.self, from: data)
    }

    /// The project's type; `.iosSwift` when the sidecar is missing or unreadable
    /// (every project created before this extension existed).
    static func type(in projectDir: URL) -> ProjectType {
        metadata(in: projectDir)?.type ?? .iosSwift
    }

    /// Writes the sidecar, preserving any existing server link unless new link
    /// values are passed. Passing `linkedServerID: nil` explicitly with
    /// `clearLink: true` unlinks; the default call sites never clear by accident.
    @discardableResult
    static func write(type: ProjectType, in projectDir: URL,
                      linkedServerID: String? = nil, linkedServerName: String? = nil,
                      clearLink: Bool = false) throws -> WorkstationMetadata {
        let existing = metadata(in: projectDir)
        let metadata = WorkstationMetadata(
            type: type,
            createdAt: existing?.createdAt ?? ISO8601DateFormatter().string(from: Date()),
            linkedServerID: clearLink ? nil : (linkedServerID ?? existing?.linkedServerID),
            linkedServerName: clearLink ? nil : (linkedServerName ?? existing?.linkedServerName))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(metadata).write(to: sidecarURL(in: projectDir), options: .atomic)
        return metadata
    }

    /// Links (or unlinks, with nil id) a project to a Pterodactyl server.
    @discardableResult
    static func setLinkedServer(id: String?, name: String?, in projectDir: URL) throws -> WorkstationMetadata {
        guard let id else {
            return try write(type: type(in: projectDir), in: projectDir, clearLink: true)
        }
        return try write(type: type(in: projectDir), in: projectDir,
                         linkedServerID: id, linkedServerName: name)
    }
}

/// Starter files for a new `linuxCode` project. Tokens are read from the
/// environment only — never hardcode a bot token in a template.
enum CodeTemplate: String, CaseIterable, Identifiable {
    case pythonScript
    case telegramBot
    case discordBot
    case javascript
    case goBot

    var id: String { rawValue }

    var name: String {
        switch self {
        case .pythonScript: "Python Script"
        case .telegramBot: "Telegram Bot (Python)"
        case .discordBot: "Discord Bot (Python)"
        case .javascript: "JavaScript / Node"
        case .goBot: "Go Bot"
        }
    }

    var summary: String {
        switch self {
        case .pythonScript: "A plain Python script with an entry point."
        case .telegramBot: "Polls Telegram for messages. Set TELEGRAM_BOT_TOKEN."
        case .discordBot: "A Discord bot skeleton. Set DISCORD_BOT_TOKEN."
        case .javascript: "A Node.js entry point (deploys to a Node egg)."
        case .goBot: "A Go program; builds on the server at deploy time."
        }
    }

    var files: [(name: String, contents: String)] {
        switch self {
        case .pythonScript:
            [("main.py", """
            #!/usr/bin/env python3
            \"\"\"Starter script. Replace with your code.\"\"\"


            def main() -> None:
                print("Hello from Appwright")


            if __name__ == "__main__":
                main()

            """),
             ("requirements.txt", "")]
        case .telegramBot:
            [("main.py", """
            #!/usr/bin/env python3
            \"\"\"Minimal Telegram bot (long polling, stdlib only).

            Set TELEGRAM_BOT_TOKEN in the environment (on the server, use the
            Deploy sheet's variables — never commit a token to this file).
            Built and run on your Aurelius/Pterodactyl server; nothing here
            needs to run on the iPhone around the clock.
            \"\"\"

            import json
            import os
            import urllib.request

            TOKEN = os.environ["TELEGRAM_BOT_TOKEN"]
            API = f"https://api.telegram.org/bot{TOKEN}"


            def call(method: str, **params) -> dict:
                data = json.dumps(params).encode()
                req = urllib.request.Request(f"{API}/{method}", data=data,
                                               headers={"Content-Type": "application/json"})
                with urllib.request.urlopen(req) as resp:
                    return json.load(resp)


            def main() -> None:
                offset = None
                while True:
                    params = {"timeout": 30}
                    if offset is not None:
                        params["offset"] = offset
                    for update in call("getUpdates", **params).get("result", []):
                        offset = update["update_id"] + 1
                        message = update.get("message") or {}
                        chat_id = (message.get("chat") or {}).get("id")
                        text = message.get("text", "")
                        if chat_id is not None:
                            call("sendMessage", chat_id=chat_id,
                                 text=f"You said: {text}" if text else "Hi!")


            if __name__ == "__main__":
                main()

            """),
             ("requirements.txt", "")]
        case .discordBot:
            [("main.py", """
            #!/usr/bin/env python3
            \"\"\"Minimal Discord bot skeleton.

            pip install discord.py  (see requirements.txt; installed on the
            server at deploy time). Set DISCORD_BOT_TOKEN in the environment —
            push it as a server variable at deploy, never into this file.
            \"\"\"

            import os

            import discord

            TOKEN = os.environ["DISCORD_BOT_TOKEN"]


            class Bot(discord.Client):
                async def on_ready(self) -> None:
                    print(f"Logged in as {self.user}")

                async def on_message(self, message: discord.Message) -> None:
                    if message.author == self.user:
                        return
                    if message.content.startswith("!ping"):
                        await message.channel.send("pong")


            if __name__ == "__main__":
                Bot(intents=discord.Intents.default()).run(TOKEN)

            """),
             ("requirements.txt", "discord.py\n")]
        case .javascript:
            [("main.js", """
            // Node.js entry point. Runs on your Pterodactyl Node egg at deploy.
            console.log("Hello from Appwright");

            """),
             ("package.json", """
            {
              "name": "appwright-bot",
              "private": true,
              "type": "commonjs",
              "main": "main.js",
              "scripts": { "start": "node main.js" }
            }

            """)]
        case .goBot:
            [("main.go", """
            // Go entry point. The Go toolchain is NOT on iPhone: this program
            // is compiled on your Aurelius/Pterodactyl server at deploy time.
            package main

            import "fmt"

            func main() {
                fmt.Println("Hello from Appwright")
            }

            """),
             ("go.mod", "module appwrightbot\n\ngo 1.22\n")]
        }
    }
}
