import AppKit
import Combine
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let settings = Settings()
    private let store = ClipStore()
    private lazy var monitor = ClipboardMonitor(store: store, settings: settings)
    private lazy var mcp = MCPServer(store: store, settings: settings, monitor: monitor)
    private lazy var panel: PanelController = {
        let p = PanelController(store: store, settings: settings, monitor: monitor)
        p.model.onOpenSettings = { [weak self] in self?.openSettings() }
        p.model.onClearHistory = { [weak self] in self?.eraseHistory() }
        return p
    }()
    private lazy var pasteStack = PasteStackController(store: store, settings: settings, monitor: monitor)
    private var statusItem: NSStatusItem!
    private var hotKey: HotKey?
    private var stackHotKey: HotKey?
    private var settingsWindow: NSWindow?
    private var welcomeWindow: NSWindow?
    private var initialPane: SettingsPane = .general
    private var observers: [AnyCancellable] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "list.clipboard", accessibilityDescription: "Clipshelf")
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        monitor.onCapture = { [weak self] in self?.pasteStack.captured($0) }
        monitor.start()
        hotKey = HotKey { [weak self] in self?.panel.toggle() }
        stackHotKey = HotKey { [weak self] in self?.pasteStack.toggle() }
        panel.model.onTogglePasteStack = { [weak self] in self?.panel.hide(); self?.pasteStack.toggle() }
        panel.model.pasteStackActive = { [weak self] in self?.pasteStack.stack.isActive ?? false }

        // @Published fires before the value is stored, so each reaction runs on the next turn of the run loop.
        observers = [
            settings.$activateShortcut.receive(on: RunLoop.main).sink { [weak self] in self?.hotKey?.register($0) },
            settings.$pasteStackShortcut.receive(on: RunLoop.main).sink { [weak self] in self?.stackHotKey?.register($0) },
            settings.$runInBackground.receive(on: RunLoop.main).sink { [weak self] in self?.applyDockIcon($0) },
            settings.$retention.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in self?.monitor.prune() },
            settings.$mcpEnabled.combineLatest(settings.$mcpPort).receive(on: RunLoop.main)
                .sink { [weak self] _ in self?.mcp.apply() },
        ]

        if !UserDefaults.standard.bool(forKey: "didShowWelcome") || CommandLine.arguments.contains("--show-welcome") {
            showWelcome()
        }
        if CommandLine.arguments.contains("--show-shelf") {
            panel.keepOpen = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.panel.show() }
        }
        // --show-settings or --show-settings=privacy|shortcuts|ai opens Settings at launch.
        if let arg = CommandLine.arguments.first(where: { $0.hasPrefix("--show-settings") }) {
            let name = arg.split(separator: "=").dropFirst().first.map(String.init) ?? "general"
            initialPane = SettingsPane.allCases.first { "\($0)" == name } ?? .general
            openSettings()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        store.saveNow()
    }

    /// With a Dock icon, clicking it should bring up Settings rather than do nothing.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { openSettings() }
        return true
    }

    private func applyDockIcon(_ background: Bool) {
        NSApp.setActivationPolicy(background ? .accessory : .regular)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let open = menu.addItem(withTitle: "Open Clipshelf", action: #selector(openPanel), keyEquivalent: "")
        if let s = settings.activateShortcut {
            open.title = "Open Clipshelf (\(s.display))"
        }
        menu.addItem(withTitle: settings.paused ? "Resume Capturing" : "Pause Capturing",
                     action: #selector(togglePause), keyEquivalent: "")
        let stack = menu.addItem(withTitle: pasteStack.stack.isActive ? "Stop Paste Stack" : "Start Paste Stack",
                                 action: #selector(togglePasteStack), keyEquivalent: "")
        if let s = settings.pasteStackShortcut { stack.title += " (\(s.display))" }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        menu.addItem(withTitle: "Erase History…", action: #selector(eraseHistory), keyEquivalent: "")
        menu.addItem(withTitle: "Welcome Guide", action: #selector(showWelcome), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Clipshelf", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.items.forEach { if $0.action != #selector(NSApplication.terminate(_:)) { $0.target = self } }
    }

    @objc private func openPanel() { panel.show() }

    @objc private func showWelcome() {
        if welcomeWindow == nil {
            let view = WelcomeView(settings: settings) { [weak self] in
                UserDefaults.standard.set(true, forKey: "didShowWelcome")
                self?.welcomeWindow?.close()
                self?.panel.show()
            }
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.title = "Welcome to Clipshelf"
            window.styleMask = [.titled, .closable, .fullSizeContentView]
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isReleasedWhenClosed = false
            window.center()
            welcomeWindow = window
        }
        NSApp.activate()
        welcomeWindow?.makeKeyAndOrderFront(nil)
    }

    @objc private func togglePause() { settings.paused.toggle() }

    @objc private func togglePasteStack() { pasteStack.toggle() }

    @objc private func openSettings() {
        if settingsWindow == nil {
            let view = SettingsView(settings: settings, mcp: mcp, onEraseHistory: { [weak self] in self?.eraseHistory() },
                                    pane: initialPane)
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.title = "Clipshelf Settings"
            window.styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
            window.toolbarStyle = .unified
            window.setContentSize(NSSize(width: 820, height: 640))
            window.isReleasedWhenClosed = false
            settingsWindow = window
            window.center()
        }
        NSApp.activate()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    @objc private func eraseHistory() {
        let count = store.history.items(in: nil, matching: "").count
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "Erase clipboard history?"
        alert.informativeText = "This permanently deletes \(count) items. Pinboards are kept."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Erase History")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn {
            store.update { $0.clearHistory() }
        }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
