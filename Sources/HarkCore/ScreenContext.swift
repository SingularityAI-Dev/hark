import Foundation

/// The names the other side has on screen while one dictation is made. Held in memory for
/// that dictation only: deliberately not Codable, so it cannot end up in a file.
public struct ScreenContext: Equatable, Sendable {
    /// Dictionary terms that are on screen now.
    public var confirmed: [String]
    /// Distinctive names that are on screen and not in the Dictionary, newest first.
    public var names: [String]

    public static let empty = ScreenContext(confirmed: [], names: [])
    public static let maximumNames = 100

    public init(confirmed: [String], names: [String]) {
        self.confirmed = confirmed
        self.names = names
    }

    /// Reads a Claude Code session out of a terminal's text. Only Claude's prose counts: a
    /// block that starts with "⏺" in the first column, up to the next line that starts in the
    /// first column. The speaker's own messages, tool calls and tool output give no names.
    /// Text without those markers gives nothing.
    public static func claudeCode(_ text: String, dictionary: [String], isWord: (String) -> Bool) -> ScreenContext {
        let (prose, code) = claudeBlocks(text)
        guard !prose.isEmpty else { return .empty }

        let confirmed = dictionary.filter { contains($0, in: prose) }
        var seen = Set(dictionary.map(LexiconSnap.spokenKey))
        let codeNames = codeNames(in: prose + "\n" + code)
        var names: [String] = []
        for token in words(in: prose).reversed() {
            guard names.count < maximumNames else { break }
            guard !codeNames.contains(token), isDistinctive(token, isWord: isWord),
                seen.insert(LexiconSnap.spokenKey(token)).inserted
            else { continue }
            names.append(token)
        }
        return ScreenContext(confirmed: confirmed, names: names)
    }

    /// How many lines start with each marker, to check that a terminal really shows them.
    public static func markerCounts(_ text: String) -> (claude: Int, speaker: Int) {
        var counts = (claude: 0, speaker: 0)
        for line in text.split(whereSeparator: \.isNewline) {
            switch line.first {
            case "⏺", "●": counts.claude += 1
            case "❯", ">": counts.speaker += 1
            default: break
            }
        }
        return counts
    }

    private enum Block { case none, prose, tool }

    private static func claudeBlocks(_ text: String) -> (prose: String, code: String) {
        var prose: [Substring] = []
        var code: [Substring] = []
        var block = Block.none
        for line in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            guard let start = line.firstIndex(where: { !$0.isWhitespace }) else { continue }
            var content = line[start...]
            if let marker = content.first, marker == "⏺" || marker == "●" {
                guard start == line.startIndex else { continue }
                content = content.dropFirst()
                block = matches(toolCall, String(content)) ? .tool : .prose
            } else if start == line.startIndex || content.first == "❯" {
                block = .none
            } else if content.first == "⎿" {
                block = .tool
            }
            switch block {
            case .none: break
            case .prose: prose.append(content)
            case .tool: code.append(content)
            }
        }
        return (prose.joined(separator: "\n"), code.joined(separator: "\n"))
    }

    // MARK: Names

    private static func regex(_ pattern: String) -> NSRegularExpression {
        try! NSRegularExpression(pattern: pattern)  // compile-time constants
    }

    /// "Bash(", "Web Search(", "server - tool (MCP)(", but not prose: "I checked HubSpot (the CRM)".
    private static let toolCall = regex(#"^\s*(?:[A-Z]\w*(?: [A-Z]\w*)?|[\w:. -]+ \(MCP\))\("#)
    /// HubSpot, FreeLLMAPI: a capital first and another after a small letter. A name that
    /// starts small (readText) is nearly always code.
    private static let innerCapital = regex(#"^[A-Z][A-Za-z]*[a-z][A-Z][A-Za-z]*$"#)
    private static let letterDigit = regex(#"^([A-Za-z]{3,})\d{1,2}$"#)
    private static let domain = regex(#"^(?:[A-Za-z0-9-]+\.)+(?:com|io|ai|dev|org|net|co|za)$"#)
    /// A capitalised name used as code: "PasteTarget.swift", "PasteTarget(", ".PasteTarget",
    /// "struct PasteTarget".
    private static let codeUse = regex(
        #"\b([A-Z]\w+)(?:\(|<|::|\.(?!(?:com|io|ai|dev|org|net|co|za)\b)\w)|(?:\w\.|\b(?:class|struct|enum|actor|protocol|extension|interface)\s+)([A-Z]\w+)"#)

    private static func matches(_ expression: NSRegularExpression, _ text: String) -> Bool {
        expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    private static func isDistinctive(_ token: String, isWord: (String) -> Bool) -> Bool {
        guard token.count >= 5 else { return false }
        if matches(innerCapital, token) || matches(domain, token) { return true }
        guard matches(letterDigit, token) else { return false }
        // "eleven4" is a name; "step3" is a label.
        let letters = token.filter(\.isLetter)
        return LexiconSnap.numberWords.contains(letters.lowercased()) || !isWord(letters)
    }

    private static func codeNames(in text: String) -> Set<String> {
        var names = Set<String>()
        for match in codeUse.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            for group in 1...2 {
                if let range = Range(match.range(at: group), in: text) { names.insert(String(text[range])) }
            }
        }
        return names
    }

    private static func words(in text: String) -> [String] {
        text.split(whereSeparator: { character in
            !(character.isLetter || character.isNumber || ".-_/@\\'’".contains(character))
        }).compactMap { piece in
            var word = piece[...]
            while let last = word.last, !last.isLetter, !last.isNumber { word = word.dropLast() }
            while let first = word.first, "'’-".contains(first) { word = word.dropFirst() }
            for ending in ["'s", "’s"] where word.hasSuffix(ending) { word = word.dropLast(2) }
            return word.isEmpty ? nil : String(word)
        }
    }

    private static func contains(_ term: String, in text: String) -> Bool {
        let pattern = #"(?<![\w])"# + NSRegularExpression.escapedPattern(for: term) + #"(?![\w])"#
        guard let expression = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return false }
        return matches(expression, text)
    }
}
