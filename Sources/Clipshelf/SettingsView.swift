import AppKit
import Carbon.HIToolbox
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

enum SettingsPane: String, CaseIterable, Identifiable {
    case general = "General"
    case privacy = "Privacy"
    case shortcuts = "Shortcuts"
    case ai = "MCP & AI Tools"

    var id: Self { self }

    var icon: String {
        switch self {
        case .general: "gearshape"
        case .privacy: "hand.raised"
        case .shortcuts: "keyboard"
        case .ai: "point.3.connected.trianglepath.dotted"
        }
    }
}

struct SettingsView: View {
    @ObservedObject var settings: Settings
    @ObservedObject var mcp: MCPServer
    let onEraseHistory: () -> Void
    @State var pane: SettingsPane? = .general

    var body: some View {
        NavigationSplitView {
            List(SettingsPane.allCases, selection: $pane) { p in
                Label(p.rawValue, systemImage: p.icon).font(.title3).padding(.vertical, 3).tag(p)
            }
            .navigationSplitViewColumnWidth(220)
        } detail: {
            let current = pane ?? .general
            Group {
                switch current {
                case .general: GeneralPane(settings: settings, onEraseHistory: onEraseHistory)
                case .privacy: PrivacyPane(settings: settings)
                case .shortcuts: ShortcutsPane(settings: settings)
                case .ai: AIPane(settings: settings, mcp: mcp)
                }
            }
            .navigationTitle(current.rawValue)
        }
        .frame(minWidth: 780, minHeight: 600)
    }
}

// MARK: General

struct GeneralPane: View {
    @ObservedObject var settings: Settings
    let onEraseHistory: () -> Void
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        Form {
            Section {
                Toggle("Open at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, on in
                        do {
                            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                        } catch {
                            launchAtLogin = SMAppService.mainApp.status == .enabled
                        }
                    }
                Toggle(isOn: $settings.runInBackground) {
                    Text("Run in background")
                    Text("Keep Clipshelf out of the Dock. It stays in the menu bar.")
                }
                Toggle("Sound effects", isOn: $settings.soundEffects)
            }

            Section("Paste Items") {
                Picker("Paste items", selection: $settings.pasteToActiveApp) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("To active app")
                        Text("Paste selected items directly into the app you are using.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    .tag(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("To clipboard")
                        Text("Copy selected items to the clipboard to paste yourself later.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    .tag(false)
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
                Toggle("Always paste as plain text", isOn: $settings.alwaysPlainText)
            }

            Section("Keep History") {
                VStack(alignment: .leading, spacing: 8) {
                    Slider(value: Binding(
                        get: { Double(settings.retention.rawValue) },
                        set: { settings.retention = Retention(rawValue: Int($0.rounded())) ?? .month }
                    ), in: 0...4, step: 1)
                    .labelsHidden()
                    .accessibilityLabel("Keep history for")
                    .accessibilityValue(settings.retention.label)
                    // Each label sits under its tick; the end labels align to the edges instead.
                    GeometryReader { g in
                        ForEach(Retention.allCases, id: \.self) { r in
                            let x = g.size.width * CGFloat(r.rawValue) / 4
                            Text(r.label)
                                .frame(width: 90, alignment: r == .day ? .leading : r == .forever ? .trailing : .center)
                                .position(x: r == .day ? 45 : r == .forever ? g.size.width - 45 : x, y: 10)
                        }
                    }
                    .frame(height: 20)
                    .font(.callout)
                    .accessibilityHidden(true)
                    if settings.retention == .forever {
                        Label("Unlimited history may increase your disk space usage", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Items older than a \(settings.retention.label.lowercased()) are deleted. Pinboards are kept.")
                            .foregroundStyle(.secondary)
                    }
                }
                HStack {
                    Spacer()
                    Button("Erase History…", action: onEraseHistory)
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: Privacy

struct PrivacyPane: View {
    @ObservedObject var settings: Settings
    @State private var selected: String?

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $settings.showDuringScreenSharing) {
                    Text("Show during screen sharing")
                    Text("Let others see Clipshelf when you share your screen.")
                }
                Toggle(isOn: $settings.linkPreviews) {
                    Text("Generate link previews")
                    Text("Download titles and images for copied links. This contacts the site, which may use up one-time or tracking links.")
                }
            }
            Section {
                Toggle(isOn: $settings.ignoreConfidential) {
                    Text("Ignore confidential content")
                    Text("Don't save passwords and other items that apps mark as concealed.")
                }
                Toggle(isOn: $settings.ignoreTransient) {
                    Text("Ignore transient content")
                    Text("Don't save temporary data that apps put on the clipboard.")
                }
            }
            Section {
                ForEach(settings.ignoredApps, id: \.self) { id in
                    HStack(spacing: 10) {
                        Image(nsImage: AppIcons.icon(for: id) ?? NSWorkspace.shared.icon(for: .applicationBundle))
                            .resizable().frame(width: 26, height: 26).accessibilityHidden(true)
                        Text(appName(id))
                        if NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) == nil {
                            Text("Not installed").font(.callout).foregroundStyle(.tertiary)
                        }
                        Spacer()
                    }
                    .contentShape(Rectangle())
                    .padding(4)
                    .background(RoundedRectangle(cornerRadius: 6).fill(selected == id ? Color.accentColor.opacity(0.25) : .clear))
                    .onTapGesture { selected = id }
                    .accessibilityAddTraits(selected == id ? [.isButton, .isSelected] : .isButton)
                }
                HStack(spacing: 12) {
                    Button(action: addApp) { Image(systemName: "plus") }
                        .accessibilityLabel("Add app")
                    Button {
                        settings.ignoredApps.removeAll { $0 == selected }
                        selected = nil
                    } label: { Image(systemName: "minus") }
                        .disabled(selected == nil)
                        .accessibilityLabel("Remove selected app")
                    Spacer()
                }
                .buttonStyle(.borderless)
            } header: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Ignore Applications")
                    Text("Don't save content copied from these apps.").font(.callout).foregroundStyle(.secondary)
                        .textCase(nil)
                }
            }
        }
        .formStyle(.grouped)
    }

    private static let knownNames = [
        "com.1password.1password": "1Password", "com.agilebits.onepassword7": "1Password 7",
        "com.bitwarden.desktop": "Bitwarden", "org.keepassxc.keepassxc": "KeePassXC",
        "com.apple.keychainaccess": "Keychain Access", "com.apple.Passwords": "Passwords",
    ]

    private func appName(_ id: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return Self.knownNames[id] ?? id }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    private func addApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            if let id = Bundle(url: url)?.bundleIdentifier, !settings.ignoredApps.contains(id) {
                settings.ignoredApps.append(id)
            }
        }
    }
}

// MARK: Shortcuts

struct ShortcutsPane: View {
    @ObservedObject var settings: Settings

    var body: some View {
        Form {
            Section {
                LabeledContent("Open Clipshelf") {
                    ShortcutRecorder(shortcut: $settings.activateShortcut, needsModifier: true)
                }
                LabeledContent("Start or stop Paste Stack") {
                    ShortcutRecorder(shortcut: $settings.pasteStackShortcut, needsModifier: true)
                }
            }
            Section {
                LabeledContent("Show next pinboard") { ShortcutRecorder(shortcut: $settings.nextBoardShortcut) }
                LabeledContent("Show previous pinboard") { ShortcutRecorder(shortcut: $settings.previousBoardShortcut) }
            }
            Section {
                LabeledContent("Quick paste") {
                    HStack(spacing: 6) {
                        modifierPicker($settings.quickPasteModifier, label: "Quick paste key")
                        Text("+ 1…9")
                    }
                }
                LabeledContent("Plain text mode") {
                    modifierPicker($settings.plainTextModifier, label: "Plain text key")
                }
            } footer: {
                if settings.quickPasteModifier == settings.plainTextModifier {
                    Label("Quick paste and plain text use the same key, so quick paste always pastes plain text.",
                          systemImage: "exclamationmark.triangle")
                } else {
                    Text("Hold the plain text key while pasting to drop formatting.")
                }
            }
            HStack {
                Spacer()
                Button("Reset Shortcuts to Default") { settings.resetShortcuts() }
            }
        }
        .formStyle(.grouped)
    }

    private func modifierPicker(_ binding: Binding<ModifierChoice>, label: String) -> some View {
        Picker(label, selection: binding) {
            ForEach(ModifierChoice.allCases) { Text($0.label).tag($0) }
        }
        .labelsHidden()
        .fixedSize()
    }
}

/// Click, then press the new key combination. Esc cancels.
struct ShortcutRecorder: View {
    @Binding var shortcut: Shortcut?
    var needsModifier = false
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: 4) {
            Button { recording ? stop() : start() } label: {
                Text(recording ? "Type shortcut…" : (shortcut?.display ?? "Record Shortcut"))
                    .frame(width: 130)
            }
            .accessibilityLabel(recording ? "Recording shortcut" : "Shortcut \(shortcut?.display ?? "none"). Click to change")
            Button { shortcut = nil } label: { Image(systemName: "xmark") }
                .buttonStyle(.borderless)
                .opacity(shortcut == nil || recording ? 0 : 1)
                .disabled(shortcut == nil || recording)
                .accessibilityLabel("Clear shortcut")
        }
        .onDisappear(perform: stop)
    }

    private func start() {
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let mods = event.modifierFlags.intersection(Shortcut.relevant)
            if event.keyCode == UInt16(kVK_Escape), mods.isEmpty {
                stop()
                return nil
            }
            // A global shortcut needs ⌘, ⌥ or ⌃, or it would swallow normal typing everywhere.
            if needsModifier, mods.subtracting(.shift).isEmpty {
                NSSound.beep()
                return nil
            }
            shortcut = Shortcut(event: event)
            stop()
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = false
    }
}

// MARK: MCP & AI Tools

struct AIPane: View {
    @ObservedObject var settings: Settings
    @ObservedObject var mcp: MCPServer
    @State private var showCustom = false
    @State private var showAdvanced = false
    @State private var message: String?

    private var url: String { "http://127.0.0.1:\(settings.mcpPort)/mcp" }

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $settings.mcpEnabled) {
                    Text("Enable MCP")
                    Text("Let AI apps on this Mac read your clipboard items and pinboards. Only tools you connect get the access token.")
                }
                if settings.mcpEnabled {
                    HStack(spacing: 8) {
                        Circle().fill(mcp.error == nil ? Color.green : Color.red).frame(width: 8, height: 8)
                            .accessibilityHidden(true)
                        Text(mcp.error ?? url).textSelection(.enabled)
                        if mcp.error == nil { CopyButton(value: url, label: "Copy server URL") }
                        Spacer()
                        Button("Advanced…") { showAdvanced = true }
                    }
                }
            }

            Section("Connected AI Tools") {
                if settings.mcpClients.isEmpty {
                    Text("Nothing connected yet").foregroundStyle(.secondary).frame(maxWidth: .infinity)
                } else {
                    ForEach(settings.mcpClients.sorted { $0.value > $1.value }, id: \.key) { name, date in
                        HStack {
                            Text(name)
                            Spacer()
                            Text("Last used \(date, format: .relative(presentation: .named))").foregroundStyle(.secondary)
                        }
                    }
                }
            }

            HStack {
                Spacer()
                Menu("Connect AI Tool…") {
                    ForEach(AITool.allCases) { tool in
                        Button { connect(tool) } label: {
                            if let icon = AppIcons.small(for: tool.bundleID) {
                                Label { Text(tool.rawValue) } icon: { Image(nsImage: icon) }
                            } else {
                                Text(tool.rawValue)
                            }
                        }
                    }
                    Divider()
                    Button("Custom Tool…") { showCustom = true }
                }
                .fixedSize()
                .disabled(!settings.mcpEnabled || mcp.error != nil)
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $showCustom) { CustomToolSheet(url: url, token: MCPToken.current()) }
        .sheet(isPresented: $showAdvanced) { AdvancedMCPSheet(settings: settings, mcp: mcp) }
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK") {}
        }
    }

    private func connect(_ tool: AITool) {
        do {
            message = try AIConnector.connect(tool, url: url, token: MCPToken.current())
        } catch {
            message = error.localizedDescription
        }
    }
}

struct CopyButton: View {
    let value: String
    let label: String
    @State private var copied = false

    var body: some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(value, forType: .string)
            copied = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
        } label: {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
        }
        .buttonStyle(.borderless)
        .help(label)
        .accessibilityLabel(label)
    }
}

struct CustomToolSheet: View {
    let url: String
    let token: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Image(systemName: "puzzlepiece.extension").font(.system(size: 36)).accessibilityHidden(true)
            Text("Connect Custom Tool").font(.title2.bold())
            Text("Add the following to your AI tool's MCP configuration, as a Streamable HTTP server.")
            field("Server URL", url)
            field("Token", token)
            Text("Send it as the header  Authorization: Bearer <token>").font(.callout).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 520)
    }

    private func field(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            HStack {
                Text(value).font(.body.monospaced()).textSelection(.enabled)
                Spacer()
                CopyButton(value: value, label: "Copy \(title.lowercased())")
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 8).fill(.quaternary))
        }
    }
}

struct AdvancedMCPSheet: View {
    @ObservedObject var settings: Settings
    @ObservedObject var mcp: MCPServer
    @Environment(\.dismiss) private var dismiss
    @State private var port = 0
    @State private var regenerated = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Advanced").font(.title2.bold())
            LabeledContent("Port") {
                TextField("Port", value: $port, format: .number.grouping(.never))
                    .frame(width: 90)
                    .labelsHidden()
            }
            VStack(alignment: .leading, spacing: 6) {
                Button("Regenerate Token") {
                    mcp.regenerateToken()
                    regenerated = true
                }
                Text(regenerated
                     ? "New token made. Connect your AI tools again; the old token no longer works."
                     : "Makes a new token and disconnects every AI tool using the current one.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Save") {
                    settings.mcpPort = port
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!(1024...65535).contains(port))
            }
        }
        .padding(24)
        .frame(width: 420)
        .onAppear { port = settings.mcpPort }
    }
}
