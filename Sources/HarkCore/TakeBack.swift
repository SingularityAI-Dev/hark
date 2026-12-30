import Foundation

/// Spoken self-correction ("send it to John, I mean to Sarah"): keeps the replacement and
/// drops what it replaces together with the cue. The cue words ("no", "sorry", "actually",
/// "wait", "I mean") are ordinary speech far more often than they are corrections, so a
/// take-back fires only when the words after the cue clearly line up with words just before
/// it. With no clear match the text is left exactly as spoken.
extension TextCleaner {
    /// How far back, in words, the replaced words may start (spec F5).
    static let takeBackWindow = 8
    /// A dictation rarely holds more than a couple of take-backs; the cap bounds the work.
    private static let maxTakeBacks = 16

    static func applyTakeBacks(_ text: String) -> String {
        var result = text
        for _ in 0..<maxTakeBacks {
            let tokens = TakeBackToken.tokens(in: result)
            guard let removal = firstTakeBack(in: tokens) else { break }
            result.removeSubrange(tokens[removal.lowerBound].range.lowerBound..<tokens[removal.upperBound].range.lowerBound)
        }
        return result
    }

    /// The tokens to delete, from the first replaced word up to (not including) the first word
    /// of the replacement, for the earliest take-back in the text.
    private static func firstTakeBack(in tokens: [TakeBackToken]) -> Range<Int>? {
        var index = 0
        while index < tokens.count {
            guard let cue = Cue.parse(tokens, at: index) else {
                index += 1
                continue
            }
            if let start = replacedStart(tokens, cue: cue) { return start..<cue.end }
            index = cue.end
        }
        return nil
    }

    /// Where the words the speaker took back begin, or nil when nothing clearly matches.
    private static func replacedStart(_ tokens: [TakeBackToken], cue: Cue) -> Int? {
        let start = cue.start, replacement = cue.end
        guard start > 0, replacement < tokens.count, !tokens[replacement].key.isEmpty else { return nil }
        if !cue.isStrong {
            // A weak cue after a full stop ("I'll take two. Sorry, one more thing") starts a
            // new thought far more often than it corrects the last one.
            if tokens[start - 1].endsSentence { return nil }
            // A lone "no" or "wait" is a determiner or a verb ("no update in the site",
            // "wait until Monday") unless it is set off on both sides: "Tuesday, no, Wednesday".
            if tokens[start].key != "sorry", !(tokens[start - 1].endsClause && tokens[cue.end - 1].endsClause) {
                return nil
            }
        }
        let windowStart = max(0, start - takeBackWindow)
        // The replaced words never span a sentence break, except the one just before the cue.
        var earliest = windowStart
        for index in stride(from: start - 2, through: windowStart, by: -1) where tokens[index].endsSentence {
            earliest = index + 1
            break
        }
        guard earliest < start else { return nil }

        // The replacement repeats the words that open what it replaces: "to John, I mean to
        // Sarah", "send it to marketing, actually no, send it to the whole team". Only the
        // nearest such opening is considered.
        if let anchor = (earliest..<start).reversed().first(where: { tokens[$0].key == tokens[replacement].key }) {
            // "no reference to Alpha, no reference to Beta": the cue word also opened the
            // earlier phrase, so this is a list, not a correction.
            if anchor > 0, tokens[anchor - 1].key == tokens[start].key { return nil }
            var shared = 0
            while anchor + shared < start, replacement + shared < tokens.count,
                tokens[anchor + shared].key == tokens[replacement + shared].key
            {
                shared += 1
            }
            let replaced = anchor + shared, replacing = replacement + shared
            // The first attempt must differ from the second somewhere, or there is nothing to fix.
            guard replaced < start, replacing < tokens.count else { return nil }
            if shared >= 2 { return anchor }
            guard replaced == start - 1 else { return nil }
            return corrects(tokens, replaced: replaced, with: replacing, cue: cue, anchored: true) ? anchor : nil
        }
        // Otherwise one word straight before the cue, replaced by the first word after it.
        return corrects(tokens, replaced: start - 1, with: replacement, cue: cue, anchored: false) ? start - 1 : nil
    }

    /// True when `replacing` plausibly corrects `replaced`: the same kind of word (day for day,
    /// month for month, number for number, name for name after a strong cue) or, after a
    /// strong cue, a near spelling.
    private static func corrects(
        _ tokens: [TakeBackToken], replaced: Int, with replacing: Int, cue: Cue, anchored: Bool
    ) -> Bool {
        let old = tokens[replaced], new = tokens[replacing]
        guard old.key != new.key else { return false }
        let oldKind = WordKind.of(old.key), newKind = WordKind.of(new.key)
        if oldKind == newKind, oldKind != .other { return true }
        guard cue.isStrong else { return false }
        let oldIsName = oldKind == .other && old.isCapitalised && old.key != "i" && !isSentenceStart(tokens, replaced)
        let newIsName = newKind == .other && new.isCapitalised && new.key != "i"
        // An unanchored name must stand alone ("ask John, I mean Sarah."); "John, I mean,
        // Apple has the data" goes on to say something else.
        if oldIsName, newIsName, anchored || new.endsClause || replacing == tokens.count - 1 { return true }
        return isNearSpelling(old.key, new.key)
    }

    private static func isSentenceStart(_ tokens: [TakeBackToken], _ index: Int) -> Bool {
        index == 0 || tokens[index - 1].endsSentence
    }

    private static func isNearSpelling(_ a: String, _ b: String) -> Bool {
        guard a.count >= 4, b.count >= 4, a.first == b.first else { return false }
        return Double(editDistance(a, b)) <= 0.4 * Double(max(a.count, b.count))
    }
}

/// One whitespace-separated word of the dictation and where it sits in the text.
struct TakeBackToken {
    let range: Range<String.Index>
    /// Lowercased, outer punctuation removed, curly apostrophes straightened.
    let key: String
    let isCapitalised: Bool
    let endsSentence: Bool
    let endsClause: Bool

    /// Scans UTF-8 bytes rather than characters: a 10,000-word dictation must tokenise in a
    /// few milliseconds. Words are split on ASCII whitespace, which is all the recogniser emits.
    static func tokens(in text: String) -> [TakeBackToken] {
        let bytes = text.utf8
        var tokens: [TakeBackToken] = []
        var index = bytes.startIndex
        while index < bytes.endIndex {
            guard !isSpace(bytes[index]) else {
                index = bytes.index(after: index)
                continue
            }
            let start = index
            var word: [UInt8] = []
            while index < bytes.endIndex, !isSpace(bytes[index]) {
                word.append(bytes[index])
                index = bytes.index(after: index)
            }
            let last = word.last ?? 0
            tokens.append(
                TakeBackToken(
                    range: start..<index, key: key(word),
                    isCapitalised: text[start].isUppercase,
                    endsSentence: last == UInt8(ascii: ".") || last == UInt8(ascii: "?") || last == UInt8(ascii: "!"),
                    endsClause: [UInt8(ascii: "."), UInt8(ascii: "?"), UInt8(ascii: "!"), UInt8(ascii: ","),
                                 UInt8(ascii: ";"), UInt8(ascii: ":")].contains(last)))
        }
        return tokens
    }

    private static func isSpace(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte == 0x0A || byte == 0x09 || byte == 0x0D
    }

    /// Lowercased, ASCII punctuation trimmed from both ends (an apostrophe stays), and a curly
    /// apostrophe (U+2019) written as a straight one.
    private static func key(_ word: [UInt8]) -> String {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(word.count)
        var index = 0
        while index < word.count {
            if word[index] == 0xE2, index + 2 < word.count, word[index + 1] == 0x80, word[index + 2] == 0x99 {
                bytes.append(UInt8(ascii: "'"))
                index += 3
                continue
            }
            let byte = word[index]
            bytes.append(byte >= 0x41 && byte <= 0x5A ? byte + 0x20 : byte)
            index += 1
        }
        func trimmable(_ byte: UInt8) -> Bool {
            byte < 0x80 && byte != UInt8(ascii: "'") && !(byte >= 0x30 && byte <= 0x39) && !(byte >= 0x61 && byte <= 0x7A)
        }
        var lower = 0, upper = bytes.count
        while lower < upper, trimmable(bytes[lower]) { lower += 1 }
        while upper > lower, trimmable(bytes[upper - 1]) { upper -= 1 }
        let trimmed = String(decoding: bytes[lower..<upper], as: UTF8.self)
        return bytes.allSatisfy { $0 < 0x80 } ? trimmed : trimmed.lowercased()
    }
}

/// A run of take-back cue words, such as "oh, no, wait, sorry" or "I mean".
private struct Cue {
    let start: Int
    let end: Int
    /// "I mean", "scratch that", or two or more cue words together ("no wait", "actually
    /// no"). A single "no", "sorry", "wait" or "actually" is weak.
    let isStrong: Bool

    private static let single: Set<String> = ["no", "wait", "sorry", "actually"]
    /// Words after "no" that make it ordinary speech: "no one", "no problem".
    private static let afterNo: Set<String> = [
        "one", "body", "more", "longer", "matter", "problem", "way", "doubt", "idea", "need", "thanks", "worries",
        "less", "sooner", "chance", "time", "point",
    ]

    /// Words before "sorry" that make it an adjective, not a cue: "I'm sorry I was late",
    /// "we feel sorry", "so sorry", "say sorry".
    private static let beforeSorry: Set<String> = [
        "i'm", "im", "am", "is", "are", "was", "were", "be", "been", "being", "you're", "we're", "they're",
        "he's", "she's", "it's", "feel", "feels", "felt", "look", "looks", "looked", "seem", "seems", "seemed",
        "so", "really", "very", "too", "truly", "terribly", "deeply", "awfully", "quite", "how", "say", "said",
        "says", "saying", "not",
    ]

    static func parse(_ tokens: [TakeBackToken], at start: Int) -> Cue? {
        var index = start, words = 0, strong = false
        while index < tokens.count {
            let key = tokens[index].key
            let next = index + 1 < tokens.count ? tokens[index + 1].key : ""
            if key == "sorry", index > 0, beforeSorry.contains(tokens[index - 1].key) { break }
            if key == "oh" && index == start {
                index += 1
            } else if key == "i" && (next == "mean" || next == "meant") {
                strong = true
                words += 1
                index += 2
            } else if key == "scratch" && next == "that" {
                strong = true
                words += 1
                index += 2
            } else if single.contains(key) && !(key == "no" && afterNo.contains(next)) {
                words += 1
                index += 1
            } else {
                break
            }
        }
        // "Actually" on its own is an adverb ("on Monday, actually, the office is closed");
        // it marks a take-back only beside another cue ("actually no").
        let onlyActually = tokens[start..<index].allSatisfy { $0.key == "actually" || $0.key == "oh" }
        guard words > 0, !(words == 1 && onlyActually) else { return nil }
        return Cue(start: start, end: index, isStrong: strong || words >= 2)
    }
}

/// The kinds of word a take-back swaps like for like.
private enum WordKind {
    case weekday, month, number, other

    private static let weekdays: Set<String> = [
        "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday",
    ]
    /// "May" and "March" are left out: as verbs they are far more common than as months.
    private static let months: Set<String> = [
        "january", "february", "april", "june", "july", "august", "september", "october", "november", "december",
    ]
    private static let numberWords: Set<String> = [
        "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve",
        "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen", "twenty", "thirty",
        "forty", "fifty", "sixty", "seventy", "eighty", "ninety", "hundred", "thousand",
        "first", "second", "third", "fourth", "fifth", "sixth", "seventh", "eighth", "ninth", "tenth",
        "eleventh", "twelfth", "thirteenth", "fourteenth", "fifteenth", "sixteenth", "seventeenth",
        "eighteenth", "nineteenth", "twentieth", "thirtieth",
    ]
    private static let numberSuffixes = ["st", "nd", "rd", "th", "am", "pm"]

    static func of(_ key: String) -> WordKind {
        if weekdays.contains(key) { return .weekday }
        if months.contains(key) { return .month }
        if numberWords.contains(key) { return .number }
        guard let first = key.first, first.isNumber else { return .other }
        if key.allSatisfy({ $0.isNumber || $0 == ":" || $0 == "." }) { return .number }
        let hasSuffix = numberSuffixes.contains { key.hasSuffix($0) && key.dropLast(2).allSatisfy(\.isNumber) }
        return hasSuffix ? .number : .other
    }
}
