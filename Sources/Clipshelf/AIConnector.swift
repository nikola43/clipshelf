import AppKit

enum AITool: String, CaseIterable, Identifiable {
    case claudeDesktop = "Claude Desktop"
    case claudeCode = "Claude Code"
    case codex = "Codex"
    case cursor = "Cursor"
    case vscode = "VS Code"
    case windsurf = "Windsurf"

    var id: String { rawValue }

    var bundleID: String {
        switch self {
        case .claudeDesktop, .claudeCode: "com.anthropic.claudefordesktop"
        case .codex: "com.openai.codex"
        case .cursor: "com.todesktop.230313mzl4w4u92"
        case .vscode: "com.microsoft.VSCode"
        case .windsurf: "com.exafunction.windsurf"
        }
    }
}

/// Adds Clipshelf's MCP server to an AI tool's own configuration. Every file it edits is backed up
/// next to the original as *.clipshelf.bak first.
enum AIConnector {
    struct Failure: LocalizedError {
        let errorDescription: String?
    }

    static func connect(_ tool: AITool, url: String, token: String,
                        home: String = FileManager.default.homeDirectoryForCurrentUser.path) throws -> String {
        let auth = "Bearer " + token
        switch tool {
        case .claudeCode:
            guard let claude = find("claude") else {
                throw Failure(errorDescription: "Couldn't find the claude command. Install Claude Code first, or use Custom Tool.")
            }
            _ = run(claude, ["mcp", "remove", "--scope", "user", "clipshelf"])
            let (status, output) = run(claude, ["mcp", "add", "--scope", "user", "--transport", "http", "clipshelf", url,
                                                "--header", "Authorization: \(auth)"])
            guard status == 0 else { throw Failure(errorDescription: "claude mcp add failed: \(output)") }
            return "Added Clipshelf to Claude Code for all your projects. Start a new Claude Code session to use it."

        case .claudeDesktop:
            // Claude Desktop starts MCP servers as commands, so mcp-remote bridges it to the HTTP server.
            guard let runner = find("pnpm") ?? find("npx") else {
                throw Failure(errorDescription: "Claude Desktop needs Node.js (pnpm or npx) to reach Clipshelf. Install Node, or use Custom Tool.")
            }
            let isPnpm = runner.hasSuffix("pnpm")
            let args = (isPnpm ? ["dlx"] : ["-y"]) + ["mcp-remote", url, "--header", "Authorization:${CLIPSHELF_AUTH}"]
            // mcp-remote runs on Node, so node's folder must be on the PATH Claude Desktop gives it.
            let dirs = [runner, find("node")].compactMap { $0.map { ($0 as NSString).deletingLastPathComponent } }
            let path = (dirs + ["/usr/bin", "/bin"]).joined(separator: ":")
            try editJSON(home + "/Library/Application Support/Claude/claude_desktop_config.json") { root in
                var servers = root["mcpServers"] as? [String: Any] ?? [:]
                servers["clipshelf"] = ["command": runner, "args": args, "env": ["CLIPSHELF_AUTH": auth, "PATH": path]]
                root["mcpServers"] = servers
            }
            return "Added Clipshelf to Claude Desktop. Quit and reopen Claude Desktop to use it."

        case .cursor:
            try editJSON(home + "/.cursor/mcp.json") { root in
                var servers = root["mcpServers"] as? [String: Any] ?? [:]
                servers["clipshelf"] = ["url": url, "headers": ["Authorization": auth]]
                root["mcpServers"] = servers
            }
            return "Added Clipshelf to Cursor. Restart Cursor to use it."

        case .vscode:
            try editJSON(home + "/Library/Application Support/Code/User/mcp.json") { root in
                var servers = root["servers"] as? [String: Any] ?? [:]
                servers["clipshelf"] = ["type": "http", "url": url, "headers": ["Authorization": auth]]
                root["servers"] = servers
            }
            return "Added Clipshelf to VS Code. Reload the window to use it."

        case .windsurf:
            try editJSON(home + "/.codeium/windsurf/mcp_config.json") { root in
                var servers = root["mcpServers"] as? [String: Any] ?? [:]
                servers["clipshelf"] = ["serverUrl": url, "headers": ["Authorization": auth]]
                root["mcpServers"] = servers
            }
            return "Added Clipshelf to Windsurf. Restart Windsurf to use it."

        case .codex:
            let file = URL(fileURLWithPath: home + "/.codex/config.toml")
            let old = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
            try backup(file)
            var kept: [String] = []
            var skipping = false
            for line in old.components(separatedBy: "\n") {
                let t = line.trimmingCharacters(in: .whitespaces)
                if t.hasPrefix("[") { skipping = t.hasPrefix("[mcp_servers.clipshelf]") || t.hasPrefix("[mcp_servers.clipshelf.") }
                if !skipping { kept.append(line) }
            }
            var text = kept.joined(separator: "\n").trimmingCharacters(in: .newlines)
            if !text.isEmpty { text += "\n\n" }
            text += "[mcp_servers.clipshelf]\nurl = \"\(url)\"\nhttp_headers = { Authorization = \"\(auth)\" }\n"
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: file, atomically: true, encoding: .utf8)
            return "Added Clipshelf to Codex. Start a new Codex session to use it."
        }
    }

    private static func backup(_ file: URL) throws {
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        let copy = file.appendingPathExtension("clipshelf.bak")
        try? FileManager.default.removeItem(at: copy)
        try FileManager.default.copyItem(at: file, to: copy)
    }

    /// Edits a JSON config, keeping everything else in it. Refuses files it can't parse (JSON with comments).
    private static func editJSON(_ path: String, _ change: (inout [String: Any]) -> Void) throws {
        let file = URL(fileURLWithPath: path)
        var root: [String: Any] = [:]
        if let data = try? Data(contentsOf: file), !data.isEmpty {
            guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                throw Failure(errorDescription: "Couldn't read \(path). It may contain comments. Use Custom Tool and add Clipshelf by hand.")
            }
            root = object
            try backup(file)
        }
        change(&root)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .withoutEscapingSlashes])
        try data.write(to: file, options: .atomic)
    }

    /// Finds a command in the usual install places, then in the user's shell PATH.
    private static func find(_ command: String) -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin"]
            .map { "\($0)/\(command)" }
        if let hit = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) { return hit }
        let (status, out) = run("/bin/zsh", ["-lic", "command -v \(command)"])
        let path = out.components(separatedBy: "\n").last { $0.hasPrefix("/") }?.trimmingCharacters(in: .whitespaces)
        return status == 0 ? path : nil
    }

    private static func run(_ executable: String, _ args: [String]) -> (Int32, String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: executable)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        do { try p.run() } catch { return (-1, error.localizedDescription) }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: data, as: UTF8.self))
    }
}
