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

final class HistoryEdgeTests: XCTestCase {
    func clip(_ text: String) -> Clip { Clip(kind: .text, text: text, fingerprint: "t:" + text) }

    func testCodableRoundTripKeepsEverything() throws {
        var h = History()
        var c = Clip(kind: .link, text: "https://a.b", rtf: Data([1, 2]), fingerprint: "t:x")
        c.linkTitle = "Title"; c.sourceApp = "com.x"; c.sourceName = "X"
        _ = h.add(c, limit: 10)
        h.addBoard("B"); h.pin(c.id, to: "B")
        let back = try JSONDecoder().decode(History.self, from: JSONEncoder().encode(h))
        XCTAssertEqual(back.boards, ["B"])
        XCTAssertEqual(back.clips.count, 2)
        XCTAssertEqual(back.clips.first { $0.pinboard == nil }?.linkTitle, "Title")
        XCTAssertEqual(back.clips.first { $0.pinboard == nil }?.rtf, Data([1, 2]))
    }

    func testAddBoardIgnoresDuplicatesAndBlankNames() {
        var h = History()
        h.addBoard("Work"); h.addBoard("Work"); h.addBoard("   ")
        XCTAssertEqual(h.boards, ["Work"])
    }

    func testPinCreatesTheBoardButNotForUnknownClipsOrBlankNames() {
        var h = History()
        let c = clip("a")
        _ = h.add(c, limit: 10)
        h.pin(UUID(), to: "B")
        h.pin(c.id, to: "  ")
        XCTAssertEqual(h.clips.count, 1)
        XCTAssertEqual(h.boards, [])
        h.pin(c.id, to: " New ")
        XCTAssertEqual(h.boards, ["New"])
        XCTAssertEqual(h.items(in: "New", matching: "").count, 1)
    }

    func testRemovingAPinnedCopyKeepsTheHistoryOne() {
        var h = History()
        let c = clip("a")
        _ = h.add(c, limit: 10)
        h.addBoard("B"); h.pin(c.id, to: "B")
        let pinned = h.items(in: "B", matching: "")[0]
        _ = h.remove(pinned.id)
        XCTAssertEqual(h.items(in: nil, matching: "").count, 1)
        XCTAssertEqual(h.items(in: "B", matching: "").count, 0)
    }

    func testMatchesAcrossFieldsAndAccents() {
        var c = Clip(kind: .file, text: "/tmp/Résumé Final.pdf", fileURLs: ["/tmp/Résumé Final.pdf"], fingerprint: "f")
        c.sourceName = "Finder"
        XCTAssertTrue(c.matches("resume final"))
        XCTAssertTrue(c.matches("finder"))
        XCTAssertTrue(c.matches(""))
        XCTAssertTrue(c.matches("   "))
        XCTAssertFalse(c.matches("resume missing"))
    }

    func testLimitOfOneKeepsNewest() {
        var h = History()
        _ = h.add(clip("a"), limit: 1)
        let removed = h.add(clip("b"), limit: 1)
        XCTAssertEqual(h.items(in: nil, matching: "").map(\.text), ["b"])
        XCTAssertEqual(removed.map(\.text), ["a"])
    }

    func testLinkDetectionEdgeCases() {
        XCTAssertTrue(Clip.looksLikeLink("  https://example.com/a?b=c  "))
        XCTAssertFalse(Clip.looksLikeLink("https://example.com and more words"))
        XCTAssertFalse(Clip.looksLikeLink("example"))
        XCTAssertFalse(Clip.looksLikeLink(""))
        XCTAssertFalse(Clip.looksLikeLink("https://a.com\nhttps://b.com"))
    }

    func testHexColorEdgeCases() {
        XCTAssertNil(clip("#GGGGGG").hexColor)
        XCTAssertNil(clip("#12345").hexColor)
        XCTAssertNil(clip("123").hexColor, "3 bare digits is a number, not a colour")
        XCTAssertNotNil(clip("  #abc  ").hexColor)
    }
}

final class NiceToHaveTests: XCTestCase {
    func text(_ t: String, app: String? = nil) -> Clip {
        var c = Clip(kind: .text, text: t, fingerprint: "t:" + t)
        c.sourceApp = app; c.sourceName = app.map { $0.uppercased() }
        return c
    }

    func file(_ path: String) -> Clip { Clip(kind: .file, text: path, fileURLs: [path], fingerprint: "f:" + path) }

    func testCategories() {
        XCTAssertTrue(ClipCategory.text.contains(text("hello")))
        XCTAssertFalse(ClipCategory.text.contains(text("#FF0000")))
        XCTAssertTrue(ClipCategory.colors.contains(text("#FF0000")))
        XCTAssertTrue(ClipCategory.links.contains(Clip(kind: .link, text: "https://a.b", fingerprint: "l")))
        XCTAssertTrue(ClipCategory.images.contains(Clip(kind: .image, imageFile: "x.png", fingerprint: "i")))
        XCTAssertTrue(ClipCategory.images.contains(file("/a/photo.JPG")))
        XCTAssertTrue(ClipCategory.images.contains(file("/a/clip.mp4")))
        XCTAssertFalse(ClipCategory.files.contains(file("/a/photo.jpg")))
        XCTAssertTrue(ClipCategory.files.contains(file("/a/report.pdf")))
        XCTAssertTrue(ClipCategory.files.contains(Clip(kind: .file, text: "", fileURLs: ["/a.jpg", "/b.jpg"], fingerprint: "m")))
    }

    func testItemsFilterByCategoryAppAndQuery() {
        var h = History()
        for c in [text("alpha", app: "com.notes"), text("beta", app: "com.mail"), text("#00FF00", app: "com.notes"), file("/x/report.pdf")] {
            _ = h.add(c, limit: 100)
        }
        XCTAssertEqual(h.items(in: nil, matching: "", app: "com.notes").count, 2)
        XCTAssertEqual(h.items(in: nil, matching: "", category: .text, app: "com.notes").map(\.text), ["alpha"])
        XCTAssertEqual(h.items(in: nil, matching: "beta", category: .text).count, 1)
        XCTAssertEqual(h.items(in: nil, matching: "", category: .files).count, 1)
        XCTAssertEqual(h.items(in: nil, matching: "", category: .images).count, 0)
    }

    func testSourceAppsMostUsedFirst() {
        var h = History()
        for (t, a) in [("1", "com.b"), ("2", "com.a"), ("3", "com.a"), ("4", nil)] { _ = h.add(text(t, app: a), limit: 100) }
        XCTAssertEqual(h.sourceApps().map(\.id), ["com.a", "com.b"])
        XCTAssertEqual(h.sourceApps().first?.name, "COM.A")
        XCTAssertEqual(h.sourceApps(limit: 1).count, 1)
    }

    func testEditText() {
        var h = History()
        var link = Clip(kind: .link, text: "https://a.com", rtf: Data([1]), fingerprint: "t:a")
        link.linkTitle = "A"; link.previewImageFile = "p.png"
        _ = h.add(link, limit: 10)
        let removed = h.editText(link.id, to: "plain words now", fingerprint: "t:new")
        let c = h.clips[0]
        XCTAssertEqual(c.text, "plain words now")
        XCTAssertEqual(c.kind, .text)
        XCTAssertNil(c.rtf); XCTAssertNil(c.linkTitle); XCTAssertNil(c.previewImageFile)
        XCTAssertEqual(c.fingerprint, "t:new")
        XCTAssertEqual(c.id, link.id)
        XCTAssertEqual(h.orphanedFiles(removed), ["p.png"])
        h.editText(link.id, to: "https://b.com", fingerprint: "t:b")
        XCTAssertEqual(h.clips[0].kind, .link)
    }

    func testEditRefusesBlankTextImagesAndFiles() {
        var h = History()
        let t = text("keep")
        let img = Clip(kind: .image, imageFile: "i.png", fingerprint: "i")
        _ = h.add(t, limit: 10); _ = h.add(img, limit: 10)
        XCTAssertTrue(h.editText(t.id, to: "  \n", fingerprint: "x").isEmpty)
        XCTAssertTrue(h.editText(img.id, to: "text", fingerprint: "x").isEmpty)
        XCTAssertTrue(h.editText(UUID(), to: "text", fingerprint: "x").isEmpty)
        XCTAssertEqual(h.clips.first { $0.id == t.id }?.text, "keep")
    }

    func testRenameBoard() {
        var h = History()
        let c = text("a")
        _ = h.add(c, limit: 10)
        h.addBoard("Old"); h.addBoard("Other"); h.pin(c.id, to: "Old")
        XCTAssertFalse(h.renameBoard("Old", to: "Other"))
        XCTAssertFalse(h.renameBoard("Old", to: "   "))
        XCTAssertFalse(h.renameBoard("Missing", to: "X"))
        XCTAssertTrue(h.renameBoard("Old", to: "Old"))
        XCTAssertTrue(h.renameBoard("Old", to: " New "))
        XCTAssertEqual(h.boards, ["New", "Other"])
        XCTAssertEqual(h.items(in: "New", matching: "").count, 1)
        XCTAssertEqual(h.items(in: "Old", matching: "").count, 0)
    }

    func testCombined() {
        XCTAssertNil(Clip.combined([]))
        let a = text("a")
        XCTAssertEqual(Clip.combined([a]), a)
        XCTAssertEqual(Clip.combined([text("one"), text("two")])?.text, "one\ntwo")
        let files = Clip.combined([file("/a"), file("/b")])
        XCTAssertEqual(files?.kind, .file)
        XCTAssertEqual(files?.fileURLs, ["/a", "/b"])
        let mixed = Clip.combined([text("x"), Clip(kind: .image, imageFile: "i", fingerprint: "i"), file("/f")])
        XCTAssertEqual(mixed?.kind, .text)
        XCTAssertEqual(mixed?.text, "x\n/f")
        XCTAssertNil(Clip.combined([Clip(kind: .image, imageFile: "i", fingerprint: "i"), Clip(kind: .image, imageFile: "j", fingerprint: "j")]))
    }
}
