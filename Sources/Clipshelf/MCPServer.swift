import AppKit
import ClipshelfCore
import Network

/// A minimal MCP server (Streamable HTTP, JSON responses only) on 127.0.0.1.
/// Every request needs `Authorization: Bearer <token>`; requests from web pages (a non-local Origin) are refused.
final class MCPServer: ObservableObject {
    @Published private(set) var error: String?
    private let store: ClipStore
    private let settings: Settings
    private let monitor: ClipboardMonitor
    private var listener: NWListener?
    private var token = ""
    private let fixedToken: String?

    /// `token` replaces the Keychain token, for tests.
    init(store: ClipStore, settings: Settings, monitor: ClipboardMonitor, token: String? = nil) {
        fixedToken = token
        self.token = token ?? ""
        self.store = store
        self.settings = settings
        self.monitor = monitor
    }

    /// Starts or stops to match the settings.
    func apply() {
        listener?.cancel()
        listener = nil
        error = nil
        guard settings.mcpEnabled else { return }
        guard (1024...65535).contains(settings.mcpPort), let port = NWEndpoint.Port(rawValue: UInt16(settings.mcpPort)) else {
            error = "Choose a port between 1024 and 65535"
            return
        }
        token = fixedToken ?? MCPToken.current()
        let params = NWParameters.tcp
        params.requiredInterfaceType = .loopback
        params.allowLocalEndpointReuse = true
        do {
            let l = try NWListener(using: params, on: port)
            l.stateUpdateHandler = { [weak self] state in
                if case .failed(let e) = state { self?.error = "Can't use port \(port): \(e.localizedDescription)" }
            }
            l.newConnectionHandler = { [weak self] c in self?.accept(c) }
            l.start(queue: .main)
            listener = l
        } catch {
            self.error = "Can't use port \(port): \(error.localizedDescription)"
        }
    }

    func regenerateToken() {
        token = MCPToken.regenerate()
    }

    // MARK: HTTP

    private func accept(_ c: NWConnection) {
        c.start(queue: .main)
        read(c, Data())
    }

    private func read(_ c: NWConnection, _ buffer: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, error in
            guard let self else { return c.cancel() }
            var buf = buffer
            if let data { buf.append(data) }
            if buf.count > 2_000_000 { return self.send(c, 413, nil) }
            if let request = HTTPRequest(buf) {
                self.respond(c, request)
            } else if done || error != nil {
                c.cancel()
            } else {
                self.read(c, buf)
            }
        }
    }

    private func respond(_ c: NWConnection, _ req: HTTPRequest) {
        let r = response(to: req)
        send(c, r.status, r.body, extra: r.extra)
    }

    /// The HTTP status, JSON body and extra headers for one request.
    func response(to req: HTTPRequest) -> (status: Int, body: Data?, extra: String) {
        guard req.path == "/mcp" else { return (404, nil, "") }
        if let origin = req.headers["origin"], !Self.isLocal(origin: origin) { return (403, nil, "") }
        guard !token.isEmpty, Self.constantTimeEqual(req.headers["authorization"] ?? "", "Bearer " + token) else {
            return (401, nil, "WWW-Authenticate: Bearer\r\n")
        }
        guard req.method == "POST" else { return (405, nil, "Allow: POST\r\n") }
        guard let message = try? JSONSerialization.jsonObject(with: req.body) as? [String: Any],
              let method = message["method"] as? String else {
            return (400, Self.json(["jsonrpc": "2.0", "id": NSNull(),
                                    "error": ["code": -32700, "message": "Parse error"]]), "")
        }
        guard let id = message["id"] else { return (202, nil, "") } // notification
        let params = message["params"] as? [String: Any] ?? [:]
        var reply: [String: Any] = ["jsonrpc": "2.0", "id": id]
        switch handle(method, params) {
        case .success(let result): reply["result"] = result
        case .failure(let e): reply["error"] = ["code": e.code, "message": e.message]
        }
        return (200, Self.json(reply), "")
    }

    private func send(_ c: NWConnection, _ status: Int, _ body: Data?, extra: String = "") {
        let reasons = [200: "OK", 202: "Accepted", 400: "Bad Request", 401: "Unauthorized", 403: "Forbidden",
                       404: "Not Found", 405: "Method Not Allowed", 413: "Payload Too Large"]
        var head = "HTTP/1.1 \(status) \(reasons[status] ?? "")\r\nContent-Length: \(body?.count ?? 0)\r\nConnection: close\r\n"
        if body != nil { head += "Content-Type: application/json\r\n" }
        head += extra + "\r\n"
        c.send(content: Data(head.utf8) + (body ?? Data()), completion: .contentProcessed { _ in c.cancel() })
    }

    static func isLocal(origin: String) -> Bool {
        guard let host = URL(string: origin)?.host() else { return false }
        return ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host)
    }

    static func constantTimeEqual(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        guard x.count == y.count else { return false }
        return zip(x, y).reduce(0) { $0 | ($1.0 ^ $1.1) } == 0
    }

    static func json(_ object: Any) -> Data {
        (try? JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes])) ?? Data()
    }

    // MARK: MCP

    struct RPCError: Error {
        let code: Int
        let message: String
    }

    private func handle(_ method: String, _ params: [String: Any]) -> Result<[String: Any], RPCError> {
        switch method {
        case "initialize":
            if let client = (params["clientInfo"] as? [String: Any])?["name"] as? String {
                settings.mcpClients[String(client.prefix(80))] = Date()
            }
            return .success([
                "protocolVersion": params["protocolVersion"] as? String ?? "2025-06-18",
                "capabilities": ["tools": [:]],
                "serverInfo": ["name": "clipshelf", "version": "1.0"],
                "instructions": "Clipshelf is the user's clipboard history. Search it to find things they copied earlier.",
            ])
        case "ping":
            return .success([:])
        case "tools/list":
            return .success(["tools": Self.tools])
        case "tools/call":
            let name = params["name"] as? String ?? ""
            let args = params["arguments"] as? [String: Any] ?? [:]
            return .success(callTool(name, args))
        default:
            return .failure(RPCError(code: -32601, message: "Method not found: \(method)"))
        }
    }

    private static let tools: [[String: Any]] = [
        [
            "name": "search_clipboard",
            "description": "Search the clipboard history, or one pinboard. Newest first.",
            "inputSchema": ["type": "object", "properties": [
                "query": ["type": "string", "description": "Words that must all appear. Leave empty to list everything."],
                "pinboard": ["type": "string", "description": "Pinboard name. Leave out for the clipboard history."],
                "type": ["type": "string", "enum": ClipCategory.allCases.map(\.rawValue),
                         "description": "Only this type of clip."],
                "limit": ["type": "integer", "minimum": 1, "maximum": 100, "default": 20],
            ]],
            "annotations": ["readOnlyHint": true],
        ],
        [
            "name": "get_clip",
            "description": "Get one clip in full: its whole text, file paths, or image.",
            "inputSchema": ["type": "object", "properties": ["id": ["type": "string"]], "required": ["id"]],
            "annotations": ["readOnlyHint": true],
        ],
        [
            "name": "list_pinboards",
            "description": "List pinboard names and how many clips each holds.",
            "inputSchema": ["type": "object", "properties": [:]],
            "annotations": ["readOnlyHint": true],
        ],
        [
            "name": "copy_to_clipboard",
            "description": "Put a clip back on the system clipboard so the user can paste it.",
            "inputSchema": ["type": "object", "properties": [
                "id": ["type": "string"],
                "plain_text": ["type": "boolean", "default": false],
            ], "required": ["id"]],
        ],
    ]

    private func callTool(_ name: String, _ args: [String: Any]) -> [String: Any] {
        let history = store.history
        func text(_ object: Any) -> [String: Any] {
            let data = (try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .withoutEscapingSlashes])) ?? Data()
            return ["content": [["type": "text", "text": String(decoding: data, as: UTF8.self)]]]
        }
        func failure(_ message: String) -> [String: Any] {
            ["content": [["type": "text", "text": message]], "isError": true]
        }
        func clip(_ args: [String: Any]) -> Clip? {
            guard let id = (args["id"] as? String).flatMap(UUID.init(uuidString:)) else { return nil }
            return history.clips.first { $0.id == id }
        }

        switch name {
        case "search_clipboard":
            let limit = min(max(args["limit"] as? Int ?? 20, 1), 100)
            let board = args["pinboard"] as? String
            if let board, !history.boards.contains(board) { return failure("No pinboard named \(board)") }
            var category: ClipCategory?
            if let type = args["type"] as? String {
                guard let c = ClipCategory(rawValue: type) else { return failure("Unknown type \(type)") }
                category = c
            }
            let items = history.items(in: board, matching: args["query"] as? String ?? "", category: category).prefix(limit)
            return text(items.map { summary($0, maxText: 500) })
        case "get_clip":
            guard let c = clip(args) else { return failure("No clip with that id") }
            var result = text(summary(c, maxText: 200_000))
            if c.kind == .image, let url = store.imageURL(c), let data = try? Data(contentsOf: url), data.count < 5_000_000,
               var content = result["content"] as? [[String: Any]] {
                content.append(["type": "image", "data": data.base64EncodedString(), "mimeType": "image/png"])
                result["content"] = content
            }
            return result
        case "list_pinboards":
            return text(history.boards.map { ["name": $0, "clips": history.items(in: $0, matching: "").count] })
        case "copy_to_clipboard":
            guard let c = clip(args) else { return failure("No clip with that id") }
            Paster.copy(c, plain: args["plain_text"] as? Bool ?? false, store: store, to: monitor.pasteboard)
            monitor.ignoreCurrentChange()
            return text(["copied": c.id.uuidString])
        default:
            return failure("Unknown tool: \(name)")
        }
    }

    private func summary(_ c: Clip, maxText: Int) -> [String: Any] {
        var s: [String: Any] = [
            "id": c.id.uuidString, "kind": c.kind.rawValue,
            "copied_at": ISO8601DateFormatter().string(from: c.date),
        ]
        if let t = c.text, c.kind != .file {
            s["text"] = t.count > maxText ? String(t.prefix(maxText)) + "…" : t
            if t.count > maxText { s["truncated"] = true }
        }
        if let f = c.fileURLs { s["files"] = f }
        if let t = c.linkTitle { s["link_title"] = t }
        if let a = c.sourceName { s["source_app"] = a }
        if let p = c.pinboard { s["pinboard"] = p }
        return s
    }
}

/// Just enough HTTP/1.1 to read one request: request line, headers, Content-Length body.
struct HTTPRequest {
    let method: String
    let path: String
    let headers: [String: String]
    let body: Data

    /// nil while the request is still incomplete.
    init?(_ data: Data) {
        guard let end = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let lines = String(decoding: data[..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        let parts = lines.first?.split(separator: " ") ?? []
        guard parts.count >= 2 else { return nil }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        // Clamped: a negative length would crash prefix(), and this runs before the token check.
        let length = max(0, Int(headers["content-length"] ?? "0") ?? 0)
        let body = data[end.upperBound...]
        guard body.count >= length else { return nil }
        method = String(parts[0])
        path = String(parts[1].split(separator: "?").first ?? "")
        self.headers = headers
        self.body = Data(body.prefix(length))
    }
}
