import Foundation

/// Turns a sound-alike of a known name into that name ("hub, spot" into "HubSpot"). Pure:
/// the same text, terms and screen always give the same result.
public enum LexiconSnap {
    public struct Result: Equatable {
        public var text: String
        /// Replacements made because of the Dictionary alone.
        public var fromDictionary = 0
        /// Replacements that needed what is on screen.
        public var fromScreen = 0
    }

    /// Shortest key that may match by sound, and shortest for the looser cases: two letters
    /// off, or a phrase made only of ordinary words ("line are" must not become "Linear").
    private static let minimumKey = 5
    private static let minimumLooseKey = 7

    private struct Term {
        let name: String
        let key: [UInt8]
        let isDictionary: Bool
        let isOnScreen: Bool
        let maximumWords: Int
    }

    private struct Token {
        let range: Range<String.Index>
        let word: String
        let key: [UInt8]
        let isNumber: Bool
        let isPossessive: Bool
        /// False for addresses and paths.
        let isPlain: Bool
        let joinsPrevious: Bool
        let joinsNext: Bool
        let hasComma: Bool
    }

    private struct Candidate {
        let first: Int
        let count: Int
        let distance: Int
        let term: Int
        let plural: Bool
    }

    /// `isWord` says whether a single word is ordinary vocabulary. An ordinary word is never
    /// replaced because it sounds like a name ("clause" and Claude).
    public static func snap(
        _ text: String, dictionary: [String], screen: ScreenContext = .empty, isWord: (String) -> Bool
    ) -> Result {
        let terms = terms(dictionary: dictionary, screen: screen)
        guard !terms.isEmpty else { return Result(text: text) }
        let tokens = tokens(in: text)

        var candidates: [Candidate] = []
        for first in tokens.indices {
            var key: [UInt8] = []
            for count in 1...4 {
                let last = first + count - 1
                guard last < tokens.count, tokens[last].isPlain else { break }
                if count > 1 {
                    let before = tokens[last - 1]
                    guard before.joinsNext, !before.isPossessive, tokens[last].joinsPrevious else { break }
                }
                key += tokens[last].key
                guard !key.isEmpty else { continue }
                let window = tokens[first...last]
                for (index, term) in terms.enumerated() where count <= term.maximumWords {
                    guard let match = match(key, term, window: window, isWord: isWord) else { continue }
                    candidates.append(Candidate(
                        first: first, count: count, distance: match.distance, term: index, plural: match.plural))
                }
            }
        }

        // The closest match wins, then the shortest, so a neighbour is never absorbed.
        candidates.sort { ($0.distance, $0.count, $0.first, $0.term) < ($1.distance, $1.count, $1.first, $1.term) }
        var taken = Set<Int>()
        var chosen: [Candidate] = []
        for candidate in candidates {
            let span = candidate.first..<(candidate.first + candidate.count)
            guard taken.isDisjoint(with: span) else { continue }
            taken.formUnion(span)
            chosen.append(candidate)
        }

        var result = Result(text: text)
        for candidate in chosen.sorted(by: { $0.first > $1.first }) {
            let term = terms[candidate.term]
            let range = tokens[candidate.first].range.lowerBound
                ..< tokens[candidate.first + candidate.count - 1].range.upperBound
            let replacement = term.name + (candidate.plural ? "s" : "")
            guard text[range] != replacement else { continue }
            result.text.replaceSubrange(range, with: replacement)
            if term.isDictionary, candidate.distance < 2 { result.fromDictionary += 1 } else { result.fromScreen += 1 }
        }
        return result
    }

    private static func match(
        _ key: [UInt8], _ term: Term, window: ArraySlice<Token>, isWord: (String) -> Bool
    ) -> (distance: Int, plural: Bool)? {
        let allNumbers = window.allSatisfy(\.isNumber)
        // "steps 11, 4 and 9" is a list, and a screen name is never built from numbers alone.
        if allNumbers, !term.isDictionary || window.dropLast().contains(where: \.hasComma) { return nil }

        if key == term.key {
            if window.count > 1, key.count < minimumKey { return nil }
            if !term.isDictionary, window.count == 1, let word = window.first?.word, word != term.name, isWord(word) {
                return nil
            }
            return (0, false)
        }

        guard !allNumbers, term.key.count >= minimumKey, key.first == term.key.first,
            abs(key.count - term.key.count) <= 2
        else { return nil }
        let allowed = term.isDictionary && term.isOnScreen && term.key.count >= minimumLooseKey ? 2 : 1
        let distance = editDistance(key, term.key)
        guard distance <= allowed else { return nil }
        if window.allSatisfy({ $0.isNumber || isWord($0.word) }) {
            guard window.count > 1, term.key.count >= minimumLooseKey else { return nil }
            // "11 tabs" is as close to "11 labs" as "11 laps" is. Only the screen can tell.
            if !term.isOnScreen, window.contains(where: \.isNumber) { return nil }
        }
        return (distance, distance == 1 && key == term.key + [UInt8(ascii: "s")])
    }

    private static func terms(dictionary: [String], screen: ScreenContext) -> [Term] {
        var seen = Set<[UInt8]>()
        let confirmed = Set(screen.confirmed)
        let all = dictionary.map { ($0, true) } + screen.names.map { ($0, false) }
        return all.compactMap { name, isDictionary in
            let key = Array(spokenKey(name).utf8)
            guard !key.isEmpty, seen.insert(key).inserted else { return nil }
            return Term(
                name: name, key: key, isDictionary: isDictionary,
                isOnScreen: !isDictionary || confirmed.contains(name),
                // "11 labs dot io" is four words.
                maximumWords: name.contains(".") ? 4 : 3)
        }
    }

    // MARK: Words

    private static func tokens(in text: String) -> [Token] {
        var tokens: [Token] = []
        var index = text.startIndex
        var newlineBefore = false
        while index < text.endIndex {
            if text[index].isWhitespace {
                if text[index].isNewline { newlineBefore = true }
                index = text.index(after: index)
                continue
            }
            let start = index
            while index < text.endIndex, !text[index].isWhitespace { index = text.index(after: index) }
            let whole = text[start..<index]
            guard let firstLetter = whole.firstIndex(where: isWordCharacter),
                let lastLetter = whole.lastIndex(where: isWordCharacter)
            else {
                // Punctuation on its own ends a phrase.
                newlineBefore = true
                continue
            }
            var core = firstLetter..<whole.index(after: lastLetter)
            var isPossessive = false
            for ending in ["'s", "’s"] where whole[core].lowercased().hasSuffix(ending) && whole[core].count > 2 {
                core = core.lowerBound..<whole.index(core.upperBound, offsetBy: -2)
                isPossessive = true
            }
            let word = String(whole[core])
            let trailing = whole[whole.index(after: lastLetter)...]
            tokens.append(Token(
                range: core, word: word, key: Array(spokenKey(word).utf8),
                isNumber: word.allSatisfy(\.isNumber), isPossessive: isPossessive,
                isPlain: !word.contains(where: { "/\\@_=".contains($0) }),
                joinsPrevious: !newlineBefore && core.lowerBound == whole.startIndex,
                joinsNext: trailing.isEmpty || trailing == ",", hasComma: trailing == ","))
            newlineBefore = false
        }
        return tokens
    }

    private static func isWordCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber
    }

    // MARK: Spoken key

    private static let small = [
        "zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven",
        "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen",
    ]
    private static let tens = ["", "", "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety"]
    static let numberWords = Set(small + tens.dropFirst(2))

    /// How a term sounds, so that "11 labs" and "ElevenLabs" compare equal: lowercase,
    /// numbers as words, "." inside a name as "dot", everything else dropped.
    static func spokenKey(_ text: String) -> String {
        let characters = Array(text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil))
        var key = ""
        var index = 0
        while index < characters.count {
            let character = characters[index]
            if character.isASCII, character.isNumber {
                var end = index
                while end < characters.count, characters[end].isASCII, characters[end].isNumber { end += 1 }
                key += spoken(characters[index..<end].compactMap(\.wholeNumberValue))
                index = end
                continue
            }
            if character.isLetter {
                key.append(character)
            } else if character == "&" {
                key += "and"
            } else if character == ".", index > 0, index + 1 < characters.count,
                isWordCharacter(characters[index - 1]), isWordCharacter(characters[index + 1])
            {
                key += characters[index - 1].isNumber && characters[index + 1].isNumber ? "point" : "dot"
            }
            index += 1
        }
        return key
    }

    private static func spoken(_ digits: [Int]) -> String {
        guard digits.count == 2, digits[0] > 0 else { return digits.map { small[$0] }.joined() }
        let value = digits[0] * 10 + digits[1]
        if value < 20 { return small[value] }
        return tens[digits[0]] + (digits[1] > 0 ? small[digits[1]] : "")
    }
}
