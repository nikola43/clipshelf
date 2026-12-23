import AppKit
import Carbon.HIToolbox
import ClipshelfCore

/// A global hotkey through Carbon, the only public API for system-wide shortcuts without Accessibility.
final class HotKey {
    private var ref: EventHotKeyRef?
    private let id: UInt32
    private static var actions: [UInt32: () -> Void] = [:]
    private static var installed = false

    init(action: @escaping () -> Void) {
        id = UInt32(Self.actions.count + 1)
        Self.actions[id] = action
        guard !Self.installed else { return }
        Self.installed = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var key = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &key)
            let id = key.id
            DispatchQueue.main.async { HotKey.actions[id]?() }
            return noErr
        }, 1, &spec, nil, nil)
    }

    func register(_ shortcut: Shortcut?) {
        if let ref { UnregisterEventHotKey(ref) }
        ref = nil
        guard let shortcut else { return }
        let id = EventHotKeyID(signature: OSType(0x434C_5348), id: id) // "CLSH"
        RegisterEventHotKey(UInt32(shortcut.keyCode), shortcut.carbonModifiers, id, GetApplicationEventTarget(), 0, &ref)
    }
}

enum Paster {
    /// Puts a clip on the pasteboard. Plain drops rich text, and gives paths instead of files.
    static func copy(_ clip: Clip, plain: Bool, store: ClipStore, to pb: NSPasteboard = .general) {
        pb.clearContents()
        switch clip.kind {
        case .text, .link:
            if !plain, let rtf = clip.rtf { pb.setData(rtf, forType: .rtf) }
            pb.setString(clip.text ?? "", forType: .string)
        case .image:
            if let image = store.image(clip) { pb.writeObjects([image]) }
        case .file:
            if plain {
                pb.setString(clip.text ?? "", forType: .string)
            } else {
                pb.writeObjects((clip.fileURLs ?? []).map { URL(fileURLWithPath: $0) as NSURL })
            }
        }
    }

    static var canPaste: Bool { AXIsProcessTrusted() }

    static func askForAccessibility() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    static func openAccessibilitySettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    /// Marks Clipshelf's own ⌘V, so Paste Stack doesn't treat it as the user's.
    static let eventMarker: Int64 = 0x434C_5348

    /// Sends ⌘V to the frontmost app. A private event source keeps held keys (like Shift) out of it.
    static func sendPaste() {
        let source = CGEventSource(stateID: .privateState)
        let v = CGKeyCode(kVK_ANSI_V)
        let down = CGEvent(keyboardEventSource: source, virtualKey: v, keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: v, keyDown: false)
        down?.flags = .maskCommand
        up?.flags = .maskCommand
        down?.setIntegerValueField(.eventSourceUserData, value: eventMarker)
        up?.setIntegerValueField(.eventSourceUserData, value: eventMarker)
        down?.post(tap: .cgAnnotatedSessionEventTap)
        up?.post(tap: .cgAnnotatedSessionEventTap)
    }
}

enum Sounds {
    static func play(_ name: String, if enabled: Bool) {
        guard enabled else { return }
        NSSound(named: NSSound.Name(name))?.play()
    }
}
