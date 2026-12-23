import Foundation
import UniformTypeIdentifiers

public enum ClipKind: String, Codable, Sendable {
    case text, link, image, file
}

public struct Clip: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var kind: ClipKind
    /// Plain text, the link, or file paths joined by newlines.
    public var text: String?
    public var rtf: Data?
    /// File name inside the app's images folder.
    public var imageFile: String?
    public var fileURLs: [String]?
    /// Page title and preview image file for links, filled in when link previews are on.
    public var linkTitle: String?
    public var previewImageFile: String?
    public var sourceApp: String?
    public var sourceName: String?
    public var date = Date()
    /// nil means the clip lives in the clipboard history.
    public var pinboard: String?
    /// Same content gives the same fingerprint, so copies don't pile up.
    public var fingerprint: String

    public init(kind: ClipKind, text: String? = nil, rtf: Data? = nil, imageFile: String? = nil,
                fileURLs: [String]? = nil, fingerprint: String) {
        self.kind = kind
        self.text = text
        self.rtf = rtf
        self.imageFile = imageFile
        self.fileURLs = fileURLs
        self.fingerprint = fingerprint
    }

    /// Every word of the query must appear in the text, file names or source app.
    public func matches(_ query: String) -> Bool {
        let haystack = [text, linkTitle, sourceName, fileURLs?.map { ($0 as NSString).lastPathComponent }.joined(separator: " ")]
            .compactMap { $0 }
            .joined(separator: " ")
        return query.split(whereSeparator: \.isWhitespace).allSatisfy {
            haystack.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
    }

    /// RGB (0–1) when the whole clip is a hex colour like #FF6B35, #f63 or FF6B35.
    public var hexColor: (red: Double, green: Double, blue: Double)? {
        guard kind == .text, var hex = text?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        let hadHash = hex.hasPrefix("#")
        if hadHash { hex.removeFirst() }
        guard hex.allSatisfy(\.isHexDigit), hex.count == 6 || (hadHash && hex.count == 3) else { return nil }
        if hex.count == 3 { hex = hex.map { "\($0)\($0)" }.joined() }
        guard let v = UInt32(hex, radix: 16) else { return nil }
        return (Double(v >> 16 & 0xFF) / 255, Double(v >> 8 & 0xFF) / 255, Double(v & 0xFF) / 255)
    }

    /// A single copied image or video file, which the shelf shows as a picture.
    public var isMediaFile: Bool {
        guard kind == .file, let paths = fileURLs, paths.count == 1,
              let type = UTType(filenameExtension: (paths[0] as NSString).pathExtension) else { return false }
        return type.conforms(to: .image) || type.conforms(to: .movie)
    }

    /// Several clips as one: all files stay files; anything else becomes their texts on separate lines.
    /// Images have no text, so they're left out of a mixed selection. nil when nothing is left.
    public static func combined(_ clips: [Clip]) -> Clip? {
        if clips.count == 1 { return clips[0] }
        if !clips.isEmpty, clips.allSatisfy({ $0.kind == .file }) {
            let paths = clips.flatMap { $0.fileURLs ?? [] }
            return Clip(kind: .file, text: paths.joined(separator: "\n"), fileURLs: paths, fingerprint: "combined")
        }
        let texts = clips.compactMap { $0.kind == .image ? nil : $0.text }
        guard !texts.isEmpty else { return nil }
        return Clip(kind: .text, text: texts.joined(separator: "\n"), fingerprint: "combined")
    }

    public static func looksLikeLink(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.contains(where: \.isWhitespace), let url = URL(string: t),
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              url.host?.isEmpty == false else { return false }
        return true
    }
}

/// The shelf's type filter.
public enum ClipCategory: String, CaseIterable, Sendable {
    case text, links, images, files, colors

    public var label: String { rawValue.capitalized }

    public func contains(_ c: Clip) -> Bool {
        switch self {
        case .text: return c.kind == .text && c.hexColor == nil
        case .links: return c.kind == .link
        case .images: return c.kind == .image || c.isMediaFile
        case .files: return c.kind == .file && !c.isMediaFile
        case .colors: return c.hexColor != nil
        }
    }
}

/// Clipboard history plus pinboards. History clips (pinboard == nil) are newest first
/// and trimmed to a limit; pinned clips are copies that never expire.
/// Mutations return the clips they removed so the caller can delete orphaned image files.
public struct History: Codable, Equatable, Sendable {
    public var clips: [Clip] = []
    public var boards: [String] = []

    public init() {}

    @discardableResult
    public mutating func add(_ clip: Clip, limit: Int) -> [Clip] {
        var clip = clip
        clip.pinboard = nil
        var removed = clips.filter { $0.pinboard == nil && $0.fingerprint == clip.fingerprint }
        clips.removeAll { $0.pinboard == nil && $0.fingerprint == clip.fingerprint }
        clips.insert(clip, at: 0)
        var kept = 0
        clips.removeAll { c in
            guard c.pinboard == nil else { return false }
            kept += 1
            if kept > limit { removed.append(c); return true }
            return false
        }
        return removed
    }

    /// Removes history clips copied before the cutoff. Pinned clips never expire.
    @discardableResult
    public mutating func prune(before cutoff: Date) -> [Clip] {
        let removed = clips.filter { $0.pinboard == nil && $0.date < cutoff }
        clips.removeAll { $0.pinboard == nil && $0.date < cutoff }
        return removed
    }

    /// Changes every clip with this content, history and pinned copies alike.
    public mutating func updateClips(withFingerprint fingerprint: String, _ change: (inout Clip) -> Void) {
        for i in clips.indices where clips[i].fingerprint == fingerprint { change(&clips[i]) }
    }

    public mutating func moveToTop(_ id: UUID) {
        guard let i = clips.firstIndex(where: { $0.id == id }) else { return }
        var c = clips.remove(at: i)
        c.date = Date()
        clips.insert(c, at: 0)
    }

    /// Names are trimmed; blank names are ignored.
    public mutating func addBoard(_ name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty, !boards.contains(name) { boards.append(name) }
    }

    /// Pins a copy of the clip; pinning the same content twice to one board is a no-op.
    public mutating func pin(_ id: UUID, to board: String) {
        let board = board.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !board.isEmpty, let src = clips.first(where: { $0.id == id }) else { return }
        addBoard(board)
        guard !clips.contains(where: { $0.pinboard == board && $0.fingerprint == src.fingerprint }) else { return }
        var copy = src
        copy.id = UUID()
        copy.pinboard = board
        clips.insert(copy, at: 0)
    }

    @discardableResult
    public mutating func remove(_ id: UUID) -> [Clip] {
        let removed = clips.filter { $0.id == id }
        clips.removeAll { $0.id == id }
        return removed
    }

    @discardableResult
    public mutating func clearHistory() -> [Clip] {
        let removed = clips.filter { $0.pinboard == nil }
        clips.removeAll { $0.pinboard == nil }
        return removed
    }

    @discardableResult
    public mutating func deleteBoard(_ name: String) -> [Clip] {
        boards.removeAll { $0 == name }
        let removed = clips.filter { $0.pinboard == name }
        clips.removeAll { $0.pinboard == name }
        return removed
    }

    public func items(in board: String?, matching query: String,
                      category: ClipCategory? = nil, app: String? = nil) -> [Clip] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return clips.filter {
            $0.pinboard == board && (q.isEmpty || $0.matches(q))
                && (category?.contains($0) ?? true) && (app == nil || $0.sourceApp == app)
        }
    }

    /// Apps that clips came from, most clips first: (bundle id, name).
    public func sourceApps(limit: Int = 12) -> [(id: String, name: String)] {
        var counts: [String: (name: String, count: Int)] = [:]
        for c in clips {
            guard let id = c.sourceApp else { continue }
            counts[id, default: (c.sourceName ?? id, 0)].count += 1
        }
        return counts.sorted { ($0.value.count, $1.value.name) > ($1.value.count, $0.value.name) }
            .prefix(limit).map { ($0.key, $0.value.name) }
    }

    /// Replaces a text or link clip's text. Rich text and link previews no longer match it, so they go;
    /// the old clip is returned so its unused preview image gets deleted.
    @discardableResult
    public mutating func editText(_ id: UUID, to text: String, fingerprint: String) -> [Clip] {
        guard let i = clips.firstIndex(where: { $0.id == id }), clips[i].kind != .image, clips[i].kind != .file,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, clips[i].text != text else { return [] }
        let old = clips[i]
        clips[i].text = text
        clips[i].kind = Clip.looksLikeLink(text) ? .link : .text
        clips[i].rtf = nil
        clips[i].linkTitle = nil
        clips[i].previewImageFile = nil
        clips[i].fingerprint = fingerprint
        return [old]
    }

    /// Renames a pinboard and moves its clips. False if the new name is blank or taken.
    @discardableResult
    public mutating func renameBoard(_ old: String, to new: String) -> Bool {
        let new = new.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let i = boards.firstIndex(of: old), !new.isEmpty else { return false }
        if new == old { return true }
        guard !boards.contains(new) else { return false }
        boards[i] = new
        for j in clips.indices where clips[j].pinboard == old { clips[j].pinboard = new }
        return true
    }

    /// Image files of removed clips that no remaining clip still uses.
    public func orphanedFiles(_ removed: [Clip]) -> [String] {
        let files: (Clip) -> [String] = { [$0.imageFile, $0.previewImageFile].compactMap { $0 } }
        let live = Set(clips.flatMap(files))
        return Array(Set(removed.flatMap(files)).subtracting(live))
    }
}
