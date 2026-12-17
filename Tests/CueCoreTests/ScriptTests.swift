import XCTest
@testable import CueCore

final class ScriptParserTests: XCTestCase {
    func testPunctuationStaysWithWords() {
        let tokens = ScriptParser.parse("Hello, world — \"quoted\" text.")
        XCTAssertEqual(tokens.map(\.key), ["hello", "world", "quoted", "text"])
        XCTAssertEqual(tokens[1].text, "world —")
        XCTAssertEqual(tokens[2].text, "\"quoted\"")
        XCTAssertTrue(tokens[3].endsSentence)
    }

    func testJoinedWordsSplitButDrawTogether() {
        let tokens = ScriptParser.parse("a well-known and/or tool")
        XCTAssertEqual(tokens.map(\.key), ["a", "well", "known", "and", "or", "tool"])
        XCTAssertFalse(tokens[1].spaceAfter)
        XCTAssertTrue(tokens[2].spaceAfter)
    }

    func testBracketsAreCues() {
        let tokens = ScriptParser.parse("Welcome. [pause and smile] Today we ship.")
        XCTAssertEqual(tokens.map(\.isCue), [false, true, true, true, false, false, false])
    }

    func testLineBreaksAreKept() {
        XCTAssertEqual(ScriptParser.parse("one two\nthree\n\n\nfour").map(\.breaksAfter), [0, 1, 2, 0])
        XCTAssertEqual(ScriptParser.parse("one\r\ntwo\r\n\r\nthree").map(\.breaksAfter), [1, 2, 0])
    }

    func testNumbersAndAcronymsHaveSpokenStarts() {
        let tokens = ScriptParser.parse("In 2026 the 3rd AI")
        XCTAssertTrue(tokens[1].spokenStarts.contains("twenty"))
        XCTAssertTrue(tokens[1].spokenStarts.contains("two"))
        XCTAssertEqual(tokens[3].spokenStarts, ["third"])
        XCTAssertEqual(tokens[4].spokenStarts, ["a"])
    }

    func testEmptyAndPunctuationOnlyScripts() {
        XCTAssertTrue(ScriptParser.parse("").isEmpty)
        XCTAssertTrue(ScriptParser.parse("  \n\n ").isEmpty)
        XCTAssertTrue(ScriptParser.parse("— … !").isEmpty)
    }
}

final class WordsTests: XCTestCase {
    func testNormalize() {
        XCTAssertEqual(Words.normalize("Don't,"), "dont")
        XCTAssertEqual(Words.normalize("Café"), "cafe")
        XCTAssertEqual(Words.normalize("&"), "and")
        XCTAssertEqual(Words.normalize("50%"), "50percent")
        XCTAssertEqual(Words.normalize("—"), "")
        XCTAssertEqual(Words.normalize("Ünïcödé"), "unicode")
    }

    func testSimilar() {
        XCTAssertTrue(Words.similar("record", "recording"))
        XCTAssertTrue(Words.similar("teleprompter", "teleprompters"))
        XCTAssertTrue(Words.similar("recognition", "recognitoin"))
        XCTAssertFalse(Words.similar("cat", "car"))
        XCTAssertFalse(Words.similar("ship", "shop"))
    }

    func testNumbersSpell() {
        XCTAssertEqual(Numbers.spell(2026), "two thousand twenty six")
        XCTAssertEqual(Numbers.yearStyle(2026), "twenty twenty six")
        XCTAssertEqual(Numbers.yearStyle(1905), "nineteen oh five")
        XCTAssertEqual(Numbers.spell(142), "one hundred forty two")
        XCTAssertEqual(Numbers.ordinal("21st"), "twenty first")
        XCTAssertEqual(Numbers.ordinal("12th"), "twelfth")
        XCTAssertNil(Numbers.ordinal("best"))
    }
}

final class FollowerTests: XCTestCase {
    private let script =
        "Today I want to show you a teleprompter that follows your voice. " +
        "It highlights the next words you need to say. [pause] " +
        "When you skip a sentence it catches up on its own."

    private func session() -> ScriptSession { ScriptSession(script: script) }
    private func next(_ s: ScriptSession) -> String { s.tokens[s.position].key }

    func testFollowsExactReading() {
        let s = session()
        s.final("today i want to show you")
        XCTAssertEqual(next(s), "a")
    }

    func testIgnoresFillersAndSmallMistakes() {
        let s = session()
        s.final("um so today uh i want to sho you a teleprompter")
        XCTAssertEqual(next(s), "that")
    }

    func testCommonWordCannotJumpAhead() {
        let s = session()
        s.final("today")
        let before = s.position
        s.final("the")
        XCTAssertEqual(s.position, before)
    }

    func testPartialsCanBeRevisedWithoutLosingPlace() {
        let s = session()
        s.partial("today i")
        s.partial("today i want to")
        s.partial("today i wanted to show")
        XCTAssertEqual(next(s), "you")
        s.final("today i want to show you")
        s.partial("a teleprompter")
        XCTAssertEqual(next(s), "that")
    }

    func testPositionNeverMovesBackByItself() {
        let s = session()
        s.partial("today i want to show you")
        let reached = s.position
        s.partial("today i")
        XCTAssertEqual(s.position, reached)
    }

    func testCuesAreSkipped() {
        let s = session()
        s.final("today i want to show you a teleprompter that follows your voice")
        s.final("it highlights the next words you need to say")
        XCTAssertEqual(next(s), "when")
    }

    func testThreeWordsInARowResyncAfterASkippedSentence() {
        let s = session()
        s.final("today i want to show you a teleprompter that follows your voice")
        s.final("when you skip a sentence")
        XCTAssertEqual(next(s), "it")
    }

    func testDistinctiveWordCanJumpAFewWords() {
        let s = session()
        s.final("today i want")
        s.final("teleprompter")
        XCTAssertEqual(next(s), "that")
    }

    func testSentenceJumps() {
        let s = session()
        s.nextSentence()
        XCTAssertEqual(next(s), "it")
        s.nextSentence()
        XCTAssertEqual(next(s), "when")
        s.nudge(2)
        XCTAssertEqual(next(s), "skip")
        s.previousSentence()
        XCTAssertEqual(next(s), "when")
        s.previousSentence()
        XCTAssertEqual(next(s), "it")
    }

    func testManualJumpIgnoresWordsAlreadyHeardInTheUtterance() {
        let s = session()
        s.partial("today i want to")
        s.nextSentence()
        let jumped = s.position
        s.partial("today i want to show you")
        XCTAssertEqual(s.position, jumped)
        s.partial("today i want to show you it highlights")
        XCTAssertEqual(next(s), "the")
    }

    func testNumbersSaidAsWordsMatch() {
        let s = ScriptSession(script: "We launched in 2026 with 42 people.")
        s.final("we launched in twenty twenty six with forty two people")
        XCTAssertTrue(s.isFinished)
    }

    func testFinishesAtTheEnd() {
        let s = ScriptSession(script: "Short script.")
        s.final("short script")
        XCTAssertTrue(s.isFinished)
    }

    func testAPauseMidSentenceDoesNotLoseThePlace() {
        let s = ScriptSession(script: "one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen")
        s.partial("one two three four five six seven eight nine ten")
        s.endUtterance()
        s.partial("eleven twelve")
        XCTAssertEqual(next(s), "thirteen")
    }

    func testWordCountsSkipCues() {
        let s = ScriptSession(script: "Hello [smile] there friend.")
        XCTAssertEqual(s.follower.spokenWords, 3)
        XCTAssertEqual(s.follower.spokenWordsBefore(1), 1)
        XCTAssertEqual(s.follower.spokenWordsLeft(2), 2)
        XCTAssertEqual(ScriptSession(script: "[only a cue]").follower.spokenWords, 0)
    }

    func testEmptyScriptIsFinishedAndSafe() {
        let s = ScriptSession(script: "")
        XCTAssertTrue(s.isFinished)
        s.partial("hello")
        s.nextSentence()
        s.previousSentence()
        s.nudge(-3)
        s.nudge(3)
        XCTAssertEqual(s.position, 0)
    }

    func testOnMoveFiresOnlyWhenThePositionChanges() {
        let s = session()
        var moves = 0
        s.onMove = { moves += 1 }
        s.partial("today")
        s.partial("today")
        XCTAssertEqual(moves, 1)
    }
}
