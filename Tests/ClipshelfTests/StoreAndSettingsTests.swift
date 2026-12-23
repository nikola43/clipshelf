import AppKit
import Carbon.HIToolbox
import XCTest
import ClipshelfCore
@testable import Clipshelf

final class StoreTests: SandboxTestCase {
    func testDataFolderIsPrivate() throws {
        XCTAssertEqual(try permissions(dir), 0o700)
        XCTAssertEqual(try permissions(store.imagesDir), 0o700)
    }

    func testHistorySurvivesRelaunch() throws {
        store.update { h in h.add(Clip(kind: .text, text: "persist me", fingerprint: "t:p"), limit: 10) }
        store.update { h in h.addBoard("Board"); return [] }
        store.saveNow()
        let file = dir.appendingPathComponent("history.json")
        XCTAssertEqual(try permissions(file), 0o600)
        let reloaded = ClipStore(directory: dir)
        XCTAssertEqual(reloaded.history.clips.first?.text, "persist me")
        XCTAssertEqual(reloaded.history.boards, ["Board"])
    }

    func testDebouncedSaveEventuallyWrites() {
        store.update { h in h.add(Clip(kind: .text, text: "later", fingerprint: "t:l"), limit: 10) }
        let file = dir.appendingPathComponent("history.json")
        let done = expectation(description: "saved")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { done.fulfill() }
        wait(for: [done], timeout: 3)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }

    func testCorruptHistoryFileStartsEmptyInsteadOfCrashing() throws {
        try Data("{not json".utf8).write(to: dir.appendingPathComponent("history.json"))
        XCTAssertTrue(ClipStore(directory: dir).history.clips.isEmpty)
    }

    func testDeletingAClipDeletesItsImageFile() throws {
        let name = store.saveImage(pngData())
        let clip = Clip(kind: .image, imageFile: name, fingerprint: "i:" + name)
        store.update { h in h.add(clip, limit: 10) }
        let url = store.imagesDir.appendingPathComponent(name)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        store.update { h in h.remove(clip.id) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testImageStaysWhilePinnedCopyExists() throws {
        let name = store.saveImage(pngData())
        let clip = Clip(kind: .image, imageFile: name, fingerprint: "i:" + name)
        store.update { h in h.add(clip, limit: 10) }
        store.update { h in h.addBoard("B"); h.pin(clip.id, to: "B"); return [] }
        store.update { h in h.clearHistory() }
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.imagesDir.appendingPathComponent(name).path))
        XCTAssertNotNil(store.image(store.history.items(in: "B", matching: "")[0]))
    }
}

final class PasterTests: SandboxTestCase {
    func testCopyRichTextKeepsFormattingUnlessPlain() {
        let rtf = Data("{\\rtf1 hi}".utf8)
        let clip = Clip(kind: .text, text: "hi", rtf: rtf, fingerprint: "t:hi")
        Paster.copy(clip, plain: false, store: store, to: pasteboard)
        XCTAssertEqual(pasteboard.data(forType: .rtf), rtf)
        XCTAssertEqual(pasteboard.string(forType: .string), "hi")
        Paster.copy(clip, plain: true, store: store, to: pasteboard)
        XCTAssertNil(pasteboard.data(forType: .rtf))
        XCTAssertEqual(pasteboard.string(forType: .string), "hi")
    }

    func testCopyFilesAsFilesOrAsPaths() {
        let path = dir.appendingPathComponent("a.txt").path
        FileManager.default.createFile(atPath: path, contents: Data())
        let clip = Clip(kind: .file, text: path, fileURLs: [path], fingerprint: "f:a")
        Paster.copy(clip, plain: false, store: store, to: pasteboard)
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        XCTAssertEqual(urls?.map(\.path), [path])
        Paster.copy(clip, plain: true, store: store, to: pasteboard)
        XCTAssertEqual(pasteboard.string(forType: .string), path)
    }

    func testCopyImage() {
        let name = store.saveImage(pngData())
        Paster.copy(Clip(kind: .image, imageFile: name, fingerprint: "i"), plain: false, store: store, to: pasteboard)
        XCTAssertNotNil(NSImage(pasteboard: pasteboard))
    }

    func testCopiedClipIsNotRecapturedAsNew() {
        copy("first")
        let clip = store.history.clips[0]
        Paster.copy(clip, plain: false, store: store, to: pasteboard)
        monitor.ignoreCurrentChange()
        monitor.poll()
        XCTAssertEqual(store.history.clips.count, 1)
    }
}

final class SettingsTests: SandboxTestCase {
    func testDefaultsArePrivacyFriendly() {
        XCTAssertTrue(settings.ignoreConfidential)
        XCTAssertTrue(settings.ignoreTransient)
        XCTAssertFalse(settings.linkPreviews)
        XCTAssertFalse(settings.showDuringScreenSharing)
        XCTAssertFalse(settings.mcpEnabled)
        XCTAssertFalse(settings.paused)
        XCTAssertEqual(settings.retention, .month)
        XCTAssertEqual(settings.mcpPort, 47821)
        XCTAssertEqual(settings.activateShortcut, .defaultActivate)
        XCTAssertTrue(settings.ignoredApps.contains("com.apple.keychainaccess"))
    }

    func testChangesPersist() {
        settings.retention = .forever
        settings.alwaysPlainText = true
        settings.mcpPort = 50000
        settings.quickPasteModifier = .option
        settings.ignoredApps = ["com.example.app"]
        let again = Settings(defaults: defaults)
        XCTAssertEqual(again.retention, .forever)
        XCTAssertTrue(again.alwaysPlainText)
        XCTAssertEqual(again.mcpPort, 50000)
        XCTAssertEqual(again.quickPasteModifier, .option)
        XCTAssertEqual(again.ignoredApps, ["com.example.app"])
    }

    func testRecordedAndClearedShortcutsPersist() {
        let s = Shortcut(keyCode: UInt16(kVK_ANSI_C), modifiers: [.option, .command], key: "C")
        settings.activateShortcut = s
        settings.nextBoardShortcut = nil
        let again = Settings(defaults: defaults)
        XCTAssertEqual(again.activateShortcut, s)
        XCTAssertNil(again.nextBoardShortcut, "a cleared shortcut must stay cleared")
        again.resetShortcuts()
        XCTAssertEqual(Settings(defaults: defaults).nextBoardShortcut, .defaultNextBoard)
    }

    func testShortcutDisplayAndCarbonModifiers() {
        XCTAssertEqual(Shortcut.defaultActivate.display, "⇧⌘V")
        let s = Shortcut(keyCode: 0, modifiers: [.control, .option, .shift, .command, .capsLock], key: "A")
        XCTAssertEqual(s.display, "⌃⌥⇧⌘A")
        XCTAssertEqual(s.carbonModifiers, UInt32(cmdKey | optionKey | controlKey | shiftKey))
        XCTAssertFalse(s.flags.contains(.capsLock), "Caps Lock must not be part of a shortcut")
    }

    func testShortcutMatchesOnlyExactModifiers() throws {
        func event(_ flags: NSEvent.ModifierFlags) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                                           context: nil, characters: "v", charactersIgnoringModifiers: "v",
                                           isARepeat: false, keyCode: UInt16(kVK_ANSI_V)))
        }
        XCTAssertTrue(Shortcut.defaultActivate.matches(try event([.command, .shift])))
        XCTAssertTrue(Shortcut.defaultActivate.matches(try event([.command, .shift, .capsLock])))
        XCTAssertFalse(Shortcut.defaultActivate.matches(try event([.command])))
        XCTAssertFalse(Shortcut.defaultActivate.matches(try event([.command, .shift, .option])))
    }

    func testRetentionCutoffs() throws {
        XCTAssertNil(Retention.forever.cutoff)
        let day = try XCTUnwrap(Retention.day.cutoff)
        XCTAssertEqual(day.timeIntervalSinceNow, -86400, accuracy: 5)
        XCTAssertEqual(Retention.allCases.map(\.label), ["Day", "Week", "Month", "Year", "Forever"])
    }
}
