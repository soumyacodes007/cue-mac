import Foundation

/// Reads a script from .txt or .md into plain text. (Word documents are read by the app, which has
/// the system's .docx reader.)
public enum ScriptImporter {
    public static let textExtensions = ["txt", "text", "md", "markdown"]

    public static func read(_ url: URL) throws -> String {
        let data = try Data(contentsOf: url)
        let text = String(decoding: data, as: UTF8.self)
        switch url.pathExtension.lowercased() {
        case "md", "markdown": return fromMarkdown(text)
        default: return clean(text)
        }
    }

    private static func regex(_ pattern: String, _ options: NSRegularExpression.Options = []) -> NSRegularExpression {
        try! NSRegularExpression(pattern: pattern, options: options)
    }

    private static let frontMatter = regex(#"\A---\n.*?\n---\n"#, .dotMatchesLineSeparators)
    private static let codeBlock = regex("```.*?```", .dotMatchesLineSeparators)
    private static let comment = regex("<!--.*?-->", .dotMatchesLineSeparators)
    private static let image = regex(#"!\[[^\]]*\]\([^)]*\)"#)
    private static let link = regex(#"\[([^\]]+)\]\([^)]*\)"#)
    // [ \t] rather than \s throughout: \s would also eat the line breaks between paragraphs.
    private static let lineMarker = regex(#"^[ \t]{0,3}(#{1,6}[ \t]+|>[ \t]?|[-*+][ \t]+(\[[ xX]\][ \t]+)?|\d+[.)][ \t]+)"#, .anchorsMatchLines)
    private static let rule = regex(#"^[ \t]*([-*_][ \t]*){3,}$"#, .anchorsMatchLines)
    private static let emphasis = regex(#"(\*\*|__|~~|`)"#)
    private static let italic = regex(#"(?<![\w*])[*_](?=\S)(.+?)(?<=\S)[*_](?![\w*])"#)
    private static let html = regex(#"</?[a-zA-Z][^>]*>"#)
    private static let manyBreaks = regex(#"\n{3,}"#)
    private static let trailingSpace = regex(#"[ \t]+\n"#)

    private static func replace(_ re: NSRegularExpression, _ text: String, _ template: String) -> String {
        re.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length), withTemplate: template)
    }

    /// Markdown as it would be read aloud: no markers, links as their text, no code blocks.
    public static func fromMarkdown(_ markdown: String) -> String {
        var text = unixBreaks(markdown)
        text = replace(frontMatter, text, "")
        text = replace(codeBlock, text, "")
        text = replace(comment, text, "")
        text = replace(image, text, "")
        text = replace(link, text, "$1")
        text = replace(rule, text, "")
        text = replace(lineMarker, text, "")
        text = replace(emphasis, text, "")
        text = replace(italic, text, "$1")
        text = replace(html, text, "")
        return clean(text)
    }

    /// Unix line breaks, no trailing spaces, at most one blank line in a row.
    public static func clean(_ text: String) -> String {
        var t = unixBreaks(text).replacingOccurrences(of: "\u{00A0}", with: " ")
        t = replace(trailingSpace, t, "\n")
        t = replace(manyBreaks, t, "\n\n")
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func unixBreaks(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }

    /// Words and a rough reading time for the editor footer.
    public static func summary(words: Int, wordsPerMinute: Double = 140) -> String {
        if words == 0 { return "" }
        let minutes = Double(words) / wordsPerMinute
        let time = minutes < 1 ? "under a minute" : "about \(Int(minutes.rounded())) min"
        return "\(words) word\(words == 1 ? "" : "s") · \(time)"
    }
}
