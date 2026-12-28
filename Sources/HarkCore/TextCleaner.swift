import Foundation

/// Rule-based transcript cleanup. Used on its own for short utterances and as the fallback
/// whenever the language model is unavailable or returns something implausible.
public enum TextCleaner {
    private static func regex(_ pattern: String) -> NSRegularExpression {
        // Patterns are compile-time constants; a failure here is a programming error.
        try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }

    private static let fillers = regex(#"(?<![\w'])(?:u+h+m*|u+m+|e+r+m*|h+m+|m+h+m+|a+h+)(?![\w'])[,.]?\s*"#)
    /// The same two to four words said twice in a row, as in "I'm going to I'm going to",
    /// also with a comma or full stop and a capital between them: "it does that, It does that".
    /// Across a full stop the second copy must go on ("deploy him. You can't deploy him until
    /// Friday"): a whole sentence said twice ("You got this. You got this.") is emphasis.
    private static let repeatedPhrases = regex(
        #"\b((?:[\w']+\s+){1,3}[\w']+)(?:,?\s+\1\b|\.\s+\1\b(?!\s*[.?!]|\s*$))"#)
    /// A word restarted with "a" in front: "takes long a long time" keeps "a long time", and
    /// "another agent an agent" keeps "an agent". "The" is left out on purpose: "walk the
    /// walk", "fight the good fight".
    private static let articleRestart = regex(
        #"\b(?:(?:another|the|this|that|my|your|our|his|her|their|some)\s+)?([\w']{2,})\s+(an?\s+\1)\b(?![\w'-])"#)
    /// An infinitive abandoned before the same subject starts again: "I was going to I wanted
    /// to ask". Only verbs that take an infinitive count; "the guy I spoke to I really like"
    /// ends a relative clause in "to" and stays. Only pronouns that change form as objects
    /// ("me", "us", "them") are used, since "to you" and "to it" are ordinary speech. A
    /// parenthetical after the pronoun ("I was hoping to I don't know, leave") is not a restart.
    private static let abandonedClause = regex(
        #"\b(i|we|they|he|she)(?:'m|'re|'s|'d)?\s+(?:(?:was|were|am|are|is|really|just|also)\s+)?(?:going|gonna|want|wanted|need|needed|trying|tried|meant|planned|hoping|hoped|about|supposed)\s+to\s+(\1)\b(?![\w'-])(?!\s+(?:don't|do\s+not|mean|guess|think|suppose)\b)"#)
    /// A question opening abandoned for another: "do you have you found it", "so can we should
    /// we wait". It must open a clause, because "what do you have you can share" is a relative
    /// clause. The second auxiliary is a modal, a form of "be", or "have" before a past
    /// participle ("what did you do you regret" stays). "I" is left out ("can I have I mean"),
    /// and so is a following "know" ("would you have you know").
    private static let abandonedQuestion = regex(
        #"(?:^|(?<=[,.;:?!]\s)|(?<=^(?:so|and|but|okay|ok|well|then|now)\s)|(?<=[,.;:?!]\s(?:so|and|but|okay|ok|well|then|now)\s))(?:do|does|did|have|has|had|are|is|was|were|can|could|will|would|should|shall)\s+(you|we|they|he|she|it)\s+(are|is|was|were|can|could|will|would|should|shall|have(?=\s+\1\s+\w+(?:ed|en|wn|ne|ght|ound|ot|ad|ade|eard|old|ent|uilt|eft|ost|et|aid|un|on)\b)|has(?=\s+\1\s+\w+(?:ed|en|wn|ne|ght|ound|ot|ad|ade|eard|old|ent|uilt|eft|ost|et|aid|un|on)\b))\s+(\1)\b(?![\w'-])(?!\s+know\b)"#)
    /// "you know" set off by commas is always filler.
    private static let youKnowAside = regex(#",\s*you know\s*,"#)
    private static let youKnow = regex(#"\byou know\b[,]?\s*"#)
    /// Words before or after "you know" that make it part of the sentence: "do you know
    /// where", "you know the answer", "if you know what I mean".
    private static let youKnowKeptAfter: Set<String> = ["do", "did", "don't", "didn't", "if", "as", "what", "how", "would", "will", "and", "that", "whether", "because"]
    private static let youKnowKeptBefore: Set<String> = [
        "what", "how", "that", "if", "where", "when", "why", "who", "whether", "the", "a", "an",
        "him", "her", "them", "it", "about", "this", "those", "these", "me", "us", "everything", "nothing",
    ]
    private static let stutters = regex(#"\b(i|the|a|an|and|to|of|in|it|is|we|you|but|so|my|for|on)(?:\s+\1\b)+"#)
    private static let spaceBeforePunctuation = regex(#"\s+([,.!?;:])"#)
    private static let repeatedCommas = regex(#",(?:\s*,)+"#)
    private static let whitespaceRuns = regex(#"[ \t]+"#)
    private static let leadingJunk = regex(#"^[\s,.;:]+"#)
    private static let sentenceStart = regex(#"(^|[.!?]\s+)([a-z])"#)
    /// A "#" the recogniser glues to a word or a punctuation mark ("#So", "the #plan", "#?").
    /// A "#" before a digit is a number sign and stays.
    private static let strayHash = regex(#"#(?=[^\d\s#])"#)

    private static func replace(_ expression: NSRegularExpression, in text: String, with template: String) -> String {
        expression.stringByReplacingMatches(
            in: text, range: NSRange(text.startIndex..., in: text), withTemplate: template)
    }

    /// `isOrdinaryWord` (the spell checker) turns on `ThinkingPauses`, which needs it to know
    /// which capitals to keep; without it no pause break is joined.
    public static func clean(
        _ raw: String, dictionary: [String] = [], isOrdinaryWord: ((String) -> Bool)? = nil
    ) -> String {
        var text = replace(strayHash, in: raw, with: "")
        // Before fillers, which take a full stop with them, and before the repeat and restart
        // rules, so "the. The red car" collapses like "the the red car".
        if let isOrdinaryWord {
            text = ThinkingPauses.join(text, dictionary: dictionary, isOrdinaryWord: isOrdinaryWord)
        }
        text = replace(fillers, in: text, with: "")
        text = replace(stutters, in: text, with: "$1")
        // Nested repeats need more than one pass; stop as soon as a pass changes nothing.
        for _ in 0..<3 {
            let collapsed = collapseRepeats(text)
            if collapsed == text { break }
            text = collapsed
        }
        text = replace(youKnowAside, in: text, with: " ")
        text = removeFillerYouKnow(text)
        text = replace(articleRestart, in: text, with: "$2")
        text = replace(abandonedClause, in: text, with: "$2")
        text = replace(abandonedQuestion, in: text, with: "$2 $3")
        text = applyTakeBacks(text)
        text = replace(whitespaceRuns, in: text, with: " ")
        text = replace(spaceBeforePunctuation, in: text, with: "$1")
        text = replace(repeatedCommas, in: text, with: ",")
        text = replace(leadingJunk, in: text, with: "")
        text = capitaliseSentenceStarts(text)
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Keeps the first copy of each repeated phrase, except a capitalised name said twice
    /// mid-sentence ("New York, New York"), which is a name, not a restart.
    private static func collapseRepeats(_ text: String) -> String {
        var result = text
        for match in repeatedPhrases.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            guard let whole = Range(match.range, in: result), let first = Range(match.range(at: 1), in: result) else { continue }
            let second = result[first.upperBound..<whole.upperBound].drop { !$0.isLetter && !$0.isNumber && $0 != "'" }
            let before = result[..<whole.lowerBound].last { !$0.isWhitespace }
            let startsSentence = before == nil || ".?!".contains(before!)
            let firstWord = result[first].prefix { !$0.isWhitespace }.lowercased()
            let isPronounI = firstWord == "i" || firstWord.hasPrefix("i'")
            if !isPronounI, result[first].first?.isUppercase == true, second.first?.isUppercase == true, !startsSentence {
                continue
            }
            result.replaceSubrange(whole, with: result[first])
        }
        return result
    }

    private static func removeFillerYouKnow(_ text: String) -> String {
        var result = text
        for match in youKnow.matches(in: result, range: NSRange(result.startIndex..., in: result)).reversed() {
            guard let range = Range(match.range, in: result) else { continue }
            let before = result[..<range.lowerBound].split(whereSeparator: { $0.isWhitespace }).last.map { $0.lowercased() }
            let after = result[range.upperBound...].split(whereSeparator: { $0.isWhitespace }).first.map {
                $0.lowercased().trimmingCharacters(in: .punctuationCharacters)
            }
            if let before, youKnowKeptAfter.contains(before) { continue }
            if let after, youKnowKeptBefore.contains(after) { continue }
            if before == nil { continue }  // "You know the..." opening a sentence is usually meant.
            result.replaceSubrange(range, with: "")
        }
        return result
    }

    private static func capitaliseSentenceStarts(_ text: String) -> String {
        var result = text
        let matches = sentenceStart.matches(in: text, range: NSRange(text.startIndex..., in: text))
        for match in matches.reversed() {
            guard let range = Range(match.range(at: 2), in: result) else { continue }
            result.replaceSubrange(range, with: result[range].uppercased())
        }
        return result
    }

    /// A word or phrase the recogniser keeps getting wrong, and what the speaker says.
    public struct Correction: Equatable {
        public let heard: String
        public let meant: String

        public init(heard: String, meant: String) {
            self.heard = heard
            self.meant = meant
        }
    }

    /// Reads one "heard = meant" pair per line and skips anything else.
    public static func corrections(from text: String) -> [Correction] {
        text.split(whereSeparator: \.isNewline).compactMap { line in
            let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { return nil }
            return Correction(heard: parts[0], meant: parts[1])
        }
    }

    /// Swaps whole words or phrases, matching without regard to case. A match that starts
    /// with a capital keeps one.
    public static func apply(_ corrections: [Correction], to text: String) -> String {
        var result = text
        for correction in corrections {
            let pattern = #"(?<![\w'])"# + NSRegularExpression.escapedPattern(for: correction.heard) + #"(?![\w'])"#
            guard let expression = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            for match in expression.matches(in: result, range: NSRange(result.startIndex..., in: result)).reversed() {
                guard let range = Range(match.range, in: result) else { continue }
                let capitalised = result[range].first?.isUppercase == true
                result.replaceSubrange(
                    range, with: capitalised ? correction.meant.prefix(1).uppercased() + correction.meant.dropFirst() : correction.meant)
            }
        }
        return result
    }

    public static func wordCount(_ text: String) -> Int {
        text.split(whereSeparator: { $0.isWhitespace }).count
    }

    /// Words that mark a take-back or a spoken formatting instruction ("one word", "capital
    /// S", "all caps", "spelled"); either can legitimately shrink a dictation a great deal.
    static let correctionCues: Set<String> = [
        "wait", "sorry", "no", "actually", "mean", "scratch", "rather", "correction",
        "word", "capital", "caps", "lowercase", "uppercase", "spelled", "spelt", "hyphenated",
    ]

    private static func takesSomethingBack(_ text: String) -> Bool {
        vocabulary(text).contains { correctionCues.contains($0) }
    }

    private static let wholeFiller = regex(#"^#?(?:u+h+m*|u+m+|e+r+m*|h+m+|m+h+m+|a+h+m*)$"#)

    /// A single word that is only hesitation ("um", "#ah", "hmm") or the filler "like".
    static func isFiller(_ word: String) -> Bool {
        let word = word.trimmingCharacters(in: .punctuationCharacters.subtracting(["#"]))
        if word.lowercased() == "like" { return true }
        return wholeFiller.firstMatch(in: word, range: NSRange(word.startIndex..., in: word)) != nil
    }

    /// The speaker's words, plus every run of two or three of them joined up, so "single
    /// source, one word" written as "singlesource" still counts as the speaker's own.
    static func spokenWords(_ text: String) -> Set<String> {
        let words = vocabulary(text)
        var spoken = Set(words)
        for (index, word) in words.enumerated() {
            if index + 1 < words.count { spoken.insert(word + words[index + 1]) }
            if index + 2 < words.count { spoken.insert(word + words[index + 1] + words[index + 2]) }
        }
        return spoken
    }

    static func vocabulary(_ text: String) -> [String] {
        text.lowercased()
            .split(whereSeparator: { !($0.isLetter || $0.isNumber || $0 == "'") })
            .map(String.init)
    }

    /// Guards against the language model answering the dictation, summarising it away or
    /// padding it. Cleanup removes words and rarely adds any, so the result must be about
    /// the same length or shorter and built almost entirely from the speaker's own words.
    /// The model also repairs misheard words, so up to about a third of the words may be new.
    public static func isPlausibleRefinement(original: String, refined: String) -> Bool {
        plausibilityFailure(original: original, refined: refined) == nil
    }

    /// Why a refinement fails the plausibility guard, or nil when it passes. The reasons are
    /// fixed strings so they can be counted in traces: "empty", "too short", "too long",
    /// "too few spoken words".
    public static func plausibilityFailure(original: String, refined: String) -> String? {
        let before = wordCount(original)
        let after = wordCount(refined)
        guard after > 0 else { return "empty" }
        // Taking things back ("wait, sorry, it's the other one") can legitimately shrink a
        // dictation to a fraction of its length; without that, a big shrink is a summary.
        let shrinkLimit = takesSomethingBack(original) ? 0.15 : 0.35
        guard Double(after) >= Double(before) * shrinkLimit else { return "too short" }
        guard after <= before + max(3, before / 4) else { return "too long" }

        let spoken = spokenWords(original)
        let written = vocabulary(refined)
        guard !written.isEmpty else { return "empty" }
        let kept = written.filter { spoken.contains($0) }.count
        return Double(kept) / Double(written.count) >= 0.65 ? nil : "too few spoken words"
    }
}
