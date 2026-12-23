import AppKit
import Carbon.HIToolbox
import ClipshelfCore
import SwiftUI

/// Copies collected in order; each ⌘V then pastes the next one, first copied first.
final class PasteStack: ObservableObject {
    @Published private(set) var items: [Clip] = []
    @Published private(set) var isActive = false

    func start() { items = []; isActive = true }
    func stop() { items = []; isActive = false }
    func add(_ clip: Clip) { if isActive { items.append(clip) } }
    func popNext() -> Clip? { items.isEmpty ? nil : items.removeFirst() }
}

/// Runs Paste Stack: a keyboard event tap (needs Accessibility) swaps the next item onto the
/// clipboard the moment you press ⌘V, before the app you're pasting into reads it.
final class PasteStackController {
    let stack = PasteStack()
    private let store: ClipStore
    private let settings: Settings
    private let monitor: ClipboardMonitor
    fileprivate var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private let hud: NSPanel

    init(store: ClipStore, settings: Settings, monitor: ClipboardMonitor) {
        self.store = store
        self.settings = settings
        self.monitor = monitor
        hud = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 300, height: 190),
                      styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: true)
        hud.isOpaque = false
        hud.backgroundColor = .clear
        hud.hasShadow = true
        hud.level = .statusBar
        hud.ignoresMouseEvents = true
        hud.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        hud.contentView = NSHostingView(rootView: PasteStackHUD(stack: stack, settings: settings))
    }

    func toggle() { stack.isActive ? stop() : start() }

    func start() {
        guard Paster.canPaste else { return Paster.askForAccessibility() }
        guard installTap() else { return }
        stack.start()
        hud.sharingType = settings.showDuringScreenSharing ? .readOnly : .none
        if let f = NSScreen.main?.visibleFrame {
            hud.setFrameOrigin(NSPoint(x: f.maxX - hud.frame.width - 12, y: f.maxY - hud.frame.height - 12))
        }
        hud.orderFrontRegardless()
        Sounds.play("Tink", if: settings.soundEffects)
    }

    func stop() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil
        source = nil
        stack.stop()
        hud.orderOut(nil)
    }

    func captured(_ clip: Clip) { stack.add(clip) }

    /// The user pressed ⌘V: put the next item on the clipboard before the app reads it.
    fileprivate func willPaste() {
        guard let clip = stack.popNext() else { return }
        Paster.copy(clip, plain: settings.alwaysPlainText, store: store, to: monitor.pasteboard)
        monitor.ignoreCurrentChange()
        if stack.items.isEmpty {
            // After the app has read the last item.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                self?.stop()
                Sounds.play("Pop", if: self?.settings.soundEffects ?? false)
            }
        }
    }

    private func installTap() -> Bool {
        let callback: CGEventTapCallBack = { _, type, event, refcon in
            guard let refcon else { return Unmanaged.passUnretained(event) }
            let me = Unmanaged<PasteStackController>.fromOpaque(refcon).takeUnretainedValue()
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let tap = me.tap { CGEvent.tapEnable(tap: tap, enable: true) }
            } else if type == .keyDown, PasteStackController.isUserPaste(event) {
                me.willPaste()
            }
            return Unmanaged.passUnretained(event)
        }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                          eventsOfInterest: CGEventMask(1 << CGEventType.keyDown.rawValue),
                                          callback: callback, userInfo: Unmanaged.passUnretained(self).toOpaque())
        else { return false }
        self.tap = tap
        source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    /// ⌘V pressed by the user: not repeated, no other modifiers, and not Clipshelf's own paste.
    static func isUserPaste(_ event: CGEvent) -> Bool {
        let mods = event.flags.intersection([.maskCommand, .maskShift, .maskAlternate, .maskControl])
        return event.getIntegerValueField(.keyboardEventKeycode) == Int64(kVK_ANSI_V)
            && mods == .maskCommand
            && event.getIntegerValueField(.keyboardEventAutorepeat) == 0
            && event.getIntegerValueField(.eventSourceUserData) != Paster.eventMarker
    }
}

extension Clip {
    /// One line describing the clip, for lists.
    var oneLine: String {
        switch kind {
        case .image: return "Image"
        case .file:
            let names = (fileURLs ?? []).map { ($0 as NSString).lastPathComponent }
            return names.count == 1 ? names[0] : "\(names.count) files"
        case .text, .link:
            return (text ?? "").split(whereSeparator: \.isNewline).first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        }
    }
}

struct PasteStackHUD: View {
    @ObservedObject var stack: PasteStack
    @ObservedObject var settings: Settings

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Paste Stack", systemImage: "square.stack.3d.up.fill").font(.headline)
                Spacer()
                Text("\(stack.items.count)").font(.headline.monospacedDigit())
                    .padding(.horizontal, 8).padding(.vertical, 2)
                    .background(Capsule().fill(Color.accentColor.opacity(0.8)))
            }
            if stack.items.isEmpty {
                Text("Copy the items you need, then press ⌘V to paste them in the same order.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Array(stack.items.prefix(4).enumerated()), id: \.offset) { i, clip in
                    HStack(spacing: 8) {
                        Text("\(i + 1)").monospacedDigit().foregroundStyle(.secondary)
                        Text(clip.oneLine).lineLimit(1)
                    }
                    .fontWeight(i == 0 ? .semibold : .regular)
                }
                if stack.items.count > 4 { Text("and \(stack.items.count - 4) more").foregroundStyle(.secondary) }
            }
            Spacer(minLength: 0)
            Text("⌘V pastes the next item" + (settings.pasteStackShortcut.map { " · \($0.display) stops" } ?? ""))
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(width: 300, height: 190, alignment: .topLeading)
        .background(VisualEffect())
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.12)))
    }
}
