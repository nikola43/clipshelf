import AppKit
import ClipshelfCore
import Quartz
import SwiftUI

/// A large preview above the shelf (Space). Files and images use Quick Look, so videos play and PDFs page.
/// It never takes keyboard focus, so the shelf keeps handling keys.
final class PreviewController {
    private let panel: NSPanel
    private let store: ClipStore
    private(set) var shown: UUID?

    init(store: ClipStore) {
        self.store = store
        panel = NSPanel(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
    }

    var isVisible: Bool { panel.isVisible }

    func show(_ clip: Clip, above shelf: NSRect, sharing: NSWindow.SharingType) {
        guard let screen = NSScreen.screens.first(where: { $0.frame.intersects(shelf) })?.visibleFrame else { return }
        let width = min(900, screen.width * 0.6)
        let height = min(620, screen.maxY - shelf.maxY - 24)
        guard height > 120 else { return }
        panel.setFrame(NSRect(x: shelf.midX - width / 2, y: shelf.maxY + 12, width: width, height: height), display: false)
        panel.sharingType = sharing
        (panel.contentView?.subviews.first as? QLPreviewView)?.close()

        if let url = quickLookURL(clip) {
            let ql = QLPreviewView(frame: .zero, style: .normal)!
            ql.shouldCloseWithWindow = false
            ql.previewItem = url as NSURL
            let host = NSView()
            host.wantsLayer = true
            host.layer?.cornerRadius = 16
            host.layer?.masksToBounds = true
            host.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
            ql.translatesAutoresizingMaskIntoConstraints = false
            host.addSubview(ql)
            NSLayoutConstraint.activate([
                ql.leadingAnchor.constraint(equalTo: host.leadingAnchor), ql.trailingAnchor.constraint(equalTo: host.trailingAnchor),
                ql.topAnchor.constraint(equalTo: host.topAnchor), ql.bottomAnchor.constraint(equalTo: host.bottomAnchor),
            ])
            panel.contentView = host
        } else {
            panel.contentView = NSHostingView(rootView: PreviewChrome(clip: clip, store: store))
        }
        shown = clip.id
        panel.orderFrontRegardless()
    }

    func close() {
        (panel.contentView?.subviews.first as? QLPreviewView)?.close()
        panel.contentView = nil
        panel.orderOut(nil)
        shown = nil
    }

    private func quickLookURL(_ clip: Clip) -> URL? {
        switch clip.kind {
        case .image: return store.imageURL(clip)
        case .file:
            guard let paths = clip.fileURLs, paths.count == 1, FileManager.default.fileExists(atPath: paths[0]) else { return nil }
            return URL(fileURLWithPath: paths[0])
        case .text, .link: return nil
        }
    }
}

/// Preview for text, links, colours and several files.
private struct PreviewChrome: View {
    let clip: Clip
    let store: ClipStore

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                if let icon = AppIcons.icon(for: clip.sourceApp) {
                    Image(nsImage: icon).resizable().frame(width: 22, height: 22)
                }
                Text(clip.sourceName ?? "Clipboard").font(.headline)
                Text(clip.date, format: .dateTime.day().month().hour().minute()).foregroundStyle(.secondary)
                Spacer()
                Text("Space to close").font(.caption).foregroundStyle(.tertiary)
            }
            content
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(VisualEffect())
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.12)))
    }

    @ViewBuilder private var content: some View {
        if let c = clip.hexColor {
            let hex = (clip.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            RoundedRectangle(cornerRadius: 12).fill(Color(red: c.red, green: c.green, blue: c.blue))
                .overlay(alignment: .bottomLeading) {
                    Text("\(hex)   rgb(\(Int(c.red * 255)), \(Int(c.green * 255)), \(Int(c.blue * 255)))")
                        .font(.title3.monospaced()).padding(12)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 8)).padding(12)
                }
        } else if clip.kind == .file {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(clip.fileURLs ?? [], id: \.self) { path in
                        HStack {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: 28, height: 28)
                            Text(path).textSelection(.enabled).lineLimit(2)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            if let title = clip.linkTitle { Text(title).font(.title2.weight(.semibold)) }
            if let image = store.previewImage(clip) {
                Image(nsImage: image).resizable().scaledToFit().frame(maxHeight: 220)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            }
            ScrollView {
                Text(clip.text ?? "").font(.body).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Text("\((clip.text ?? "").count.formatted()) characters · \((clip.text ?? "").split(whereSeparator: \.isNewline).count.formatted()) lines")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
