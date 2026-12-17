import XCTest
@testable import CueCore

final class ChecklistTests: XCTestCase {
    func testParserStripsMarkers() {
        let items = ChecklistParser.parse("- [ ] Intro\n* Demo the app\n\n3. Pricing\n• [x] Questions\r\nPlain line")
        XCTAssertEqual(items, ["Intro", "Demo the app", "Pricing", "Questions", "Plain line"])
    }

    func testStems() {
        let cases = [
            ("recordings", "record"), ("recorded", "record"), ("recording", "record"),
            ("hiding", "hid"), ("hide", "hid"), ("stopped", "stop"), ("falling", "fall"),
            ("studies", "studi"), ("study", "studi"),
        ]
        for (word, stem) in cases { XCTAssertEqual(Stemmer.stem(word), stem, word) }
    }

    func testKeywordsDropPresentingWords() {
        XCTAssertEqual(TopicMatcher.keywords("Show how to hide it from screen recordings"), ["hid", "screen", "record"])
    }

    func testParaphraseWithKeyWordsTicks() {
        let c = ChecklistSession(text: "Hide the window from screen recordings\nPricing and plans")
        c.partial("so now i'm hiding it")
        XCTAssertEqual(c.position, 0)
        c.partial("so now i'm hiding it so the screen recorder can't see it")
        XCTAssertEqual(c.position, 1)
    }

    func testMovingOnToTheNextPointTicksTheCurrentOne() {
        let c = ChecklistSession(text: "Introduce the team\nPricing and plans\nQuestions")
        c.final("let's look at pricing and the plans we offer")
        XCTAssertEqual(c.position, 1)
    }

    func testWordsBeforeATickDoNotCountForTheNextPoint() {
        let c = ChecklistSession(text: "Pricing\nPricing tiers for teams")
        c.partial("our pricing")
        XCTAssertEqual(c.position, 1)
        c.partial("our pricing is simple")
        XCTAssertEqual(c.position, 1)
        c.final("our pricing is simple, with tiers for teams")
        XCTAssertEqual(c.position, 2)
    }

    func testJudgeTicksOnlyTheCurrentPoint() {
        let c = ChecklistSession(text: "One\nTwo\nThree")
        c.judged(1, covered: true)
        XCTAssertEqual(c.position, 0)
        c.judged(0, covered: true)
        XCTAssertEqual(c.position, 1)
        c.back()
        XCTAssertEqual(c.position, 0)
    }

    func testTranscriptHoldsWhatWasSaidForThePoint() {
        let c = ChecklistSession(text: "Alpha topic\nBeta topic")
        c.final("hello everyone")
        c.partial("welcome to")
        XCTAssertEqual(c.transcript(), "hello everyone welcome to")
        XCTAssertEqual(c.wordsSincePointBegan, 4)
    }

    func testEmptyChecklistIsFinished() {
        let c = ChecklistSession(text: "\n\n- \n")
        XCTAssertTrue(c.isFinished)
        c.partial("anything at all")
        c.tick()
        c.back()
        XCTAssertEqual(c.position, 0)
    }
}
