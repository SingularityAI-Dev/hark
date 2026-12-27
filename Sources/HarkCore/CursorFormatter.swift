import Foundation

/// The text beside the cursor at paste time. Held in memory for one paste only: never
/// logged, traced, stored or sent anywhere.
public struct CursorContext: Sendable, Equatable {
    /// Text before the cursor (before the selection, when there is one).
    public var before: String
    /// Text after the cursor (after the selection, when there is one).
    public var after: String
    public var hasSelection: Bool
    public var bundleID: String

    public init(before: String, after: String, hasSelection: Bool, bundleID: String) {
        self.before = before
        self.after = after
        self.hasSelection = hasSelection
        self.bundleID = bundleID
    }
}

/// Fits the dictated text to where it lands: lowercases the first word when it continues a
/// sentence, adds a leading space where one is missing, and drops a final full stop that
/// does not belong. Pure and deterministic; when the field cannot be read the caller pastes
/// the text unchanged instead of calling this.
///
/// A selection is replaced by the paste, so the rules look only at the text outside it: a
/// field whose text is all selected counts as empty.
public enum CursorFormatter {
    public enum Rule: String, Codable, Sendable {
        /// R1: the first letter is lowercased because the text continues a sentence.
        case lowercaseStart
        /// R3: one space is added before the text.
        case leadingSpace
        /// R4: the final full stop is dropped because text follows on the same line.
        case dropStopBeforeText
        /// R5: the final full stop is dropped in a chat app's empty field.
        case dropStopChat
    }

    public struct Result: Equatable, Sendable {
        public var text: String
        public var rules: [Rule]
    }

    /// How much context the rules use, in characters.
    public static let beforeLimit = 200
    public static let afterLimit = 50
    /// R5 applies to messages of at most this many sentences.
    static let chatSentenceLimit = 2

    static let chatApps: Set<String> = [
        "com.tinyspeck.slackmacgap", "net.whatsapp.WhatsApp", "desktop.WhatsApp", "com.apple.MobileSMS",
    ]
    static let terminals: Set<String> = [
        "com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "dev.warp.Warp",
        "com.mitchellh.ghostty", "net.kovidgoyal.kitty", "org.alacritty", "io.alacritty",
        "com.github.wez.wezterm", "co.zeit.hyper", "dev.commandline.waveterm", "com.raphaelamorim.rio",
    ]

    /// Terminals get the text exactly as today: their input lines are not prose.
    public static func isTerminal(_ bundleID: String) -> Bool { terminals.contains(bundleID) }

    public static func format(
        _ text: String, context: CursorContext, dictionary: [String], isOrdinaryWord: (String) -> Bool
    ) -> Result {
        guard text.contains(where: { !$0.isWhitespace }) else { return Result(text: text, rules: []) }
        let before = String(context.before.suffix(beforeLimit))
        let after = String(context.after.prefix(afterLimit))
        var output = text
        var rules: [Rule] = []

        if continuesSentence(before),
            let lowered = lowercasedStart(output, dictionary: dictionary, isOrdinaryWord: isOrdinaryWord)
        {
            output = lowered
            rules.append(.lowercaseStart)
        }
        if needsLeadingSpace(before: before, text: output) {
            output = " " + output
            rules.append(.leadingSpace)
        }
        if endsWithSingleStop(output) {
            if continuesAfter(after) {
                output.removeLast()
                rules.append(.dropStopBeforeText)
            } else if chatApps.contains(context.bundleID), isBlank(before), isBlank(after),
                sentenceCount(output) <= chatSentenceLimit
            {
                output.removeLast()
                rules.append(.dropStopChat)
            }
        }
        return Result(text: output, rules: rules)
    }

    // MARK: R1 and R2

    private static let continuingPunctuation: Set<Character> = [",", ";", ":", "-", "–", "—", "/", "&"]
    private static let closers: Set<Character> = [")", "]", "}", "\"", "'", "”", "’", "»"]
    private static let openers: Set<Character> = ["(", "[", "{", "\"", "'", "“", "‘", "«"]

    /// True when the cursor sits inside a sentence on a line that already has words: the last
    /// meaningful character is a letter, a digit or punctuation that joins clauses. Anything
    /// else (a sentence end, an empty line, a list marker, an emoji) keeps the capital, the
    /// safe side.
    static func continuesSentence(_ before: String) -> Bool {
        let line = before.split(separator: "\n", omittingEmptySubsequences: false).last.map(String.init) ?? ""
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !isListMarker(trimmed) else { return false }
        var characters = Array(trimmed)
        // Brackets and quotes: decide on the text they open after or close.
        while let last = characters.last, closers.contains(last) || openers.contains(last) {
            characters.removeLast()
            while characters.last?.isWhitespace == true { characters.removeLast() }
        }
        guard let last = characters.last else { return false }
        return last.isLetter || last.isNumber || continuingPunctuation.contains(last)
    }

    private static func isListMarker(_ line: String) -> Bool {
        line.range(of: #"^(?:[-*+•–]|\d{1,3}[.)])(?:\s+\[[ xX]\])?$"#, options: .regularExpression) != nil
    }

    /// The text with its first letter lowercased, or nil when the first word keeps its
    /// capital (I and its contractions, acronyms, inner capitals, Dictionary names, and words
    /// the spell checker accepts only with a capital).
    static func lowercasedStart(_ text: String, dictionary: [String], isOrdinaryWord: (String) -> Bool) -> String? {
        guard let start = text.firstIndex(where: { !$0.isWhitespace }), text[start].isUppercase, text[start].isLetter
        else { return nil }
        let rest = text[start...]
        for name in dictionary where !name.isEmpty && rest.hasPrefix(name) {
            let end = rest.index(rest.startIndex, offsetBy: name.count)
            if end == rest.endIndex || !(rest[end].isLetter || rest[end].isNumber) { return nil }
        }
        let core = String(rest.prefix(while: { $0.isLetter }))
        if core == "I" { return nil }
        if core.count >= 2, core.allSatisfy(\.isUppercase) { return nil }
        if core.dropFirst().contains(where: \.isUppercase) { return nil }
        // The whole word, apostrophes included ("Didn't" is checked as "didn't", not "didn").
        var word = String(rest.prefix(while: { $0.isLetter || $0 == "'" || $0 == "’" }))
        while word.last == "'" || word.last == "’" { word.removeLast() }
        guard isOrdinaryWord(word.lowercased().replacingOccurrences(of: "’", with: "'")) else { return nil }
        var output = text
        output.replaceSubrange(start...start, with: String(text[start]).lowercased())
        return output
    }

    // MARK: R3

    private static let leadingPunctuation: Set<Character> = [".", ",", ";", ":", "?", "!", ")", "]", "}", "…", "%"]
    private static let sentencePunctuation: Set<Character> = [".", ",", ";", ":", "?", "!", "…"]

    static func needsLeadingSpace(before: String, text: String) -> Bool {
        guard let last = before.last, let first = text.first else { return false }
        if first.isWhitespace || leadingPunctuation.contains(first) { return false }
        if last.isWhitespace { return false }
        if last.isLetter || last.isNumber { return true }
        if last == "\"" || last == "'" {
            // Straight quotes: closing after a non-space, opening after a space or the start.
            guard let previous = before.dropLast().last else { return false }
            return !previous.isWhitespace && !openers.contains(previous)
        }
        if openers.contains(last) { return false }
        return closers.contains(last) || sentencePunctuation.contains(last)
    }

    // MARK: R4 and R5

    /// A final "." that is not part of an ellipsis. "?" and "!" are never dropped.
    private static func endsWithSingleStop(_ text: String) -> Bool {
        text.count > 1 && text.hasSuffix(".") && !text.hasSuffix("..")
    }

    private static let continuingAfter: Set<Character> = [",", ";", ":", ".", "?", "!", ")", "]", "}", "…"]

    /// True when the text after the cursor on the same line continues the sentence: its first
    /// non-space character is a lowercase letter, a digit or punctuation that closes or joins.
    /// A capital (a new sentence, or a placeholder shown as text) or anything else keeps the stop.
    static func continuesAfter(_ after: String) -> Bool {
        let line = after.split(separator: "\n", omittingEmptySubsequences: false).first.map(String.init) ?? ""
        guard let first = line.first(where: { !$0.isWhitespace }) else { return false }
        return first.isLowercase || first.isNumber || continuingAfter.contains(first)
    }

    private static func isBlank(_ text: String) -> Bool {
        !text.contains(where: { !$0.isWhitespace })
    }

    private static let sentenceBreak = try! NSRegularExpression(pattern: #"[.?!]+["'”’)]*\s+(?=[A-Z])"#)

    /// Sentences, each ended by . ? ! followed by space and a capital, or by the end of the
    /// text. "e.g. today" and "2.5" are not sentence ends.
    static func sentenceCount(_ text: String) -> Int {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return 0 }
        return sentenceBreak.numberOfMatches(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)) + 1
    }
}
