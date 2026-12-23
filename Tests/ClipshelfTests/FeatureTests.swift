import AppKit
import Carbon.HIToolbox
import XCTest
import ClipshelfCore
@testable import Clipshelf

final class PasteStackTests: SandboxTestCase {
    func testCollectsOnlyWhileActiveFirstInFirstOut() {
        let stack = PasteStack()
        stack.add(Clip(kind: .text, text: "ignored", fingerprint: "x"))
        XCTAssertTrue(stack.items.isEmpty)
        stack.start()
        for t in ["one", "two", "three"] { stack.add(Clip(kind: .text, text: t, fingerprint: t)) }
        XCTAssertEqual(stack.popNext()?.text, "one")
        XCTAssertEqual(stack.popNext()?.text, "two")
        XCTAssertEqual(stack.items.count, 1)
        stack.stop()
        XCTAssertNil(stack.popNext())
        XCTAssertFalse(stack.isActive)
    }

    func testMonitorReportsEveryCopyInOrderEvenRepeats() {
        var seen: [String] = []
        monitor.onCapture = { seen.append($0.text ?? "") }
        copy("a"); copy("b"); copy("a")
        XCTAssertEqual(seen, ["a", "b", "a"])
    }

    func testOnlyTheUsersPlainCommandVCounts() throws {
        func key(_ code: Int, _ flags: CGEventFlags, marker: Bool = false, repeated: Bool = false) throws -> CGEvent {
            let e = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: true))
            e.flags = flags
            if marker { e.setIntegerValueField(.eventSourceUserData, value: Paster.eventMarker) }
            if repeated { e.setIntegerValueField(.keyboardEventAutorepeat, value: 1) }
            return e
        }
        XCTAssertTrue(PasteStackController.isUserPaste(try key(kVK_ANSI_V, .maskCommand)))
        XCTAssertTrue(PasteStackController.isUserPaste(try key(kVK_ANSI_V, [.maskCommand, .maskAlphaShift])), "Caps Lock is fine")
        XCTAssertFalse(PasteStackController.isUserPaste(try key(kVK_ANSI_V, .maskCommand, marker: true)), "Clipshelf's own paste")
        XCTAssertFalse(PasteStackController.isUserPaste(try key(kVK_ANSI_V, .maskCommand, repeated: true)))
        XCTAssertFalse(PasteStackController.isUserPaste(try key(kVK_ANSI_V, [.maskCommand, .maskShift])))
        XCTAssertFalse(PasteStackController.isUserPaste(try key(kVK_ANSI_V, [.maskCommand, .maskAlternate])))
        XCTAssertFalse(PasteStackController.isUserPaste(try key(kVK_ANSI_V, [])))
        XCTAssertFalse(PasteStackController.isUserPaste(try key(kVK_ANSI_C, .maskCommand)))
    }

    func testPasteStackShortcutPersistsAndResets() {
        XCTAssertEqual(settings.pasteStackShortcut?.display, "⇧⌘C")
        settings.pasteStackShortcut = nil
        XCTAssertNil(Settings(defaults: defaults).pasteStackShortcut)
        settings.resetShortcuts()
        XCTAssertEqual(Settings(defaults: defaults).pasteStackShortcut, .defaultPasteStack)
    }

    func testOneLine() {
        XCTAssertEqual(Clip(kind: .text, text: "  first line \nsecond", fingerprint: "a").oneLine, "first line")
        XCTAssertEqual(Clip(kind: .file, text: "", fileURLs: ["/a/b.txt"], fingerprint: "f").oneLine, "b.txt")
        XCTAssertEqual(Clip(kind: .file, text: "", fileURLs: ["/a", "/b"], fingerprint: "f").oneLine, "2 files")
        XCTAssertEqual(Clip(kind: .image, imageFile: "i", fingerprint: "i").oneLine, "Image")
    }
}

final class PanelModelTests: SandboxTestCase {
    var model: PanelModel!
    var pasted: [(Clip, Bool)] = []

    override func setUpWithError() throws {
        try super.setUpWithError()
        model = PanelModel(store: store, settings: settings)
        model.onPaste = { [unowned self] in self.pasted.append(($0, $1)) }
        for t in ["d", "c", "b", "a"] { copy(t) } // newest first: a b c d
    }

    func testPlainEnterPastesSelection() {
        model.selection = 1
        model.pasteSelection(plain: true)
        XCTAssertEqual(pasted.first?.0.text, "b")
        XCTAssertEqual(pasted.first?.1, true)
    }

    func testCommandClickMarksAndPastesTogetherInShelfOrder() {
        model.click(2, modifiers: .command) // marks current (0) and 2
        XCTAssertEqual(model.marked.count, 2)
        model.click(1, modifiers: .command)
        model.click(2, modifiers: .command) // unmark
        model.pasteSelection(plain: false)
        XCTAssertEqual(pasted.first?.0.text, "a\nb")
    }

    func testShiftClickMarksRangeAndPlainClickClears() {
        model.click(1, modifiers: [])
        model.click(3, modifiers: .shift)
        XCTAssertEqual(Set(model.items.filter { model.marked.contains($0.id) }.compactMap(\.text)), ["b", "c", "d"])
        model.click(0, modifiers: [])
        XCTAssertTrue(model.marked.isEmpty)
        XCTAssertEqual(model.selection, 0)
    }

    func testChangingFiltersOrResetClearsMarks() {
        model.click(1, modifiers: .command)
        model.query = "a"
        XCTAssertTrue(model.marked.isEmpty)
        model.click(0, modifiers: .command)
        model.reset()
        XCTAssertTrue(model.marked.isEmpty)
    }

    func testFilters() {
        copy("https://example.com")
        model.category = .links
        XCTAssertEqual(model.items.map(\.text), ["https://example.com"])
        model.category = nil
        model.app = "com.other"
        XCTAssertTrue(model.items.isEmpty)
        model.app = "com.example.editor"
        XCTAssertEqual(model.items.count, 5)
        model.reset()
        XCTAssertNil(model.category)
        XCTAssertNil(model.app)
    }

    func testEditSaveAndCancel() {
        let clip = model.items[0]
        model.startEdit(clip)
        model.editText = "edited"
        model.cancelEdit()
        XCTAssertEqual(store.history.clips[0].text, "a")
        model.startEdit(clip)
        model.editText = "edited"
        model.saveEdit()
        XCTAssertNil(model.editing)
        XCTAssertEqual(store.history.clips.first { $0.id == clip.id }?.text, "edited")
        copy("edited")
        XCTAssertEqual(store.history.clips.filter { $0.text == "edited" }.count, 1, "edited text has the right fingerprint")
    }

    func testEditIgnoresImages() {
        model.startEdit(Clip(kind: .image, imageFile: "x", fingerprint: "i"))
        XCTAssertNil(model.editing)
    }

    func testRenameBoardKeepsItSelected() {
        model.startNewBoard(pinning: model.items[0])
        model.newBoardName = "Work"
        model.commitNewBoard()
        model.board = "Work"
        model.startRename("Work")
        XCTAssertEqual(model.newBoardName, "Work")
        model.newBoardName = "Projects"
        model.commitNewBoard()
        XCTAssertEqual(model.boards, ["Projects"])
        XCTAssertEqual(model.board, "Projects")
        XCTAssertEqual(model.items.count, 1)
        XCTAssertFalse(model.namingBoard)
    }
}
