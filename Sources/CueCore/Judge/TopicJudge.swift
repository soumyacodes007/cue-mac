import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// What the judge is asked about: the current point, its neighbours, and what was said.
public struct TopicQuestion: Equatable, Sendable {
    public var point: String
    public var previous: String?
    public var next: String?
    public var transcript: String

    public init(point: String, previous: String?, next: String?, transcript: String) {
        self.point = point
        self.previous = previous
        self.next = next
        self.transcript = transcript
    }

    /// The instructions every judge gets.
    public static let instructions =
        "You watch a live talk and keep the speaker's checklist. Given the current talking point and what the " +
        "speaker said since it started (a speech-recognition transcript without punctuation, which may contain " +
        "mistakes), answer yes if they have covered it in any words, introduced it, said they are done with it, " +
        "or clearly moved on to the next point. Answer no if they are still on the previous point, only say " +
        "they will get to it later, or are talking about something else."

    /// The question in words.
    public var prompt: String {
        var s = ""
        if let previous { s += "Previous point (done): \(previous)\n" }
        s += "Current point: \(point)\n"
        if let next { s += "Next point: \(next)\n" }
        s += "Said since the current point started: \"\(transcript)\"\n"
        s += "Covered?"
        return s
    }
}

/// Decides whether a presenter has covered a talking point. Nil means "could not tell".
public protocol TopicJudge: AnyObject {
    func covers(_ question: TopicQuestion) async throws -> Bool?
}

public struct JudgeError: LocalizedError, Equatable {
    public var status: Int
    public var message: String

    public init(status: Int, message: String) {
        self.status = status
        self.message = message
    }

    public var errorDescription: String? {
        switch status {
        case 401, 403: return "The API key was refused (\(message))."
        case 402: return "The account has no credit left (\(message))."
        case 404: return "The model or address was not found (\(message))."
        case 429: return "Rate limited; trying again shortly."
        case 0: return message
        default: return "\(status): \(message)"
        }
    }
}

/// Asks any OpenAI-compatible chat API: a local server (Ollama, LM Studio, llama.cpp) or a cloud one.
public final class ChatTopicJudge: TopicJudge, @unchecked Sendable {
    private let endpoint: URL
    private let model: String
    private let apiKey: String
    private let session: URLSession
    private let ladder: [[String: Any]]
    private var rung = 0

    public init(baseURL: String, model: String, apiKey: String, session: URLSession = .shared) throws {
        var base = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        guard let url = URL(string: base + "/chat/completions"), let scheme = url.scheme, ["http", "https"].contains(scheme), url.host != nil else {
            throw JudgeError(status: 0, message: "The server address isn't a web address.")
        }
        endpoint = url
        self.model = model.trimmingCharacters(in: .whitespacesAndNewlines)
        self.apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        self.session = session
        ladder = Self.fastSettings(url)
    }

    /// True for a server on this Mac, so nothing leaves it.
    public static func isLocal(_ baseURL: String) -> Bool {
        guard let host = URL(string: baseURL.trimmingCharacters(in: .whitespaces))?.host?.lowercased() else { return false }
        return host == "localhost" || host == "127.0.0.1" || host == "::1" || host == "[::1]" || host.hasSuffix(".local")
    }

    /// Ways to ask a model not to think before answering, most effective first. Services and models accept
    /// different ones; a setting a model rejects is dropped for the next, and the last rung lets it think.
    static func fastSettings(_ endpoint: URL) -> [[String: Any]] {
        let host = endpoint.host?.lowercased() ?? ""
        if host.hasSuffix("openrouter.ai") {
            return [["reasoning": ["effort": "none"]], ["reasoning": ["effort": "minimal"]], [:]]
        }
        if isLocal(endpoint.absoluteString) {
            return [["reasoning_effort": "none"], [:]]
        }
        return [["reasoning_effort": "minimal"], [:]]
    }

    private var lastRung: Bool { rung >= ladder.count - 1 }

    public func covers(_ question: TopicQuestion) async throws -> Bool? {
        while true {
            let (data, status) = try await send(question)
            if status == 400 && !lastRung {
                rung += 1   // the model rejected this setting; it won't accept it next time either
                continue
            }
            guard (200..<300).contains(status) else {
                throw JudgeError(status: status, message: Self.errorMessage(data) ?? HTTPURLResponse.localizedString(forStatusCode: status))
            }
            let reply = Self.parseReply(data)
            if reply.answer == nil && reply.ranOut && !lastRung {
                rung += 1   // it spent its tokens thinking; ask in a way that leaves room to answer
                continue
            }
            return reply.answer
        }
    }

    private func send(_ q: TopicQuestion) async throws -> (Data, Int) {
        var body: [String: Any] = [
            "model": model,
            "temperature": 0,
            // Thinking off needs a word; the last rung lets the model think, so it needs room.
            "max_tokens": lastRung ? 1024 : 200,
            "messages": [
                ["role": "system", "content": TopicQuestion.instructions + " Reply with the single word yes or no."],
                ["role": "user", "content": q.prompt],
            ],
        ]
        for (name, value) in ladder[rung] { body[name] = value }

        var request = URLRequest(url: endpoint, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !apiKey.isEmpty { request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization") }
        request.setValue("Cue teleprompter", forHTTPHeaderField: "X-Title")

        return try await withCheckedThrowingContinuation { continuation in
            session.dataTask(with: request) { data, response, error in
                if let error {
                    continuation.resume(throwing: JudgeError(status: 0, message: error.localizedDescription))
                } else {
                    continuation.resume(returning: (data ?? Data(), (response as? HTTPURLResponse)?.statusCode ?? 0))
                }
            }.resume()
        }
    }

    /// The first yes or no in the reply ("**Yes.**" counts), and whether the model ran out of tokens.
    static func parseReply(_ data: Data) -> (answer: Bool?, ranOut: Bool) {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choice = (root["choices"] as? [[String: Any]])?.first else { return (nil, false) }
        let ranOut = (choice["finish_reason"] as? String) == "length"
        guard let content = (choice["message"] as? [String: Any])?["content"] as? String,
              !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return (nil, ranOut) }
        return (yesOrNo(content), ranOut)
    }

    /// "Yes." → true, "**no**" → false, anything else → nil.
    public static func yesOrNo(_ text: String) -> Bool? {
        for word in text.lowercased().split(whereSeparator: { !$0.isLetter }) {
            if word == "yes" { return true }
            if word == "no" { return false }
        }
        return nil
    }

    static func errorMessage(_ data: Data) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: data) else { return nil }
        let node = (root as? [Any])?.first ?? root
        guard let error = (node as? [String: Any])?["error"] else { return nil }
        if let text = error as? String { return text }
        return (error as? [String: Any])?["message"] as? String
    }
}
