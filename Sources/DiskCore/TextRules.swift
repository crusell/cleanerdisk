import Foundation

/// The text rules for what users read (PLAN, top): no em dashes, no double spaces, UK spelling.
public enum TextRules {
    /// US spellings to catch, matched as the start of a word.
    static let usSpellings = [
        "color", "license", "licensed", "notarized", "notarization", "organiz", "recogniz", "analyz", "center",
        "behavior", "favorite", "gray", "canceled", "canceling", "customiz", "optimiz", "minimiz", "maximiz",
        "realiz", "authoriz", "synchroniz", "summariz", "prioritiz", "catalog", "dialog box", "fulfill",
    ]

    /// What is wrong with a text; empty when it follows the rules.
    public static func problems(_ text: String) -> [String] {
        var found: [String] = []
        if text.contains("\u{2014}") { found.append("em dash") }
        if text.contains(" \u{2013} ") { found.append("en dash used as a dash") }
        if text.contains("  ") { found.append("double space") }
        let lower = text.lowercased()
        for word in usSpellings where lower.firstMatch(of: try! Regex("\\b" + word)) != nil {
            found.append("US spelling: \(word)")
        }
        return found
    }
}
