/// English number names, so "42" in a script matches a spoken "forty two".
public enum Numbers {
    private static let ones = [
        "zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten",
        "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen",
    ]
    private static let tens = ["", "", "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety"]
    private static let scales: [(value: Int, name: String)] = [
        (1_000_000_000, "billion"), (1_000_000, "million"), (1_000, "thousand"),
    ]

    /// "2026" → "two thousand twenty six".
    public static func spell(_ n: Int) -> String {
        if n < 0 { return "minus " + spell(-n) }
        if n < 20 { return ones[n] }
        if n < 100 { return n % 10 == 0 ? tens[n / 10] : tens[n / 10] + " " + ones[n % 10] }
        if n < 1000 {
            let rest = n % 100
            return ones[n / 100] + " hundred" + (rest == 0 ? "" : " " + spell(rest))
        }
        for (value, name) in scales where n >= value {
            let rest = n % value
            return spell(n / value) + " " + name + (rest == 0 ? "" : " " + spell(rest))
        }
        return String(n)
    }

    /// "1999" → "nineteen ninety nine", "2026" → "twenty twenty six"; nil when not year-like.
    public static func yearStyle(_ n: Int) -> String? {
        guard (1100...2099).contains(n) else { return nil }
        let high = n / 100, low = n % 100
        if low == 0 { return spell(high) + " hundred" }
        return spell(high) + " " + (low < 10 ? "oh " + spell(low) : spell(low))
    }

    /// "3rd" → "third", "21st" → "twenty first"; nil when the key is not an ordinal.
    public static func ordinal(_ key: String) -> String? {
        guard key.count >= 3 else { return nil }
        let suffix = String(key.suffix(2))
        guard ["st", "nd", "rd", "th"].contains(suffix) else { return nil }
        let digits = String(key.dropLast(2))
        guard !digits.isEmpty, digits.count <= 9, digits.allSatisfy(\.isASCIIDigit), let n = Int(digits) else { return nil }

        let spelled = spell(n)
        if let space = spelled.lastIndex(of: " ") {
            return String(spelled[...space]) + ordinalOf(String(spelled[spelled.index(after: space)...]))
        }
        return ordinalOf(spelled)
    }

    private static func ordinalOf(_ word: String) -> String {
        switch word {
        case "one": return "first"
        case "two": return "second"
        case "three": return "third"
        case "five": return "fifth"
        case "eight": return "eighth"
        case "nine": return "ninth"
        case "twelve": return "twelfth"
        default: return word.hasSuffix("y") ? String(word.dropLast()) + "ieth" : word + "th"
        }
    }
}
