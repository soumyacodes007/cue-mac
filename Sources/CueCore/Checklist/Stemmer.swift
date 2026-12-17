/// A small English stemmer: enough that "recordings", "recorded" and "recording" meet at "record",
/// and "hide" / "hiding" meet at "hid". Not linguistically exact; only used to compare words.
public enum Stemmer {
    private static let irregular: [String: String] = [
        "children": "child", "people": "person", "men": "man", "women": "woman",
        "mice": "mouse", "feet": "foot", "teeth": "tooth", "data": "datum",
        "went": "go", "gone": "go", "made": "mak", "built": "build", "shown": "show",
        "better": "good", "best": "good", "ran": "run", "wrote": "writ", "written": "writ",
    ]

    public static func stem(_ word: String) -> String {
        if word.count <= 3 { return word }
        if let known = irregular[word] { return known }

        var w = word
        var stripped = false
        func drop(_ n: Int) -> String { String(w.dropLast(n)) }

        if w.hasSuffix("ies") && w.count > 4 { w = drop(3) + "y" }
        else if w.hasSuffix("sses") { w = drop(2) }
        else if endsWithAny(w, ["ches", "shes", "xes", "zes"]) && w.count > 4 { w = drop(2) }
        else if w.hasSuffix("s") && !endsWithAny(w, ["ss", "us", "is"]) && w.count > 3 { w = drop(1) }

        if w.hasSuffix("ingly") && w.count > 7 { w = drop(5); stripped = true }
        else if w.hasSuffix("ing") && w.count > 5 { w = drop(3); stripped = true }
        else if w.hasSuffix("ied") && w.count > 4 { w = drop(3) + "y" }
        else if w.hasSuffix("ed") && w.count > 4 { w = drop(2); stripped = true }
        else if w.hasSuffix("ly") && w.count > 5 { w = drop(2) }
        else if w.hasSuffix("ment") && w.count > 7 { w = drop(4) }
        else if w.hasSuffix("ness") && w.count > 7 { w = drop(4) }

        // "stopp" → "stop", but "fall" and "pass" keep their doubles.
        let chars = Array(w)
        if stripped, chars.count > 2, let last = chars.last, last == chars[chars.count - 2],
           !"lsz".contains(last), !"aeiou".contains(last) {
            w = drop(1)
        }

        if w.hasSuffix("y") && w.count > 3 { w = drop(1) + "i" }
        if w.hasSuffix("e") && w.count > 3 { w = drop(1) }
        return w
    }

    private static func endsWithAny(_ w: String, _ endings: [String]) -> Bool {
        endings.contains { w.hasSuffix($0) }
    }
}
