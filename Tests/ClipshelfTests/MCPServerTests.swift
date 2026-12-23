import AppKit
import XCTest
import ClipshelfCore
@testable import Clipshelf

final class MCPServerTests: SandboxTestCase {
    let token = "test-token-123"
    var server: MCPServer!

    override func setUpWithError() throws {
        try super.setUpWithError()
        server = MCPServer(store: store, settings: settings, monitor: monitor, token: token)
        store.update { h in h.add(Clip(kind: .text, text: "the quick brown fox", fingerprint: "t:1"), limit: 100) }
        store.update { h in h.add(Clip(kind: .link, text: "https://example.com", fingerprint: "t:2"), limit: 100) }
    }

    override func tearDownWithError() throws {
        settings.mcpEnabled = false
        server.apply()
        try super.tearDownWithError()
    }

    // MARK: helpers

    func raw(_ text: String) -> HTTPRequest? { HTTPRequest(Data(text.utf8)) }

    func request(_ body: String, method: String = "POST", path: String = "/mcp",
                 auth: String? = nil, origin: String? = nil) -> (status: Int, body: Data?, extra: String) {
        var head = "\(method) \(path) HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Length: \(Data(body.utf8).count)\r\n"
        head += "Authorization: \(auth ?? "Bearer " + token)\r\n"
        if let origin { head += "Origin: \(origin)\r\n" }
        return server.response(to: raw(head + "\r\n" + body)!)
    }

    func rpc(_ method: String, _ params: [String: Any] = [:], id: Int = 1) throws -> [String: Any] {
        let body = String(decoding: try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": id, "method": method, "params": params]), as: UTF8.self)
        let r = request(body)
        XCTAssertEqual(r.status, 200)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(r.body)) as? [String: Any])
    }

    func tool(_ name: String, _ args: [String: Any] = [:]) throws -> (text: String, isError: Bool, content: [[String: Any]]) {
        let result = try XCTUnwrap(try rpc("tools/call", ["name": name, "arguments": args])["result"] as? [String: Any])
        let content = try XCTUnwrap(result["content"] as? [[String: Any]])
        return (content.first?["text"] as? String ?? "", result["isError"] as? Bool ?? false, content)
    }

    func json(_ text: String) throws -> Any { try JSONSerialization.jsonObject(with: Data(text.utf8)) }

    // MARK: HTTP parsing

    func testParserWaitsForTheWholeRequest() {
        XCTAssertNil(raw("POST /mcp HTTP/1.1\r\nContent-Length: 10\r\n"))
        XCTAssertNil(raw("POST /mcp HTTP/1.1\r\nContent-Length: 10\r\n\r\n12345"))
        let r = raw("POST /mcp?x=1 HTTP/1.1\r\nContent-Length: 5\r\nX-Thing:  a:b \r\n\r\n12345extra")
        XCTAssertEqual(r?.path, "/mcp")
        XCTAssertEqual(r?.headers["x-thing"], "a:b")
        XCTAssertEqual(r?.body, Data("12345".utf8))
    }

    func testParserSurvivesHostileContentLength() {
        // Parsing happens before the token check, so it must never crash on bad input.
        XCTAssertNotNil(raw("POST /mcp HTTP/1.1\r\nContent-Length: -5\r\n\r\nabc"))
        XCTAssertNotNil(raw("POST /mcp HTTP/1.1\r\nContent-Length: abc\r\n\r\n"))
        XCTAssertEqual(raw("POST /mcp HTTP/1.1\r\nContent-Length: 99999999999999999999\r\n\r\n")?.body, Data())
        XCTAssertNil(raw("GARBAGE\r\n\r\n"))
        XCTAssertNil(raw("\r\n\r\n"))
    }

    func testFuzzedRequestsNeverCrash() {
        var rng = SystemRandomNumberGenerator()
        let valid = Array("POST /mcp HTTP/1.1\r\nContent-Length: 40\r\nAuthorization: Bearer \(token)\r\n\r\n{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"ping\"}".utf8)
        for i in 0..<5000 {
            var bytes: [UInt8]
            if i.isMultiple(of: 2) {
                bytes = (0..<Int.random(in: 0...300, using: &rng)).map { _ in UInt8.random(in: 0...255, using: &rng) }
                if Bool.random(using: &rng) { bytes += Array("\r\n\r\n".utf8) }
            } else {
                bytes = valid
                for _ in 0..<Int.random(in: 1...8, using: &rng) {
                    let at = Int.random(in: 0..<bytes.count, using: &rng)
                    switch Int.random(in: 0...2, using: &rng) {
                    case 0: bytes[at] = UInt8.random(in: 0...255, using: &rng)
                    case 1: bytes.remove(at: at)
                    default: bytes.insert(Array("-:\r\n 9".utf8).randomElement(using: &rng)!, at: at)
                    }
                    if bytes.isEmpty { break }
                }
            }
            if let req = HTTPRequest(Data(bytes)) { _ = server.response(to: req) }
        }
    }

    // MARK: security

    func testRejectsMissingOrWrongToken() {
        XCTAssertEqual(request("{}", auth: "").status, 401)
        XCTAssertEqual(request("{}", auth: "Bearer wrong").status, 401)
        XCTAssertEqual(request("{}", auth: "Bearer " + token + "x").status, 401)
        XCTAssertEqual(request("{}", auth: token).status, 401)
        XCTAssertTrue(request("{}", auth: "").extra.contains("WWW-Authenticate"))
    }

    func testServerWithoutTokenRejectsEverything() {
        let s = MCPServer(store: store, settings: settings, monitor: monitor)
        let r = s.response(to: raw("POST /mcp HTTP/1.1\r\nAuthorization: Bearer \r\nContent-Length: 2\r\n\r\n{}")!)
        XCTAssertEqual(r.status, 401)
    }

    func testRejectsWebPageOrigins() {
        XCTAssertEqual(request("{}", origin: "https://evil.example").status, 403)
        XCTAssertEqual(request("{}", origin: "http://localhost.evil.example").status, 403)
        XCTAssertEqual(request("{}", origin: "null").status, 403)
        XCTAssertNotEqual(request(#"{"jsonrpc":"2.0","id":1,"method":"ping"}"#, origin: "http://localhost:3000").status, 403)
        XCTAssertNotEqual(request(#"{"jsonrpc":"2.0","id":1,"method":"ping"}"#, origin: "http://127.0.0.1").status, 403)
    }

    func testOtherPathsAndMethods() {
        XCTAssertEqual(request("{}", path: "/").status, 404)
        XCTAssertEqual(request("{}", path: "/mcpx").status, 404)
        let get = request("", method: "GET")
        XCTAssertEqual(get.status, 405)
        XCTAssertTrue(get.extra.contains("Allow: POST"))
    }

    func testConstantTimeEqual() {
        XCTAssertTrue(MCPServer.constantTimeEqual("abc", "abc"))
        XCTAssertFalse(MCPServer.constantTimeEqual("abc", "abd"))
        XCTAssertFalse(MCPServer.constantTimeEqual("abc", "abcd"))
        XCTAssertTrue(MCPServer.constantTimeEqual("", ""))
    }

    // MARK: JSON-RPC

    func testBadJSONIsAParseError() throws {
        let r = request("{oops")
        XCTAssertEqual(r.status, 400)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(r.body)) as? [String: Any])
        XCTAssertEqual((body["error"] as? [String: Any])?["code"] as? Int, -32700)
        XCTAssertEqual(request("[1,2]").status, 400)
    }

    func testNotificationsGet202() {
        XCTAssertEqual(request(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#).status, 202)
    }

    func testInitializeRecordsClientAndEchoesVersion() throws {
        let reply = try rpc("initialize", ["protocolVersion": "2025-03-26", "clientInfo": ["name": "test-client"]])
        let result = try XCTUnwrap(reply["result"] as? [String: Any])
        XCTAssertEqual(result["protocolVersion"] as? String, "2025-03-26")
        XCTAssertNotNil((result["capabilities"] as? [String: Any])?["tools"])
        XCTAssertNotNil(settings.mcpClients["test-client"])
        XCTAssertEqual(reply["id"] as? Int, 1)
    }

    func testLongClientNamesAreTrimmed() throws {
        _ = try rpc("initialize", ["clientInfo": ["name": String(repeating: "x", count: 500)]])
        XCTAssertEqual(settings.mcpClients.keys.first?.count, 80)
    }

    func testStringIdsAreEchoed() throws {
        let r = request(#"{"jsonrpc":"2.0","id":"abc","method":"ping"}"#)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(r.body)) as? [String: Any])
        XCTAssertEqual(body["id"] as? String, "abc")
    }

    func testUnknownMethod() throws {
        let reply = try rpc("nope")
        XCTAssertEqual((reply["error"] as? [String: Any])?["code"] as? Int, -32601)
    }

    func testToolsList() throws {
        let tools = try XCTUnwrap((try rpc("tools/list")["result"] as? [String: Any])?["tools"] as? [[String: Any]])
        XCTAssertEqual(Set(tools.compactMap { $0["name"] as? String }),
                       ["search_clipboard", "get_clip", "list_pinboards", "copy_to_clipboard"])
        for t in tools { XCTAssertNotNil(t["inputSchema"]) }
    }

    // MARK: tools

    func testSearchNewestFirstAndFiltered() throws {
        let all = try XCTUnwrap(try json(tool("search_clipboard").text) as? [[String: Any]])
        XCTAssertEqual(all.map { $0["text"] as? String }, ["https://example.com", "the quick brown fox"])
        let fox = try XCTUnwrap(try json(tool("search_clipboard", ["query": "QUICK fox"]).text) as? [[String: Any]])
        XCTAssertEqual(fox.count, 1)
        XCTAssertEqual(fox[0]["kind"] as? String, "text")
        XCTAssertNotNil(fox[0]["source_app"] == nil ? "ok" : nil)
    }

    func testSearchByType() throws {
        let links = try XCTUnwrap(try json(tool("search_clipboard", ["type": "links"]).text) as? [[String: Any]])
        XCTAssertEqual(links.map { $0["kind"] as? String }, ["link"])
        XCTAssertTrue(try tool("search_clipboard", ["type": "nonsense"]).isError)
    }

    func testSearchLimitIsClamped() throws {
        for i in 0..<150 { store.update { h in h.add(Clip(kind: .text, text: "item \(i)", fingerprint: "t:i\(i)"), limit: 1000) } }
        XCTAssertEqual((try json(tool("search_clipboard", ["limit": 1000]).text) as? [Any])?.count, 100)
        XCTAssertEqual((try json(tool("search_clipboard", ["limit": -3]).text) as? [Any])?.count, 1)
        XCTAssertEqual((try json(tool("search_clipboard", ["limit": "lots"]).text) as? [Any])?.count, 20)
    }

    func testSearchTruncatesLongText() throws {
        store.update { h in h.add(Clip(kind: .text, text: String(repeating: "a", count: 2000), fingerprint: "t:long"), limit: 100) }
        let first = try XCTUnwrap((try json(tool("search_clipboard").text) as? [[String: Any]])?.first)
        XCTAssertEqual(first["truncated"] as? Bool, true)
        XCTAssertLessThanOrEqual((first["text"] as? String)?.count ?? 0, 501)
    }

    func testPinboards() throws {
        let id = store.history.clips[1].id
        store.update { h in h.addBoard("Work"); h.pin(id, to: "Work"); return [] }
        let boards = try XCTUnwrap(try json(tool("list_pinboards").text) as? [[String: Any]])
        XCTAssertEqual(boards.first?["name"] as? String, "Work")
        XCTAssertEqual(boards.first?["clips"] as? Int, 1)
        let pinned = try XCTUnwrap(try json(tool("search_clipboard", ["pinboard": "Work"]).text) as? [[String: Any]])
        XCTAssertEqual(pinned.first?["pinboard"] as? String, "Work")
        XCTAssertTrue(try tool("search_clipboard", ["pinboard": "Nope"]).isError)
    }

    func testGetClipTextAndErrors() throws {
        let id = store.history.clips[1].id.uuidString
        let clip = try XCTUnwrap(try json(tool("get_clip", ["id": id.lowercased()]).text) as? [String: Any])
        XCTAssertEqual(clip["text"] as? String, "the quick brown fox")
        XCTAssertTrue(try tool("get_clip", ["id": UUID().uuidString]).isError)
        XCTAssertTrue(try tool("get_clip", ["id": "not-a-uuid"]).isError)
        XCTAssertTrue(try tool("get_clip").isError)
        XCTAssertTrue(try tool("no_such_tool").isError)
    }

    func testGetClipIncludesImage() throws {
        let png = pngData()
        let name = store.saveImage(png)
        let clip = Clip(kind: .image, imageFile: name, fingerprint: "i:" + name)
        store.update { h in h.add(clip, limit: 100) }
        let content = try tool("get_clip", ["id": clip.id.uuidString]).content
        let image = try XCTUnwrap(content.first { $0["type"] as? String == "image" })
        XCTAssertEqual(image["mimeType"] as? String, "image/png")
        XCTAssertEqual(Data(base64Encoded: image["data"] as? String ?? ""), png)
    }

    func testCopyToClipboardDoesNotCreateANewClip() throws {
        let id = store.history.clips[1].id.uuidString
        XCTAssertFalse(try tool("copy_to_clipboard", ["id": id]).isError)
        XCTAssertEqual(pasteboard.string(forType: .string), "the quick brown fox")
        monitor.poll()
        XCTAssertEqual(store.history.clips.count, 2)
    }

    // MARK: real socket

    func testEndToEndOverLoopback() throws {
        settings.mcpPort = Int.random(in: 49152...60999)
        settings.mcpEnabled = true
        server.apply()
        XCTAssertNil(server.error)
        let url = URL(string: "http://127.0.0.1:\(settings.mcpPort)/mcp")!

        func send(_ auth: String?) -> (Int, [String: Any]?) {
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.httpBody = Data(#"{"jsonrpc":"2.0","id":7,"method":"tools/list"}"#.utf8)
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            if let auth { req.setValue(auth, forHTTPHeaderField: "Authorization") }
            var out: (Int, [String: Any]?) = (0, nil)
            let done = expectation(description: "response")
            URLSession.shared.dataTask(with: req) { data, response, _ in
                out = ((response as? HTTPURLResponse)?.statusCode ?? 0,
                       data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] })
                done.fulfill()
            }.resume()
            wait(for: [done], timeout: 5)
            return out
        }

        XCTAssertEqual(send(nil).0, 401)
        let (status, body) = send("Bearer " + token)
        XCTAssertEqual(status, 200)
        XCTAssertEqual(body?["id"] as? Int, 7)

        settings.mcpEnabled = false
        server.apply()
    }

    func testRefusesPrivilegedPorts() {
        settings.mcpPort = 80
        settings.mcpEnabled = true
        server.apply()
        XCTAssertNotNil(server.error)
        settings.mcpPort = 70000
        server.apply()
        XCTAssertNotNil(server.error)
    }
}
