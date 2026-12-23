import AppKit
import Carbon.HIToolbox
import Combine
import ClipshelfCore
import AVFoundation
import QuickLookThumbnailing
import UniformTypeIdentifiers
import SwiftUI

final class PanelModel: ObservableObject {
    let store: ClipStore
    let settings: Settings
    @Published var query = "" { didSet { filtersChanged() } }
    @Published var board: String? { didSet { filtersChanged() } }
    @Published var category: ClipCategory? { didSet { filtersChanged() } }
    /// Bundle id of the app to show clips from.
    @Published var app: String? { didSet { filtersChanged() } }
    @Published var selection = 0
    /// Cards picked with ⌘-click or ⇧-click, pasted together.
    @Published var marked: Set<UUID> = []
    @Published var namingBoard = false
    @Published var newBoardName = ""
    /// The pinboard being renamed, while namingBoard.
    @Published var renamingBoard: String?
    @Published var editing: Clip?
    @Published var editText = ""
    @Published var focusToken = UUID()
    private var pendingPin: UUID?
    var onPaste: ((Clip, Bool) -> Void)?
    var onOpenSettings: (() -> Void)?
    var onClearHistory: (() -> Void)?
    var onPreview: (() -> Void)?
    var onTogglePasteStack: (() -> Void)?
    var pasteStackActive: () -> Bool = { false }
    private var forward: [AnyCancellable] = []

    init(store: ClipStore, settings: Settings) {
        self.store = store
        self.settings = settings
        forward = [
            store.objectWillChange.sink { [weak self] in self?.objectWillChange.send() },
            settings.objectWillChange.sink { [weak self] in self?.objectWillChange.send() },
        ]
    }

    var items: [Clip] { store.history.items(in: board, matching: query, category: category, app: app) }
    var boards: [String] { store.history.boards }

    private func filtersChanged() {
        selection = 0
        marked = []
    }

    func reset() {
        query = ""
        category = nil
        app = nil
        selection = 0
        marked = []
        namingBoard = false
        renamingBoard = nil
        editing = nil
        focusToken = UUID()
    }

    var selectedClip: Clip? {
        let list = items
        return list.indices.contains(selection) ? list[selection] : nil
    }

    /// Plain click selects; ⌘-click adds or removes a card; ⇧-click picks a range.
    func click(_ index: Int, modifiers: NSEvent.ModifierFlags) {
        let list = items
        guard list.indices.contains(index) else { return }
        if modifiers.contains(.command) {
            if marked.isEmpty, list.indices.contains(selection) { marked.insert(list[selection].id) }
            if marked.contains(list[index].id) { marked.remove(list[index].id) } else { marked.insert(list[index].id) }
        } else if modifiers.contains(.shift) {
            let range = min(selection, index)...max(selection, index)
            marked.formUnion(range.filter { list.indices.contains($0) }.map { list[$0].id })
        } else {
            marked = []
        }
        selection = index
    }

    /// Return: the marked cards together, or the selected one.
    func pasteSelection(plain: Bool) {
        guard !marked.isEmpty else { return paste(at: selection, plain: plain) }
        if let combined = Clip.combined(items.filter { marked.contains($0.id) }) { onPaste?(combined, plain) }
    }

    func startEdit(_ clip: Clip) {
        guard clip.kind == .text || clip.kind == .link else { return }
        editText = clip.text ?? ""
        editing = clip
    }

    func saveEdit() {
        guard let clip = editing else { return }
        let text = editText
        store.update { $0.editText(clip.id, to: text, fingerprint: "t:" + sha256(Data(text.utf8))) }
        cancelEdit()
    }

    func cancelEdit() {
        editing = nil
        focusToken = UUID()
    }

    func startRename(_ board: String) {
        pendingPin = nil
        renamingBoard = board
        newBoardName = board
        namingBoard = true
    }

    func move(_ delta: Int) {
        let count = items.count
        guard count > 0 else { return }
        selection = min(max(selection + delta, 0), count - 1)
    }

    func paste(at index: Int, plain: Bool) {
        let list = items
        guard list.indices.contains(index) else { return }
        onPaste?(list[index], plain)
    }

    func cycleBoard(_ delta: Int) {
        let all: [String?] = [nil] + boards
        let i = all.firstIndex(of: board) ?? 0
        board = all[(i + delta + all.count) % all.count]
    }

    func delete(_ clip: Clip) {
        store.update { $0.remove(clip.id) }
        selection = min(selection, max(items.count - 1, 0))
    }

    func deleteSelected() {
        let list = items
        if list.indices.contains(selection) { delete(list[selection]) }
    }

    func pin(_ clip: Clip, to name: String) {
        store.update { $0.pin(clip.id, to: name); return [] }
    }

    func startNewBoard(pinning clip: Clip?) {
        pendingPin = clip?.id
        newBoardName = ""
        namingBoard = true
    }

    func commitNewBoard() {
        let name = newBoardName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return cancelNaming() }
        if let old = renamingBoard {
            var renamed = false
            store.update { h in renamed = h.renameBoard(old, to: name); return [] }
            if renamed, board == old { board = name }
            return cancelNaming()
        }
        let pin = pendingPin
        store.update { h in
            h.addBoard(name)
            if let id = pin { h.pin(id, to: name) }
            return []
        }
        cancelNaming()
    }

    func cancelNaming() {
        namingBoard = false
        renamingBoard = nil
        pendingPin = nil
        focusToken = UUID()
    }

    func deleteBoard(_ name: String) {
        if board == name { board = nil }
        store.update { $0.deleteBoard(name) }
    }
}

final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// A non-activating shelf along the bottom of the screen: it takes keyboard focus without
/// activating Clipshelf, so the app you were typing in stays frontmost and receives the paste.
final class PanelController: NSObject, NSWindowDelegate {
    static let shelfHeight: CGFloat = 340
    let model: PanelModel
    private let store: ClipStore
    private let settings: Settings
    private let monitor: ClipboardMonitor
    private let panel: KeyPanel
    private let preview: PreviewController
    private var keyMonitor: Any?
    private var followSelection: AnyCancellable?
    /// For screenshots (--show-shelf): stay open when another window takes focus.
    var keepOpen = false

    init(store: ClipStore, settings: Settings, monitor: ClipboardMonitor) {
        self.store = store
        self.settings = settings
        self.monitor = monitor
        model = PanelModel(store: store, settings: settings)
        preview = PreviewController(store: store)
        panel = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: 1200, height: Self.shelfHeight),
                         styleMask: [.nonactivatingPanel, .borderless],
                         backing: .buffered, defer: true)
        super.init()
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        panel.contentView = NSHostingView(rootView: ShelfView(model: model))
        model.onPaste = { [weak self] clip, plain in self?.paste(clip, plain: plain) }
        model.onPreview = { [weak self] in self?.togglePreview() }
        // The preview follows the selection while it's open.
        followSelection = model.$selection.receive(on: RunLoop.main).sink { [weak self] _ in
            guard let self, self.preview.isVisible else { return }
            self.showPreview()
        }
    }

    func togglePreview() {
        preview.isVisible ? preview.close() : showPreview()
    }

    private func showPreview() {
        guard let clip = model.selectedClip else { return preview.close() }
        if preview.shown == clip.id { return }
        preview.show(clip, above: panel.frame, sharing: panel.sharingType)
    }

    func toggle() {
        panel.isVisible ? hide() : show()
    }

    func show() {
        model.reset()
        panel.sharingType = settings.showDuringScreenSharing ? .readOnly : .none
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let f = screen?.visibleFrame else { return }
        let target = NSRect(x: f.minX + 8, y: f.minY + 8, width: f.width - 16, height: Self.shelfHeight)
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        panel.setFrame(reduceMotion ? target : target.offsetBy(dx: 0, dy: -24), display: false)
        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = reduceMotion ? 0.1 : 0.18
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(target, display: true)
            panel.animator().alphaValue = 1
        }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.handle(event) ?? event
        }
    }

    func hide() {
        preview.close()
        panel.orderOut(nil)
        if let m = keyMonitor { NSEvent.removeMonitor(m) }
        keyMonitor = nil
    }

    func windowDidResignKey(_ notification: Notification) {
        if !keepOpen { hide() }
    }

    /// Returns nil for keys the shelf handles, so the search field doesn't also get them.
    private func handle(_ event: NSEvent) -> NSEvent? {
        let mods = event.modifierFlags.intersection(Shortcut.relevant)
        let plain = mods.contains(settings.plainTextModifier.flag)
        if model.editing != nil {
            if event.keyCode == UInt16(kVK_Escape) { model.cancelEdit(); return nil }
            if event.keyCode == UInt16(kVK_Return), mods == .command { model.saveEdit(); return nil }
            return event
        }
        if model.namingBoard {
            if event.keyCode == UInt16(kVK_Escape) { model.cancelNaming(); return nil }
            return event
        }
        if settings.nextBoardShortcut?.matches(event) == true { model.cycleBoard(1); return nil }
        if settings.previousBoardShortcut?.matches(event) == true { model.cycleBoard(-1); return nil }
        switch Int(event.keyCode) {
        case kVK_Escape:
            if preview.isVisible { preview.close() } else if !model.marked.isEmpty { model.marked = [] } else { hide() }
        case kVK_Space where model.query.isEmpty && mods.isEmpty: togglePreview()
        case kVK_RightArrow, kVK_DownArrow: model.move(1)
        case kVK_LeftArrow, kVK_UpArrow: model.move(-1)
        case kVK_Return, kVK_ANSI_KeypadEnter: model.pasteSelection(plain: plain)
        case kVK_Tab: model.cycleBoard(mods.contains(.shift) ? -1 : 1)
        case kVK_Delete where mods.contains(.command): model.deleteSelected()
        default:
            if mods.contains(settings.quickPasteModifier.flag),
               let n = Int(event.charactersIgnoringModifiers ?? ""), (1...9).contains(n) {
                model.paste(at: n - 1, plain: plain)
            } else {
                return event
            }
        }
        return nil
    }

    /// `plain` is whether the plain text key was held; "Always paste as plain text" flips it.
    private func paste(_ clip: Clip, plain: Bool) {
        Paster.copy(clip, plain: plain != settings.alwaysPlainText, store: store)
        monitor.ignoreCurrentChange()
        if clip.pinboard == nil { store.update { $0.moveToTop(clip.id); return [] } }
        hide()
        Sounds.play("Pop", if: settings.soundEffects)
        guard settings.pasteToActiveApp else { return }
        if Paster.canPaste {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { Paster.sendPaste() }
        } else {
            Paster.askForAccessibility()
        }
    }
}

struct VisualEffect: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .hudWindow
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

struct ShelfView: View {
    @ObservedObject var model: PanelModel
    @FocusState private var searchFocused: Bool
    @FocusState private var nameFocused: Bool
    @FocusState private var editorFocused: Bool

    var body: some View {
        let items = model.items
        VStack(spacing: 14) {
            topBar
            if model.editing != nil {
                editor
            } else if items.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: !model.query.isEmpty ? "magnifyingglass" : model.board == nil ? "list.clipboard" : "pin")
                        .font(.system(size: 42, weight: .light))
                    Text(emptyTitle).font(.title3.weight(.semibold)).foregroundStyle(.primary)
                    Text(emptyText)
                }
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 16) {
                            ForEach(Array(items.enumerated()), id: \.element.id) { index, clip in
                                ClipCard(clip: clip, store: model.store, selected: index == model.selection,
                                         marked: model.marked.contains(clip.id), index: index,
                                         quickKey: model.settings.quickPasteModifier.symbol)
                                    .id(clip.id)
                                    .onTapGesture(count: 2) {
                                        model.paste(at: index, plain: NSEvent.modifierFlags.contains(model.settings.plainTextModifier.flag))
                                    }
                                    .onTapGesture { model.click(index, modifiers: NSEvent.modifierFlags) }
                                    .contextMenu { menu(for: clip, at: index) }
                            }
                        }
                        .padding(.horizontal, 20)
                        .padding(.vertical, 4)
                    }
                    .onChange(of: model.selection) { _, s in
                        if items.indices.contains(s) {
                            withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(items[s].id, anchor: .center) }
                        }
                    }
                }
            }
        }
        .padding(.top, 14)
        .padding(.bottom, 18)
        .background(VisualEffect())
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.white.opacity(0.12)))
        .onAppear { searchFocused = true }
        .onChange(of: model.focusToken) { _, _ in searchFocused = true }
        .onChange(of: model.namingBoard) { _, naming in if naming { nameFocused = true } }
        .onChange(of: model.editing) { _, e in if e != nil { editorFocused = true } }
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextEditor(text: $model.editText)
                .font(.body)
                .scrollContentBackground(.hidden)
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 10).fill(.primary.opacity(0.07)))
                .focused($editorFocused)
            HStack {
                Text("⌘↩ saves · Esc cancels").foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { model.cancelEdit() }
                Button("Save") { model.saveEdit() }
                    .disabled(model.editText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(.horizontal, 20)
    }

    private var emptyTitle: String {
        if !model.query.isEmpty { return "No matches for “\(model.query)”" }
        if model.category != nil || model.app != nil { return "Nothing matches these filters" }
        return model.board == nil ? "Your clipboard history is empty" : "This pinboard is empty"
    }

    private var emptyText: String {
        if !model.query.isEmpty { return "Try fewer words, or press ⇥ to search another pinboard." }
        if model.category != nil || model.app != nil { return "Clear a filter next to the search field to see more." }
        return model.board == nil
            ? "Copy text, links, images or files in any app and they show up here."
            : "Right-click a card and choose Pin to to keep it here for good."
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            Spacer()
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                if let c = model.category { filterToken(c.label) { model.category = nil } }
                if let app = model.app { filterToken(appName(app)) { model.app = nil } }
                TextField("Search", text: $model.query)
                    .textFieldStyle(.plain)
                    .frame(width: 160)
                    .focused($searchFocused)
                filterMenu
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Capsule().fill(.primary.opacity(0.08)))

            if !model.marked.isEmpty {
                HStack(spacing: 6) {
                    Text("\(model.marked.count) selected · ↩ pastes all")
                    Button { model.marked = [] } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.borderless).accessibilityLabel("Clear selection")
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(Capsule().fill(Color.accentColor.opacity(0.25)))
            }
            chip("Clipboard", icon: "clock.arrow.circlepath", selected: model.board == nil) { model.board = nil }
            ForEach(model.boards, id: \.self) { name in
                chip(name, icon: "pin", selected: model.board == name) { model.board = name }
                    .contextMenu {
                        Button("Rename…") { model.startRename(name) }
                        let count = model.store.history.items(in: name, matching: "").count
                        Button("Delete Pinboard “\(name)” and Its \(count) Items", role: .destructive) {
                            model.deleteBoard(name)
                        }
                    }
            }
            if model.namingBoard {
                TextField(model.renamingBoard == nil ? "Pinboard name" : "New name", text: $model.newBoardName)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 150)
                    .focused($nameFocused)
                    .onSubmit { model.commitNewBoard() }
            } else {
                Button { model.startNewBoard(pinning: nil) } label: {
                    Image(systemName: "plus").font(.title3)
                }
                .buttonStyle(.borderless)
                .help("New pinboard")
                .accessibilityLabel("New pinboard")
            }
            Spacer()
        }
        .overlay(alignment: .trailing) {
            Menu {
                Button(model.settings.paused ? "Resume Capturing" : "Pause Capturing") { model.settings.paused.toggle() }
                Button(model.pasteStackActive() ? "Stop Paste Stack" : "Start Paste Stack") { model.onTogglePasteStack?() }
                Button("Settings…") { model.onOpenSettings?() }
                Divider()
                Button("Clear History…") { model.onClearHistory?() }
                if !Paster.canPaste {
                    Divider()
                    Button("Allow Direct Paste…") { Paster.openAccessibilitySettings() }
                }
            } label: {
                Image(systemName: "ellipsis").font(.title3)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .padding(.trailing, 22)
            .accessibilityLabel("More")
        }
    }

    private func chip(_ title: String, icon: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Capsule().fill(selected ? Color.primary.opacity(0.16) : .clear))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var filterMenu: some View {
        Menu {
            Picker("Type", selection: $model.category) {
                Text("All Types").tag(ClipCategory?.none)
                ForEach(ClipCategory.allCases, id: \.self) { Text($0.label).tag(ClipCategory?.some($0)) }
            }
            .pickerStyle(.inline)
            Picker("App", selection: $model.app) {
                Text("All Apps").tag(String?.none)
                ForEach(model.store.history.sourceApps(), id: \.id) { app in
                    Text(app.name).tag(String?.some(app.id))
                }
            }
            .pickerStyle(.inline)
        } label: {
            Image(systemName: model.category == nil && model.app == nil
                  ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Filter by type or app")
        .accessibilityLabel("Filter")
    }

    private func filterToken(_ title: String, clear: @escaping () -> Void) -> some View {
        Button(action: clear) {
            HStack(spacing: 3) {
                Text(title).lineLimit(1)
                Image(systemName: "xmark").font(.caption2.weight(.bold))
            }
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(Capsule().fill(Color.accentColor.opacity(0.3)))
        }
        .buttonStyle(.plain)
        .help("Remove filter")
    }

    private func appName(_ id: String) -> String {
        model.store.history.sourceApps(limit: 100).first { $0.id == id }?.name ?? id
    }

    @ViewBuilder
    private func menu(for clip: Clip, at index: Int) -> some View {
        if model.marked.count > 1, model.marked.contains(clip.id) {
            Button("Paste \(model.marked.count) Items") { model.pasteSelection(plain: false) }
            Divider()
        }
        Button("Paste") { model.paste(at: index, plain: false) }
        Button("Paste as Plain Text") { model.paste(at: index, plain: true) }
            .disabled(clip.kind == .image)
        Divider()
        Button("Preview") { model.selection = index; model.onPreview?() }
        if clip.kind == .text || clip.kind == .link {
            Button("Edit…") { model.startEdit(clip) }
        }
        Divider()
        Menu("Pin to") {
            ForEach(model.boards.filter { $0 != clip.pinboard }, id: \.self) { name in
                Button(name) { model.pin(clip, to: name) }
            }
            Divider()
            Button("New Pinboard…") { model.startNewBoard(pinning: clip) }
        }
        Divider()
        if clip.pinboard != nil {
            Button("Remove from Pinboard") { model.delete(clip) }
        } else {
            Button("Delete", role: .destructive) { model.delete(clip) }
        }
    }
}

struct ClipCard: View {
    let clip: Clip
    let store: ClipStore
    let selected: Bool
    var marked = false
    let index: Int
    let quickKey: String
    @State private var hovered = false

    var body: some View {
        VStack(spacing: 0) {
            header
            preview
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            HStack {
                Text(detail).lineLimit(1)
                Spacer()
                if index < 9 { Text("\(quickKey)\(index + 1)").monospacedDigit() }
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .padding(.bottom, 10)
        }
        .frame(width: 240, height: 250)
        .background(Color(nsColor: .windowBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(selected ? Color.accentColor : .primary.opacity(hovered ? 0.35 : 0.1),
                              lineWidth: selected ? 3 : 1)
        )
        .overlay(alignment: .topLeading) {
            if marked {
                Image(systemName: "checkmark.circle.fill")
                    .font(.title2)
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, Color.accentColor)
                    .offset(x: -6, y: -6)
                    .accessibilityLabel("Selected")
            }
        }
        .shadow(color: .black.opacity(selected || hovered ? 0.35 : 0.2), radius: selected || hovered ? 8 : 4, y: 2)
        .scaleEffect(selected || hovered ? 1.0 : 0.98)
        .offset(y: hovered && !selected ? -3 : 0)
        .animation(.easeOut(duration: 0.12), value: selected)
        .animation(.easeOut(duration: 0.12), value: hovered)
        .onHover { hovered = $0 }
        .onDrag { dragItem }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([kindLabel, clip.oneLine, clip.sourceName, marked ? "selected" : nil]
            .compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityHint("Double-click or press Return to paste")
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 1) {
                Text(kindLabel).font(.title3.weight(.semibold))
                Text(clip.date, format: .relative(presentation: .named)).font(.callout)
            }
            .foregroundStyle(.white)
            Spacer()
            if let icon = AppIcons.icon(for: clip.sourceApp) {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 34, height: 34)
                    .shadow(radius: 2)
                    .accessibilityLabel(clip.sourceName ?? "")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(height: 56)
        .background(tint.gradient)
    }

    /// Clipshelf's own colours, one per kind of content.
    private var tint: Color {
        if let c = clip.hexColor { return Color(red: c.red, green: c.green, blue: c.blue).opacity(0.9) }
        switch clip.kind {
        case .text: return Color(red: 0.42, green: 0.35, blue: 0.86)
        case .link: return Color(red: 0.08, green: 0.56, blue: 0.58)
        case .image: return Color(red: 0.88, green: 0.47, blue: 0.20)
        case .file: return Color(red: 0.38, green: 0.46, blue: 0.56)
        }
    }

    /// What dragging the card into another app drops there.
    private var dragItem: NSItemProvider {
        switch clip.kind {
        case .file:
            if let path = clip.fileURLs?.first { return NSItemProvider(object: URL(fileURLWithPath: path) as NSURL) }
        case .image:
            if let url = store.imageURL(clip), let provider = NSItemProvider(contentsOf: url) { return provider }
        case .link:
            if let url = URL(string: clip.text ?? "") { return NSItemProvider(object: url as NSURL) }
        case .text:
            break
        }
        return NSItemProvider(object: (clip.text ?? "") as NSString)
    }

    /// A single copied image or video file gets a full-card preview.
    private var media: MediaKind? {
        guard let paths = clip.fileURLs, paths.count == 1 else { return nil }
        return MediaKind(path: paths[0])
    }

    private var kindLabel: String {
        switch clip.kind {
        case .text: return clip.hexColor != nil ? "Color" : "Text"
        case .link: return "Link"
        case .image: return "Image"
        case .file:
            if let media { return media == .video ? "Video" : "Image" }
            return (clip.fileURLs?.count ?? 0) > 1 ? "Files" : "File"
        }
    }

    private var detail: String {
        switch clip.kind {
        case .text:
            if clip.hexColor != nil { return clip.text?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() ?? "" }
            let n = clip.text?.count ?? 0
            return n == 1 ? "1 character" : "\(n.formatted()) characters"
        case .link: return URL(string: clip.text ?? "")?.host() ?? ""
        case .image:
            guard let size = store.image(clip)?.representations.first.map({ CGSize(width: $0.pixelsWide, height: $0.pixelsHigh) })
            else { return "" }
            return "\(Int(size.width)) × \(Int(size.height))"
        case .file:
            let n = clip.fileURLs?.count ?? 0
            if n == 1, media != nil { return ((clip.fileURLs?[0] ?? "") as NSString).lastPathComponent }
            return n == 1 ? ((clip.fileURLs?[0] ?? "") as NSString).deletingLastPathComponent : "\(n) items"
        }
    }

    @ViewBuilder
    private var preview: some View {
        switch clip.kind {
        case .image:
            if let image = store.image(clip) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(10)
                    .accessibilityLabel("Image")
            } else {
                Text("Image file missing").foregroundStyle(.secondary).padding(12)
            }
        case .file:
            let paths = clip.fileURLs ?? []
            if let media {
                FileThumbnail(path: paths[0], fill: true, isVideo: media == .video)
            } else {
            VStack(spacing: 8) {
                if let first = paths.first { FileThumbnail(path: first) }
                Text(paths.map { ($0 as NSString).lastPathComponent }.joined(separator: ", "))
                    .font(.callout)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(12)
            }
        case .link:
            VStack(spacing: 8) {
                if let image = store.previewImage(clip) {
                    Color.clear.frame(height: 96)
                        .overlay { Image(nsImage: image).resizable().scaledToFill() }
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .accessibilityHidden(true)
                } else {
                    Image(systemName: "globe").font(.system(size: 40)).foregroundStyle(.secondary)
                }
                if let title = clip.linkTitle { Text(title).font(.callout.weight(.semibold)).lineLimit(2) }
                Text(clip.text ?? "").font(.callout).lineLimit(2).truncationMode(.middle)
                    .foregroundStyle(clip.linkTitle == nil ? .primary : .secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(12)
        case .text where clip.hexColor != nil:
            let c = clip.hexColor!
            RoundedRectangle(cornerRadius: 10)
                .fill(Color(red: c.red, green: c.green, blue: c.blue))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.primary.opacity(0.15)))
                .padding(12)
                .accessibilityLabel("Colour \(clip.text ?? "")")
        case .text:
            Text(clip.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
                .font(.body)
                .lineLimit(8)
                .padding(12)
        }
    }
}

/// A Quick Look thumbnail of a file (image, PDF, video, document), like Finder shows.
/// Falls back to the file's icon while loading, or if the file has no preview or is gone.
enum MediaKind {
    case image, video

    init?(path: String) {
        guard let type = UTType(filenameExtension: (path as NSString).pathExtension) else { return nil }
        if type.conforms(to: .image) { self = .image }
        else if type.conforms(to: .audiovisualContent) && !type.conforms(to: .audio) { self = .video }
        else { return nil }
    }
}

struct FileThumbnail: View {
    let path: String
    var fill = false
    var isVideo = false
    @State private var image: NSImage?
    @State private var duration: String?
    private static let cache = NSCache<NSString, NSImage>()

    var body: some View {
        Group {
            if let image, fill {
                // Color.clear takes the card's space; the image fills it and is clipped to it.
                Color.clear
                    .overlay { Image(nsImage: image).resizable().scaledToFill() }
                    .clipped()
                    .overlay { if isVideo { videoBadge } }
            } else if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .shadow(radius: 2)
            } else {
                Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: 72, height: 72)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: fill ? .infinity : 130)
        .accessibilityHidden(true)
        .task(id: path) { await load() }
    }

    private var videoBadge: some View {
        ZStack(alignment: .bottomTrailing) {
            Image(systemName: "play.circle.fill")
                .font(.system(size: 44))
                .foregroundStyle(.white, .black.opacity(0.45))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if let duration {
                Text(duration)
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(.black.opacity(0.6)))
                    .padding(8)
            }
        }
    }

    private func load() async {
        if isVideo, let seconds = try? await AVURLAsset(url: URL(fileURLWithPath: path)).load(.duration).seconds,
           seconds.isFinite {
            let s = Int(seconds.rounded())
            duration = s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
                                 : String(format: "%d:%02d", s / 60, s % 60)
        }
        if let cached = Self.cache.object(forKey: path as NSString) {
            image = cached
            return
        }
        guard FileManager.default.fileExists(atPath: path) else { return }
        let request = QLThumbnailGenerator.Request(
            fileAt: URL(fileURLWithPath: path), size: fill ? CGSize(width: 480, height: 400) : CGSize(width: 220, height: 130),
            scale: NSScreen.main?.backingScaleFactor ?? 2, representationTypes: .thumbnail)
        guard let rep = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request) else { return }
        // ponytail: one cache for both sizes; the small one only shows for non-media files, which never fill.
        Self.cache.setObject(rep.nsImage, forKey: path as NSString)
        image = rep.nsImage
    }
}
