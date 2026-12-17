import CueCore
import Foundation
import FoundationModels

/// The checklist judge on Apple Intelligence's on-device model: paraphrases count, nothing leaves the Mac.
final class AppleJudge: TopicJudge, @unchecked Sendable {
    /// Nil when ready; otherwise why it can't run, in words for the user.
    static var unavailableReason: String? {
        switch SystemLanguageModel.default.availability {
        case .available:
            return nil
        case .unavailable(.appleIntelligenceNotEnabled):
            return "Turn on Apple Intelligence in System Settings so Cue can judge paraphrases on this Mac. Key words still work."
        case .unavailable(.modelNotReady):
            return "Apple Intelligence is still downloading its model. Key words work meanwhile."
        case .unavailable(.deviceNotEligible):
            return "This Mac can't run Apple Intelligence. Key words still work, or use a local model server."
        case .unavailable:
            return "Apple Intelligence isn't available right now. Key words still work."
        }
    }

    func prewarm() {
        LanguageModelSession(instructions: TopicQuestion.instructions).prewarm()
    }

    func covers(_ question: TopicQuestion) async throws -> Bool? {
        // A fresh session per question keeps each verdict independent and the context small.
        let session = LanguageModelSession(instructions: TopicQuestion.instructions)
        let response = try await session.respond(to: question.prompt, generating: Verdict.self,
                                                 options: GenerationOptions(sampling: .greedy))
        return response.content.covered
    }
}

@Generable
struct Verdict {
    @Guide(description: "In a few words, what the speaker is talking about right now.")
    var speakerIsOn: String

    @Guide(description: "True if the current point is covered, introduced, finished, or the speaker has moved on to the next point.")
    var covered: Bool
}
