import Foundation
import XCTest
@testable import CueCore

private final class FakeJudge: TopicJudge {
    var asked: [TopicQuestion] = []
    let answer: Bool?
    let failure: Error?
    init(_ answer: Bool?, failure: Error? = nil) {
        self.answer = answer
        self.failure = failure
    }
    func covers(_ question: TopicQuestion) async throws -> Bool? {
        asked.append(question)
        if let failure { throw failure }
        return answer
    }
}

@MainActor
final class JudgeLoopTests: XCTestCase {
    private var now: TimeInterval = 0

    private func settle() async {
        for _ in 0..<5 { await Task.yield() }
        try? await Task.sleep(nanoseconds: 20_000_000)
    }

    func testAsksAfterAPauseAndTicksThePoint() async {
        let session = ChecklistSession(text: "Welcome everyone\nThe roadmap for next year\nQuestions")
        let judge = FakeJudge(true)
        let loop = JudgeLoop(session: session, judge: judge, now: { [unowned self] in self.now }, startTimer: false)
        defer { loop.stop() }

        session.partial("hi folks great to have you all here")
        loop.heard()
        loop.tick()
        XCTAssertTrue(judge.asked.isEmpty)   // still talking

        now += 1
        loop.tick()
        await settle()
        XCTAssertEqual(judge.asked.count, 1)
        XCTAssertEqual(judge.asked.first?.point, "Welcome everyone")
        XCTAssertEqual(judge.asked.first?.next, "The roadmap for next year")
        XCTAssertNil(judge.asked.first?.previous)
        XCTAssertEqual(session.position, 1)
    }

    func testDoesNotAskTwiceAboutTheSameWordsOrTooFewWords() async {
        let session = ChecklistSession(text: "Alpha\nBeta")
        let judge = FakeJudge(false)
        let loop = JudgeLoop(session: session, judge: judge, now: { [unowned self] in self.now }, startTimer: false)
        defer { loop.stop() }

        session.partial("so")
        loop.heard()
        now += 2
        loop.tick()
        XCTAssertTrue(judge.asked.isEmpty)

        session.partial("so let me start with the first thing")
        loop.heard()
        now += 2
        loop.tick()
        await settle()
        loop.heard()
        now += 2
        loop.tick()
        await settle()
        XCTAssertEqual(judge.asked.count, 1)
        XCTAssertEqual(session.position, 0)
    }

    func testFailureRestsAndReports() async {
        let session = ChecklistSession(text: "Alpha\nBeta")
        let judge = FakeJudge(nil, failure: JudgeError(status: 401, message: "bad key"))
        let loop = JudgeLoop(session: session, judge: judge, now: { [unowned self] in self.now }, startTimer: false)
        defer { loop.stop() }
        var failures: [String] = []
        loop.onFailure = { failures.append($0) }

        session.partial("one two three four five")
        loop.heard()
        now += 2
        loop.tick()
        await settle()
        XCTAssertEqual(failures.count, 1)
        XCTAssertTrue(failures[0].contains("refused"))

        session.partial("one two three four five six seven")
        loop.heard()
        now += 5
        loop.tick()
        await settle()
        XCTAssertEqual(judge.asked.count, 1)   // resting

        now += 30
        loop.tick()
        await settle()
        XCTAssertEqual(judge.asked.count, 2)
    }
}

final class JudgeParsingTests: XCTestCase {
    private func reply(_ content: String?, finish: String = "stop") -> Data {
        var message: [String: Any] = ["role": "assistant"]
        if let content { message["content"] = content }
        let root: [String: Any] = ["choices": [["message": message, "finish_reason": finish]]]
        return try! JSONSerialization.data(withJSONObject: root)
    }

    func testParsesAnswers() {
        XCTAssertEqual(ChatTopicJudge.parseReply(reply("Yes")).answer, true)
        XCTAssertEqual(ChatTopicJudge.parseReply(reply("**No.**")).answer, false)
        XCTAssertNil(ChatTopicJudge.parseReply(reply("maybe")).answer)
        XCTAssertNil(ChatTopicJudge.parseReply(reply("Yesterday")).answer)
        XCTAssertNil(ChatTopicJudge.parseReply(Data("not json".utf8)).answer)
        let ranOut = ChatTopicJudge.parseReply(reply(nil, finish: "length"))
        XCTAssertNil(ranOut.answer)
        XCTAssertTrue(ranOut.ranOut)
    }

    func testErrorMessages() {
        XCTAssertEqual(ChatTopicJudge.errorMessage(Data(#"{"error":{"message":"No auth"}}"#.utf8)), "No auth")
        XCTAssertEqual(ChatTopicJudge.errorMessage(Data(#"[{"error":{"message":"Gemini says no"}}]"#.utf8)), "Gemini says no")
        XCTAssertEqual(ChatTopicJudge.errorMessage(Data(#"{"error":"plain"}"#.utf8)), "plain")
    }

    func testFastSettingsPerService() throws {
        XCTAssertEqual(ChatTopicJudge.fastSettings(URL(string: "https://openrouter.ai/api/v1/chat/completions")!).count, 3)
        XCTAssertEqual(ChatTopicJudge.fastSettings(URL(string: "http://localhost:11434/v1/chat/completions")!).first?["reasoning_effort"] as? String, "none")
        XCTAssertEqual(ChatTopicJudge.fastSettings(URL(string: "https://api.openai.com/v1/chat/completions")!).first?["reasoning_effort"] as? String, "minimal")
    }

    func testLocalAddresses() {
        XCTAssertTrue(ChatTopicJudge.isLocal("http://localhost:11434/v1"))
        XCTAssertTrue(ChatTopicJudge.isLocal("http://127.0.0.1:1234/v1"))
        XCTAssertFalse(ChatTopicJudge.isLocal("https://openrouter.ai/api/v1"))
        XCTAssertThrowsError(try ChatTopicJudge(baseURL: "not a url", model: "m", apiKey: ""))
    }

    func testPromptMentionsNeighbours() {
        let q = TopicQuestion(point: "Pricing", previous: "Intro", next: nil, transcript: "so it costs ten dollars")
        XCTAssertEqual(q.prompt, "Previous point (done): Intro\nCurrent point: Pricing\nSaid since the current point started: \"so it costs ten dollars\"\nCovered?")
    }
}
