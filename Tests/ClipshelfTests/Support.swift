import AppKit
import XCTest
import ClipshelfCore
@testable import Clipshelf

/// A throwaway data folder, settings domain and pasteboard, so tests never touch the user's real ones.
class SandboxTestCase: XCTestCase {
    var dir: URL!
    var suiteName: String!
    var defaults: UserDefaults!
    var settings: Settings!
    var store: ClipStore!
    var pasteboard: NSPasteboard!
    var monitor: ClipboardMonitor!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("clipshelf-tests-\(UUID().uuidString)")
        suiteName = "clipshelf-tests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        settings = Settings(defaults: defaults)
        store = ClipStore(directory: dir)
        pasteboard = NSPasteboard(name: .init("clipshelf-tests-\(UUID().uuidString)"))
        monitor = ClipboardMonitor(store: store, settings: settings, pasteboard: pasteboard)
        monitor.frontmostApp = { ("com.example.editor", "Editor") }
    }

    override func tearDownWithError() throws {
        pasteboard.releaseGlobally()
        defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: dir)
    }

    /// Puts a string on the test pasteboard and lets the monitor see it.
    func copy(_ text: String, extraTypes: [String] = []) {
        pasteboard.clearContents()
        pasteboard.declareTypes([.string] + extraTypes.map { .init($0) }, owner: nil)
        pasteboard.setString(text, forType: .string)
        for t in extraTypes { pasteboard.setData(Data(), forType: .init(t)) }
        monitor.poll()
    }

    func pngData(width: Int = 4, height: Int = 3) -> Data {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                   bytesPerRow: 0, bitsPerPixel: 0)!
        return rep.representation(using: .png, properties: [:])!
    }

    func permissions(_ url: URL) throws -> Int {
        (try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber)?.intValue ?? -1
    }
}
