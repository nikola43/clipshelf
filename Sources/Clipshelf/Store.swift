import AppKit
import ClipshelfCore
import CryptoKit

func sha256(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

/// Owns the history on disk: ~/Library/Application Support/Clipshelf, readable only by this user.
final class ClipStore: ObservableObject {
    @Published private(set) var history: History
    let imagesDir: URL
    private let file: URL
    private var pendingSave: DispatchWorkItem?
    private let thumbs = NSCache<NSString, NSImage>()

    /// `directory` (or CLIPSHELF_HOME) points at another data folder, e.g. for tests or demo screenshots.
    init(directory: URL? = nil) {
        let dir = directory ?? ProcessInfo.processInfo.environment["CLIPSHELF_HOME"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Clipshelf", isDirectory: true)
        imagesDir = dir.appendingPathComponent("images", isDirectory: true)
        file = dir.appendingPathComponent("history.json")
        let fm = FileManager.default
        try? fm.createDirectory(at: imagesDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        history = (try? JSONDecoder().decode(History.self, from: Data(contentsOf: file))) ?? History()
    }

    /// Applies a change; the closure returns removed clips so their unused images get deleted.
    func update(_ change: (inout History) -> [Clip]) {
        let removed = change(&history)
        for name in history.orphanedFiles(removed) {
            try? FileManager.default.removeItem(at: imagesDir.appendingPathComponent(name))
            thumbs.removeObject(forKey: name as NSString)
        }
        pendingSave?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.saveNow() }
        pendingSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    func saveNow() {
        pendingSave?.cancel()
        guard let data = try? JSONEncoder().encode(history) else { return }
        try? data.write(to: file, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    /// Stores PNG data under its hash and returns the file name.
    func saveImage(_ png: Data) -> String {
        let name = sha256(png) + ".png"
        let url = imagesDir.appendingPathComponent(name)
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: png, attributes: [.posixPermissions: 0o600])
        }
        return name
    }

    func imageURL(_ clip: Clip) -> URL? {
        clip.imageFile.map { imagesDir.appendingPathComponent($0) }
    }

    func image(_ clip: Clip) -> NSImage? { image(file: clip.imageFile) }

    func previewImage(_ clip: Clip) -> NSImage? { image(file: clip.previewImageFile) }

    private func image(file: String?) -> NSImage? {
        guard let name = file else { return nil }
        if let cached = thumbs.object(forKey: name as NSString) { return cached }
        guard let img = NSImage(contentsOf: imagesDir.appendingPathComponent(name)) else { return nil }
        thumbs.setObject(img, forKey: name as NSString)
        return img
    }
}

enum AppIcons {
    private static let cache = NSCache<NSString, NSImage>()

    /// A 16-point copy, the size menus expect.
    static func small(for bundleID: String?) -> NSImage? {
        guard let icon = icon(for: bundleID)?.copy() as? NSImage else { return nil }
        icon.size = NSSize(width: 16, height: 16)
        return icon
    }

    static func icon(for bundleID: String?) -> NSImage? {
        guard let id = bundleID else { return nil }
        if let cached = cache.object(forKey: id as NSString) { return cached }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        cache.setObject(icon, forKey: id as NSString)
        return icon
    }
}
