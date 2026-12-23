import AppKit
import Carbon.HIToolbox
import Security

/// A key plus modifiers, recorded from a real key press.
struct Shortcut: Codable, Equatable {
    var keyCode: UInt16
    var modifiers: UInt
    var key: String

    static let relevant: NSEvent.ModifierFlags = [.command, .option, .control, .shift]

    init(keyCode: UInt16, modifiers: NSEvent.ModifierFlags, key: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers.intersection(Self.relevant).rawValue
        self.key = key
    }

    init(event: NSEvent) {
        let names: [Int: String] = [
            kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
            kVK_Return: "↩", kVK_Tab: "⇥", kVK_Space: "Space", kVK_Delete: "⌫", kVK_Escape: "⎋",
            kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
            kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
        ]
        let key = names[Int(event.keyCode)] ?? (event.charactersIgnoringModifiers ?? "?").uppercased()
        self.init(keyCode: event.keyCode, modifiers: event.modifierFlags, key: key)
    }

    var flags: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifiers) }

    var display: String {
        var s = ""
        if flags.contains(.control) { s += "⌃" }
        if flags.contains(.option) { s += "⌥" }
        if flags.contains(.shift) { s += "⇧" }
        if flags.contains(.command) { s += "⌘" }
        return s + key
    }

    var carbonModifiers: UInt32 {
        var m = 0
        if flags.contains(.command) { m |= cmdKey }
        if flags.contains(.option) { m |= optionKey }
        if flags.contains(.control) { m |= controlKey }
        if flags.contains(.shift) { m |= shiftKey }
        return UInt32(m)
    }

    func matches(_ event: NSEvent) -> Bool {
        event.keyCode == keyCode && event.modifierFlags.intersection(Self.relevant) == flags
    }

    static let defaultActivate = Shortcut(keyCode: UInt16(kVK_ANSI_V), modifiers: [.command, .shift], key: "V")
    static let defaultNextBoard = Shortcut(keyCode: UInt16(kVK_RightArrow), modifiers: [.command], key: "→")
    static let defaultPreviousBoard = Shortcut(keyCode: UInt16(kVK_LeftArrow), modifiers: [.command], key: "←")
    static let defaultPasteStack = Shortcut(keyCode: UInt16(kVK_ANSI_C), modifiers: [.command, .shift], key: "C")
}

enum ModifierChoice: String, CaseIterable, Identifiable {
    case command, option, control, shift
    var id: String { rawValue }

    var flag: NSEvent.ModifierFlags {
        switch self {
        case .command: .command
        case .option: .option
        case .control: .control
        case .shift: .shift
        }
    }

    var label: String {
        switch self {
        case .command: "⌘ Command"
        case .option: "⌥ Option"
        case .control: "⌃ Control"
        case .shift: "⇧ Shift"
        }
    }

    var symbol: String { String(label.prefix(1)) }
}

/// How long history is kept. Index matches the slider position.
enum Retention: Int, CaseIterable {
    case day, week, month, year, forever

    var label: String { ["Day", "Week", "Month", "Year", "Forever"][rawValue] }

    var cutoff: Date? {
        let days: Double? = [1, 7, 31, 366, nil][rawValue]
        return days.map { Date(timeIntervalSinceNow: -$0 * 86400) }
    }
}

final class Settings: ObservableObject {
    private let defaults: UserDefaults

    /// Password managers and Keychain. Most also mark copies as concealed, which is skipped anyway.
    static let defaultIgnoredApps = [
        "com.apple.keychainaccess", "com.apple.Passwords", "com.1password.1password",
        "com.agilebits.onepassword7", "com.bitwarden.desktop", "org.keepassxc.keepassxc",
    ]

    // General
    @Published var runInBackground: Bool { didSet { save(runInBackground, "runInBackground") } }
    @Published var soundEffects: Bool { didSet { save(soundEffects, "soundEffects") } }
    @Published var pasteToActiveApp: Bool { didSet { save(pasteToActiveApp, "pasteToActiveApp") } }
    @Published var alwaysPlainText: Bool { didSet { save(alwaysPlainText, "alwaysPlainText") } }
    @Published var retention: Retention { didSet { save(retention.rawValue, "retention") } }
    @Published var paused: Bool { didSet { save(paused, "paused") } }

    // Privacy
    @Published var showDuringScreenSharing: Bool { didSet { save(showDuringScreenSharing, "showDuringScreenSharing") } }
    @Published var linkPreviews: Bool { didSet { save(linkPreviews, "linkPreviews") } }
    @Published var ignoreConfidential: Bool { didSet { save(ignoreConfidential, "ignoreConfidential") } }
    @Published var ignoreTransient: Bool { didSet { save(ignoreTransient, "ignoreTransient") } }
    @Published var ignoredApps: [String] { didSet { save(ignoredApps, "ignoredApps") } }

    // Shortcuts
    @Published var activateShortcut: Shortcut? { didSet { saveShortcut(activateShortcut, "activateShortcut") } }
    @Published var nextBoardShortcut: Shortcut? { didSet { saveShortcut(nextBoardShortcut, "nextBoardShortcut") } }
    @Published var previousBoardShortcut: Shortcut? { didSet { saveShortcut(previousBoardShortcut, "previousBoardShortcut") } }
    @Published var pasteStackShortcut: Shortcut? { didSet { saveShortcut(pasteStackShortcut, "pasteStackShortcut") } }
    @Published var quickPasteModifier: ModifierChoice { didSet { save(quickPasteModifier.rawValue, "quickPasteModifier") } }
    @Published var plainTextModifier: ModifierChoice { didSet { save(plainTextModifier.rawValue, "plainTextModifier") } }

    // MCP & AI tools
    @Published var mcpEnabled: Bool { didSet { save(mcpEnabled, "mcpEnabled") } }
    @Published var mcpPort: Int { didSet { save(mcpPort, "mcpPort") } }
    /// Client name → last time it connected, as reported by the MCP initialize request.
    @Published var mcpClients: [String: Date] { didSet { defaults.set(mcpClients, forKey: "mcpClients") } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: [
            "runInBackground": true, "soundEffects": true, "pasteToActiveApp": true,
            "retention": Retention.month.rawValue, "showDuringScreenSharing": false, "linkPreviews": false,
            "ignoreConfidential": true, "ignoreTransient": true, "ignoredApps": Self.defaultIgnoredApps,
            "quickPasteModifier": ModifierChoice.command.rawValue, "plainTextModifier": ModifierChoice.shift.rawValue,
            "mcpEnabled": false, "mcpPort": 47821,
        ])
        let d = defaults
        runInBackground = d.bool(forKey: "runInBackground")
        soundEffects = d.bool(forKey: "soundEffects")
        pasteToActiveApp = d.bool(forKey: "pasteToActiveApp")
        alwaysPlainText = d.bool(forKey: "alwaysPlainText")
        retention = Retention(rawValue: d.integer(forKey: "retention")) ?? .month
        paused = d.bool(forKey: "paused")
        showDuringScreenSharing = d.bool(forKey: "showDuringScreenSharing")
        linkPreviews = d.bool(forKey: "linkPreviews")
        ignoreConfidential = d.bool(forKey: "ignoreConfidential")
        ignoreTransient = d.bool(forKey: "ignoreTransient")
        ignoredApps = d.stringArray(forKey: "ignoredApps") ?? Self.defaultIgnoredApps
        activateShortcut = Self.loadShortcut(d, "activateShortcut", default: .defaultActivate)
        nextBoardShortcut = Self.loadShortcut(d, "nextBoardShortcut", default: .defaultNextBoard)
        previousBoardShortcut = Self.loadShortcut(d, "previousBoardShortcut", default: .defaultPreviousBoard)
        pasteStackShortcut = Self.loadShortcut(d, "pasteStackShortcut", default: .defaultPasteStack)
        quickPasteModifier = ModifierChoice(rawValue: d.string(forKey: "quickPasteModifier") ?? "") ?? .command
        plainTextModifier = ModifierChoice(rawValue: d.string(forKey: "plainTextModifier") ?? "") ?? .shift
        mcpEnabled = d.bool(forKey: "mcpEnabled")
        mcpPort = d.integer(forKey: "mcpPort")
        mcpClients = d.dictionary(forKey: "mcpClients") as? [String: Date] ?? [:]
    }

    func resetShortcuts() {
        activateShortcut = .defaultActivate
        nextBoardShortcut = .defaultNextBoard
        previousBoardShortcut = .defaultPreviousBoard
        pasteStackShortcut = .defaultPasteStack
        quickPasteModifier = .command
        plainTextModifier = .shift
    }

    private func save(_ value: Any, _ key: String) { defaults.set(value, forKey: key) }

    /// A cleared shortcut is stored as empty data, so it stays cleared instead of returning to the default.
    private func saveShortcut(_ s: Shortcut?, _ key: String) {
        defaults.set(s.flatMap { try? JSONEncoder().encode($0) } ?? Data(), forKey: key)
    }

    private static func loadShortcut(_ d: UserDefaults, _ key: String, default value: Shortcut) -> Shortcut? {
        guard let data = d.data(forKey: key) else { return value }
        return try? JSONDecoder().decode(Shortcut.self, from: data)
    }
}

/// The MCP bearer token, kept in the login Keychain rather than in preferences.
enum MCPToken {
    private static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "app.clipshelf.Clipshelf.mcp",
        kSecAttrAccount as String: "token",
    ]

    static func current() -> String {
        var q = query
        q[kSecReturnData as String] = true
        var out: CFTypeRef?
        if SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess,
           let data = out as? Data, let token = String(data: data, encoding: .utf8) {
            return token
        }
        return regenerate()
    }

    @discardableResult
    static func regenerate() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let token = Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        SecItemDelete(query as CFDictionary)
        var add = query
        add[kSecValueData as String] = Data(token.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
        return token
    }
}
