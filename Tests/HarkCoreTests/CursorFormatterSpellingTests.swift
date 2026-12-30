import AppKit
import Testing

@testable import HarkCore

/// R2 against the real spell checker the app uses, not the stub.
@MainActor
struct CursorFormatterSpellingTests {
    private func isWord(_ word: String) -> Bool {
        NSSpellChecker.shared.checkSpelling(
            of: word, startingAt: 0, language: "en", wrap: false, inSpellDocumentWithTag: 0, wordCount: nil
        ).location == NSNotFound
    }

    private func fit(_ text: String, before: String) -> String {
        CursorFormatter.format(
            text, context: CursorContext(before: before, after: "", hasSelection: false, bundleID: "com.apple.TextEdit"),
            dictionary: [], isOrdinaryWord: isWord
        ).text
    }

    @Test func negativeContractionsAreLowercasedMidSentence() {
        for word in ["Didn't", "Doesn't", "Isn't", "Couldn't", "Shouldn't", "Haven't", "Didn\u{2019}t"] {
            let lowered = word.prefix(1).lowercased() + word.dropFirst()
            #expect(fit("\(word) work.", before: "but ") == "\(lowered) work.")
        }
    }

    @Test func properNamesKeepTheirCapital() {
        #expect(fit("Johannesburg is far.", before: "and ") == "Johannesburg is far.")
        #expect(fit("We should go.", before: "and ") == "we should go.")
    }
}
