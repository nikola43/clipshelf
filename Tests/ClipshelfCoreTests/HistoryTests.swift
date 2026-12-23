import XCTest
@testable import ClipshelfCore

final class HistoryTests: XCTestCase {
    func text(_ s: String) -> Clip { Clip(kind: .text, text: s, fingerprint: "t:" + s) }

    func testDuplicateMovesToTopInsteadOfRepeating() {
        var h = History()
        h.add(text("a"), limit: 10)
        h.add(text("b"), limit: 10)
        h.add(text("a"), limit: 10)
        XCTAssertEqual(h.items(in: nil, matching: "").map(\.text), ["a", "b"])
    }

    func testLimitTrimsOldestHistoryButNeverPins() {
        var h = History()
        h.add(text("old"), limit: 2)
        h.pin(h.clips[0].id, to: "Keep")
        h.add(text("b"), limit: 2)
        let removed = h.add(text("c"), limit: 2)
        XCTAssertEqual(removed.map(\.text), ["old"])
        XCTAssertEqual(h.items(in: nil, matching: "").map(\.text), ["c", "b"])
        XCTAssertEqual(h.items(in: "Keep", matching: "").map(\.text), ["old"])
    }

    func testPinTwiceIsNoOpAndClearKeepsPins() {
        var h = History()
        h.add(text("x"), limit: 10)
        let id = h.clips[0].id
        h.pin(id, to: "P")
        h.pin(id, to: "P")
        XCTAssertEqual(h.items(in: "P", matching: "").count, 1)
        h.clearHistory()
        XCTAssertTrue(h.items(in: nil, matching: "").isEmpty)
        XCTAssertEqual(h.items(in: "P", matching: "").count, 1)
    }

    func testOrphanedFilesSkipsImagesStillPinned() {
        var h = History()
        var img = Clip(kind: .image, imageFile: "a.png", fingerprint: "i:a")
        img.sourceName = "Preview"
        h.add(img, limit: 10)
        h.pin(h.clips[0].id, to: "P")
        let removed = h.clearHistory()
        XCTAssertEqual(h.orphanedFiles(removed), [])
        let gone = h.deleteBoard("P")
        XCTAssertEqual(h.orphanedFiles(gone), ["a.png"])
    }

    func testSearchNeedsEveryWordIgnoringCaseAndAccents() {
        var h = History()
        h.add(text("Café opening hours"), limit: 10)
        h.add(text("cafe menu"), limit: 10)
        XCTAssertEqual(h.items(in: nil, matching: "CAFE hours").map(\.text), ["Café opening hours"])
    }

    func testLinkDetection() {
        XCTAssertTrue(Clip.looksLikeLink("https://example.com/a?b=1"))
        XCTAssertTrue(Clip.looksLikeLink("  http://x.io  "))
        XCTAssertFalse(Clip.looksLikeLink("see https://example.com"))
        XCTAssertFalse(Clip.looksLikeLink("ftp://example.com"))
        XCTAssertFalse(Clip.looksLikeLink("https://"))
    }

    func testPruneDropsOldHistoryButKeepsPins() {
        var h = History()
        var old = text("old")
        old.date = Date(timeIntervalSinceNow: -3 * 86400)
        h.add(old, limit: 10)
        h.pin(h.clips[0].id, to: "P")
        h.add(text("new"), limit: 10)
        let removed = h.prune(before: Date(timeIntervalSinceNow: -86400))
        XCTAssertEqual(removed.map(\.text), ["old"])
        XCTAssertEqual(h.items(in: nil, matching: "").map(\.text), ["new"])
        XCTAssertEqual(h.items(in: "P", matching: "").count, 1)
    }

    func testLinkPreviewReachesPinnedCopyAndItsFileIsCleanedUp() {
        var h = History()
        h.add(Clip(kind: .link, text: "https://a.io", fingerprint: "t:a"), limit: 10)
        h.pin(h.clips[0].id, to: "P")
        h.updateClips(withFingerprint: "t:a") { $0.linkTitle = "A site"; $0.previewImageFile = "p.png" }
        XCTAssertEqual(h.items(in: "P", matching: "site").count, 1)
        h.clearHistory()
        let gone = h.deleteBoard("P")
        XCTAssertEqual(h.orphanedFiles(gone), ["p.png"])
    }

    func testHexColorDetection() {
        let c = text("#FF6B35").hexColor
        XCTAssertEqual(c?.red, 1)
        XCTAssertEqual(c!.green, 0x6B / 255, accuracy: 0.0001)
        XCTAssertNotNil(text(" #f63 ").hexColor)
        XCTAssertNotNil(text("ff6b35").hexColor)
        XCTAssertNil(text("f63").hexColor)       // 3 digits without # is just text
        XCTAssertNil(text("#GG0000").hexColor)
        XCTAssertNil(text("color #FF6B35").hexColor)
    }
}
