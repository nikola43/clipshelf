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
    @Published var query = "" { didSet { selection = 0 } }
    @Published var board: String? { didSet { selection = 0 } }
    @Published var selection = 0
    @Published var namingBoard = false
    @Published var newBoardName = ""
    @Published var focusToken = UUID()
    private var pendingPin: UUID?
    var onPaste: ((Clip, Bool) -> Void)?
    var onOpenSettings: (() -> Void)?
    var onClearHistory: (() -> Void)?
    private var forward: [AnyCancellable] = []

    init(store: ClipStore, settings: Settings) {
        self.store = store
        self.settings = settings
        forward = [
            store.objectWillChange.sink { [weak self] in self?.objectWillChange.send() },
            settings.objectWillChange.sink { [weak self] in self?.objectWillChange.send() },
        ]
    }

    var items: [Clip] { store.history.items(in: board, matching: query) }
    var boards: [String] { store.history.boards }

    func reset() {
        query = ""
        selection = 0
        namingBoard = false
        focusToken = UUID()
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
    private var keyMonitor: Any?
    /// For screenshots (--show-shelf): stay open when another window takes focus.
    var keepOpen = false

    init(store: ClipStore, settings: Settings, monitor: ClipboardMonitor) {
        self.store = store
        self.settings = settings
        self.monitor = monitor
        model = PanelModel(store: store, settings: settings)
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
        if model.namingBoard {
            if event.keyCode == UInt16(kVK_Escape) { model.cancelNaming(); return nil }
            return event
        }
        if settings.nextBoardShortcut?.matches(event) == true { model.cycleBoard(1); return nil }
        if settings.previousBoardShortcut?.matches(event) == true { model.cycleBoard(-1); return nil }
        switch Int(event.keyCode) {
        case kVK_Escape: hide()
        case kVK_RightArrow, kVK_DownArrow: model.move(1)
        case kVK_LeftArrow, kVK_UpArrow: model.move(-1)
        case kVK_Return, kVK_ANSI_KeypadEnter: model.paste(at: model.selection, plain: plain)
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

    var body: some View {
        let items = model.items
        VStack(spacing: 14) {
            topBar
            if items.isEmpty {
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
                                ClipCard(clip: clip, store: model.store, selected: index == model.selection, index: index,
                                         quickKey: model.settings.quickPasteModifier.symbol)
                                    .id(clip.id)
                                    .onTapGesture(count: 2) {
                                        model.paste(at: index, plain: NSEvent.modifierFlags.contains(model.settings.plainTextModifier.flag))
                                    }
                                    .onTapGesture { model.selection = index }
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
    }

    private var emptyTitle: String {
        if !model.query.isEmpty { return "No matches for “\(model.query)”" }
        return model.board == nil ? "Your clipboard history is empty" : "This pinboard is empty"
    }

    private var emptyText: String {
        if !model.query.isEmpty { return "Try fewer words, or press ⇥ to search another pinboard." }
        return model.board == nil
            ? "Copy text, links, images or files in any app and they show up here."
            : "Right-click a card and choose Pin to to keep it here for good."
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            Spacer()
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                TextField("Search", text: $model.query)
                    .textFieldStyle(.plain)
                    .frame(width: 160)
                    .focused($searchFocused)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Capsule().fill(.primary.opacity(0.08)))

            chip("Clipboard", icon: "clock.arrow.circlepath", selected: model.board == nil) { model.board = nil }
            ForEach(model.boards, id: \.self) { name in
                chip(name, icon: "pin", selected: model.board == name) { model.board = name }
                    .contextMenu {
                        let count = model.store.history.items(in: name, matching: "").count
                        Button("Delete Pinboard “\(name)” and Its \(count) Items", role: .destructive) {
                            model.deleteBoard(name)
                        }
                    }
            }
            if model.namingBoard {
                TextField("Pinboard name", text: $model.newBoardName)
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

    @ViewBuilder
    private func menu(for clip: Clip, at index: Int) -> some View {
        Button("Paste") { model.paste(at: index, plain: false) }
        Button("Paste as Plain Text") { model.paste(at: index, plain: true) }
            .disabled(clip.kind == .image)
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
        .shadow(color: .black.opacity(selected || hovered ? 0.35 : 0.2), radius: selected || hovered ? 8 : 4, y: 2)
        .scaleEffect(selected || hovered ? 1.0 : 0.98)
        .offset(y: hovered && !selected ? -3 : 0)
        .animation(.easeOut(duration: 0.12), value: selected)
        .animation(.easeOut(duration: 0.12), value: hovered)
        .onHover { hovered = $0 }
        .onDrag { dragItem }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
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
