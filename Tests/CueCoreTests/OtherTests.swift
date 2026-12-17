import Foundation
import XCTest
@testable import CueCore

final class PaceTests: XCTestCase {
    func testMeasuresWordsPerMinute() {
        var now: TimeInterval = 0
        let pace = PaceMeter(clock: { now })
        pace.record(0)
        XCTAssertNil(pace.wordsPerMinute)
        now = 10
        pace.record(25)
        XCTAssertEqual(pace.wordsPerMinute ?? 0, 150, accuracy: 0.001)
        XCTAssertEqual(pace.timeLeft(wordsLeft: 150), 60, accuracy: 0.001)
    }

    func testUsesDefaultPaceUntilMeasured() {
        let pace = PaceMeter(clock: { 0 })
        XCTAssertEqual(pace.timeLeft(wordsLeft: 140), 60, accuracy: 0.001)
        XCTAssertEqual(PaceMeter.format(125), "2:05")
        XCTAssertEqual(PaceMeter.format(3605), "1:00:05")
        XCTAssertEqual(PaceMeter.format(-3), "0:00")
    }
}

final class ImportTests: XCTestCase {
    func testMarkdownReadsAsSpokenText() {
        let md = "---\ntitle: x\n---\n# Welcome\n\nThis is **bold** and *soft* with a [link](http://x.y).\n\n- first point\n- second\n\n```\ncode\n```\n<!-- note -->\n> quoted line"
        XCTAssertEqual(ScriptImporter.fromMarkdown(md), "Welcome\n\nThis is bold and soft with a link.\n\nfirst point\nsecond\n\nquoted line")
    }

    func testCleanTidiesWhitespace() {
        XCTAssertEqual(ScriptImporter.clean("a  \r\nb\u{00A0}c\n\n\n\nd  "), "a\nb c\n\nd")
    }

    func testSummary() {
        XCTAssertEqual(ScriptImporter.summary(words: 0), "")
        XCTAssertEqual(ScriptImporter.summary(words: 1), "1 word · under a minute")
        XCTAssertEqual(ScriptImporter.summary(words: 420), "420 words · about 3 min")
    }
}

final class SettingsTests: XCTestCase {
    private func tempURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("cue-tests-\(UUID().uuidString)")
            .appendingPathComponent("settings.json")
    }

    func testRoundTripsAndRepairs() throws {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let store = SettingsStore(url: url)
        var s = store.load()
        XCTAssertEqual(s.shortcut(.startPause)?.label, "⌃⌥P")
        s.script = "hello"
        s.mode = .checklist
        s.lines = 99
        s.judge = .localServer
        s.hotkeys[.restart] = Shortcut(keyCode: 15, modifiers: Shortcut.command | Shortcut.shift, label: "⇧⌘R")
        s.hotkeys[.stop] = Shortcut(keyCode: -1, modifiers: 0, label: "")
        try store.save(s)

        let back = store.load()
        XCTAssertEqual(back.script, "hello")
        XCTAssertEqual(back.mode, .checklist)
        XCTAssertEqual(back.lines, 6)
        XCTAssertEqual(back.judge, .localServer)
        XCTAssertEqual(back.shortcut(.restart)?.label, "⇧⌘R")
        XCTAssertNil(back.shortcut(.stop))
        XCTAssertEqual(back.shortcut(.forward)?.label, "⌃⌥→")

        try Data("{ broken".utf8).write(to: url)
        XCTAssertEqual(store.load().script, "")
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path + ".broken"))
    }

    func testOneBadFieldKeepsTheRest() throws {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let json = #"{"script":"kept","mode":"nonsense","fontSize":5,"lines":"three","hotkeys":null,"judge":"cloud","offsetX":null}"#
        try Data(json.utf8).write(to: url)
        let s = SettingsStore(url: url).load()
        XCTAssertEqual(s.script, "kept")
        XCTAssertEqual(s.mode, .script)
        XCTAssertEqual(s.fontSize, 12)
        XCTAssertEqual(s.lines, 3)
        XCTAssertEqual(s.judge, .cloud)
        XCTAssertNil(s.offsetX)
        XCTAssertEqual(s.shortcut(.startPause)?.label, "⌃⌥P")
    }
}
