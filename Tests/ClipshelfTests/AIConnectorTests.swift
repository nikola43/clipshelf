import XCTest
@testable import Clipshelf

/// Runs the config writers against a temporary home folder.
final class AIConnectorTests: XCTestCase {
    var home: String!
    let url = "http://127.0.0.1:47821/mcp"

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("clipshelf-home-\(UUID().uuidString)").path
        try FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(atPath: home) }

    func read(_ path: String) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: home + path))) as? [String: Any])
    }

    func write(_ path: String, _ text: String) throws {
        let file = URL(fileURLWithPath: home + path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: file, atomically: true, encoding: .utf8)
    }

    func testCursorCreatesConfig() throws {
        _ = try AIConnector.connect(.cursor, url: url, token: "T", home: home)
        let entry = try XCTUnwrap((try read("/.cursor/mcp.json")["mcpServers"] as? [String: Any])?["clipshelf"] as? [String: Any])
        XCTAssertEqual(entry["url"] as? String, url)
        XCTAssertEqual((entry["headers"] as? [String: String])?["Authorization"], "Bearer T")
    }

    func testCursorKeepsOtherServersAndBacksUp() throws {
        let original = #"{"mcpServers":{"other":{"command":"x"}},"theme":"dark"}"#
        try write("/.cursor/mcp.json", original)
        _ = try AIConnector.connect(.cursor, url: url, token: "T", home: home)
        let root = try read("/.cursor/mcp.json")
        XCTAssertEqual(root["theme"] as? String, "dark")
        XCTAssertNotNil((root["mcpServers"] as? [String: Any])?["other"])
        XCTAssertNotNil((root["mcpServers"] as? [String: Any])?["clipshelf"])
        XCTAssertEqual(try String(contentsOfFile: home + "/.cursor/mcp.json.clipshelf.bak", encoding: .utf8), original)
    }

    func testReconnectReplacesTheOldToken() throws {
        _ = try AIConnector.connect(.cursor, url: url, token: "OLD", home: home)
        _ = try AIConnector.connect(.cursor, url: url, token: "NEW", home: home)
        let entry = (try read("/.cursor/mcp.json")["mcpServers"] as? [String: Any])?["clipshelf"] as? [String: Any]
        XCTAssertEqual((entry?["headers"] as? [String: String])?["Authorization"], "Bearer NEW")
    }

    func testRefusesJSONItCannotParseAndLeavesItAlone() throws {
        let original = "{\n  // a comment\n  \"mcpServers\": {}\n}"
        try write("/.cursor/mcp.json", original)
        XCTAssertThrowsError(try AIConnector.connect(.cursor, url: url, token: "T", home: home))
        XCTAssertEqual(try String(contentsOfFile: home + "/.cursor/mcp.json", encoding: .utf8), original)
    }

    func testVSCodeUsesServersWithHttpType() throws {
        _ = try AIConnector.connect(.vscode, url: url, token: "T", home: home)
        let entry = try XCTUnwrap((try read("/Library/Application Support/Code/User/mcp.json")["servers"] as? [String: Any])?["clipshelf"] as? [String: Any])
        XCTAssertEqual(entry["type"] as? String, "http")
        XCTAssertEqual(entry["url"] as? String, url)
    }

    func testWindsurfUsesServerUrl() throws {
        _ = try AIConnector.connect(.windsurf, url: url, token: "T", home: home)
        let entry = try XCTUnwrap((try read("/.codeium/windsurf/mcp_config.json")["mcpServers"] as? [String: Any])?["clipshelf"] as? [String: Any])
        XCTAssertEqual(entry["serverUrl"] as? String, url)
    }

    func testCodexAddsOneTableAndKeepsTheRest() throws {
        let original = """
        model = "o3"

        [mcp_servers.other]
        command = "x"

        [mcp_servers.clipshelf]
        url = "old"

        [mcp_servers.clipshelf.env]
        A = "1"

        [profiles.fast]
        model = "mini"
        """
        try write("/.codex/config.toml", original)
        _ = try AIConnector.connect(.codex, url: url, token: "T", home: home)
        _ = try AIConnector.connect(.codex, url: url, token: "T2", home: home)
        let text = try String(contentsOfFile: home + "/.codex/config.toml", encoding: .utf8)
        XCTAssertEqual(text.components(separatedBy: "[mcp_servers.clipshelf]").count - 1, 1)
        XCTAssertFalse(text.contains("url = \"old\""))
        XCTAssertFalse(text.contains("[mcp_servers.clipshelf.env]"))
        XCTAssertTrue(text.contains("model = \"o3\""))
        XCTAssertTrue(text.contains("[mcp_servers.other]"))
        XCTAssertTrue(text.contains("[profiles.fast]\nmodel = \"mini\""))
        XCTAssertTrue(text.contains("Authorization = \"Bearer T2\""))
        XCTAssertTrue(FileManager.default.fileExists(atPath: home + "/.codex/config.toml.clipshelf.bak"))
    }

    func testCodexCreatesConfig() throws {
        _ = try AIConnector.connect(.codex, url: url, token: "T", home: home)
        let text = try String(contentsOfFile: home + "/.codex/config.toml", encoding: .utf8)
        XCTAssertTrue(text.hasPrefix("[mcp_servers.clipshelf]"))
    }
}
