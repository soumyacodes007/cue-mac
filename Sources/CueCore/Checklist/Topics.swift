import Foundation

/// One talking point per non-empty line; bullets, numbers and [ ] boxes are dropped.
public enum ChecklistParser {
    private static let marker = try! NSRegularExpression(pattern: #"^\s*(?:[-*+•–—]\s*)?(?:\[[ xX]?\]\s*)?(?:\d+[.)]\s*)?"#)

    public static func parse(_ text: String) -> [String] {
        var items: [String] = []
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        for raw in normalized.components(separatedBy: "\n") {
            var line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            let ns = line as NSString
            if let match = marker.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)), match.range.length > 0 {
                line = ns.replacingCharacters(in: match.range, with: "").trimmingCharacters(in: .whitespaces)
            }
            if !line.isEmpty { items.append(line) }
        }
        return items
    }
}

/// The offline way to tell whether speech covered a talking point: enough of the point's key words
/// (stemmed, so "recordings" meets "recording") must have been said.
public enum TopicMatcher {
    /// Words that describe presenting rather than the topic itself.
    private static let presentingWords: Set<String> = [
        "show", "demo", "demonstrate", "talk", "explain", "mention", "cover", "introduce", "present",
        "walk", "go", "use", "try", "make", "see", "look", "why", "when", "where", "thing", "part",
        "quick", "quickly", "briefly", "first", "next", "finally", "last", "also", "new", "way", "through",
        "discuss", "describe", "review", "recap", "overview", "intro", "outro", "point", "slide",
    ]

    public static func keywords(_ item: String) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for word in Words.split(item) {
            if Words.isStopword(word) || presentingWords.contains(word) { continue }
            let stem = Stemmer.stem(word)
            if stem.count < 2 || presentingWords.contains(stem) { continue }
            if seen.insert(stem).inserted { result.append(stem) }
        }
        return result
    }

    /// How many key words must be heard: all of one or two, about half of more, never over four.
    public static func needed(_ keywordCount: Int) -> Int {
        keywordCount <= 2 ? keywordCount : min(max((keywordCount + 1) / 2, 2), 4)
    }

    public static func hits(_ keywords: [String], _ heardStems: [String]) -> Int {
        keywords.filter { keyword in heardStems.contains { $0 == keyword || Words.similar(keyword, $0) } }.count
    }

    public static func covers(_ keywords: [String], _ heardStems: [String]) -> Bool {
        !keywords.isEmpty && hits(keywords, heardStems) >= needed(keywords.count)
    }
}
