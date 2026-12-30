import Foundation

/// Joins sentences that the recogniser broke at a thinking pause. Apple's analyser ends a
/// sentence at any pause of about a second, so "I want to buy the... red car" arrives as
/// "I want to buy the. Red car." This removes the mark and lowercases the next word, but only
/// after a word that practically never ends a sentence (articles, possessives, a few
/// conjunctions). Pause timing does not help: a thinking pause and a real ending give the same
/// gap and the same result boundary, so a word that can end a sentence ("to", "it", "is") is
/// left alone, and a missed false break is preferred to two real sentences joined.
public enum ThinkingPauses {
    /// Words after which a full stop or question mark is a pause, not an ending.
    static let neverEnding: Set<String> = [
        "a", "an", "the", "my", "your", "our", "their", "and", "but", "because", "if", "or",
    ]
    /// "What if?" and "only if" end sentences.
    private static let endsAfter: [String: Set<String>] = ["if": ["what", "only", "even", "as"]]
    /// "Are you coming or?" ends one; "or" is joined only across a full stop.
    private static let fullStopOnly: Set<String> = ["or"]
    /// "Oh my." is an exclamation.
    private static let exclamations: [String: Set<String>] = ["my": ["oh"]]
    private static let articles: Set<String> = ["a", "an", "the", "my", "your", "our", "their"]
    /// After an article, a word that cannot follow one starts a new phrase: the speaker
    /// abandoned "We need to have a." and began again with "We call it a hub."
    private static let restartAfterArticle: Set<String> = [
        "a", "an", "the", "my", "your", "our", "their", "her", "his", "its", "i", "i'm", "i'll", "i've",
        "i'd", "we", "you", "he", "she", "they", "it", "it's", "this", "that", "these", "those", "here",
        "there", "what", "where", "when", "who", "why", "how", "which", "and", "but", "or", "so", "of",
        "to", "in", "on", "at", "for", "with", "from", "through", "by", "as", "if", "because", "is", "are",
        "was", "were", "do", "does", "did", "can", "will", "would", "should", "could", "yes", "yeah",
        "no", "okay", "ok", "oh", "well", "sorry",
    ]
    /// After a conjunction, a reply word or another conjunction starts a new sentence.
    private static let restartAfterConjunction: Set<String> = [
        "and", "but", "or", "so", "yes", "yeah", "yep", "no", "nope", "okay", "ok", "oh", "well", "sorry",
        "right", "sure",
    ]
    private static let fillerWords = try! NSRegularExpression(pattern: "^" + filler + "$")

    private static let filler = #"(?:u+h+m*|u+m+|e+r+m*|h+m+|m+h+m+|a+h+)"#
    private static let pattern = try! NSRegularExpression(
        pattern: #"(?<![\w'.])([a-z]+)((?:,?\s+"# + filler + #")*)(\.\.\.|…|[.?])(\s+)(?=[\p{L}\d])"#)

    public static func join(_ text: String, dictionary: [String], isOrdinaryWord: (String) -> Bool) -> String {
        let source = text as NSString
        var output = ""
        var cursor = 0
        for match in pattern.matches(in: text, range: NSRange(location: 0, length: source.length)) {
            let word = source.substring(with: match.range(at: 1))
            guard neverEnding.contains(word) else { continue }
            let mark = source.substring(with: match.range(at: 3))
            let restStart = match.range.location + match.range.length
            // Only the nearby text is copied, so long dictations stay linear.
            let rest = source.substring(with: NSRange(location: restStart, length: min(60, source.length - restStart)))
            let next = String(rest.prefix(while: { $0.isLetter || $0 == "'" || $0 == "’" }))
                .lowercased().replacingOccurrences(of: "’", with: "'")
            guard shouldJoin(word: word, mark: mark, next: next, before: source.substring(
                with: NSRange(location: max(0, match.range.location - 40), length: min(40, match.range.location))))
            else { continue }
            output += source.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            output += word + source.substring(with: match.range(at: 2)) + " "
            let lowered = CursorFormatter.lowercasedStart(rest, dictionary: dictionary, isOrdinaryWord: isOrdinaryWord)
            let first = (lowered ?? rest).prefix(1)
            output += first
            cursor = restStart + (first as Substring).utf16.count
        }
        return output + source.substring(from: cursor)
    }

    private static func shouldJoin(word: String, mark: String, next: String, before: String) -> Bool {
        guard neverEnding.contains(word) else { return false }
        if fullStopOnly.contains(word), mark == "?" { return false }
        if fillerWords.firstMatch(in: next, range: NSRange(location: 0, length: (next as NSString).length)) != nil {
            return false
        }
        // The same word again ("the. The red car") is a repeat, joined so the repeat rule drops it.
        let restarts = articles.contains(word) ? restartAfterArticle : restartAfterConjunction
        if next != word, restarts.contains(next) { return false }
        // The word must not open its sentence: "And?" and "Because." are whole replies.
        let previous = before.reversed().drop(while: { $0.isWhitespace })
        guard let last = previous.first, last.isLetter || last.isNumber || last == "," else { return false }
        let previousWord = String(
            previous.drop(while: { !$0.isLetter }).prefix(while: { $0.isLetter }).reversed()
        ).lowercased()
        if endsAfter[word]?.contains(previousWord) == true { return false }
        if exclamations[word]?.contains(previousWord) == true { return false }
        return true
    }
}
