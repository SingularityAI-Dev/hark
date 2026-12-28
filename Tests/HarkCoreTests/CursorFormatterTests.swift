import Foundation
import Testing

@testable import HarkCore

/// A stand-in spell checker: lowercase forms it knows. Real names, brand names and unknown
/// words are absent, so they keep their capital.
private let ordinary: Set<String> = [
    "we", "should", "go", "the", "meeting", "is", "at", "three", "and", "then", "lunch", "mark", "will",
    "may", "grace", "it", "works", "send", "that", "please", "today", "yes", "sounds", "good", "thanks",
    "see", "you", "later", "buy", "milk", "but", "not", "now", "so", "maybe", "also", "a", "new", "one",
    "didn't", "doesn't", "isn't", "couldn't", "shouldn't", "haven't", "work", "next", "thing", "done",
]
private func isWord(_ word: String) -> Bool { ordinary.contains(word) }

private let dictionary = ["Hark", "HubSpot", "Wispr Flow", "Grace"]

private func format(
    _ text: String, before: String = "", after: String = "", selected: Bool = false,
    app: String = "com.apple.TextEdit"
) -> CursorFormatter.Result {
    CursorFormatter.format(
        text, context: CursorContext(before: before, after: after, hasSelection: selected, bundleID: app),
        dictionary: dictionary, isOrdinaryWord: isWord)
}

private func text(
    _ text: String, before: String = "", after: String = "", selected: Bool = false,
    app: String = "com.apple.TextEdit"
) -> String {
    format(text, before: before, after: after, selected: selected, app: app).text
}

struct CursorFormatterTests {
    // MARK: R1 lowercase when continuing a sentence

    @Test func continuingSentenceLowercasesFirstLetter() {
        #expect(text("We should go.", before: "I think ") == "we should go.")
        #expect(text("Then lunch.", before: "The meeting is at three, ") == "then lunch.")
        #expect(text("So maybe not.", before: "Note: ") == "so maybe not.")
    }

    @Test func sentenceStartKeepsCapital() {
        #expect(text("We should go.", before: "") == "We should go.")
        #expect(text("We should go.", before: "It works. ") == "We should go.")
        #expect(text("We should go.", before: "Really? ") == "We should go.")
        #expect(text("We should go.", before: "Yes! ") == "We should go.")
        #expect(text("We should go.", before: "Wait...") == " We should go.")
        #expect(text("We should go.", before: "He said \"stop.\" ") == "We should go.")
        #expect(text("We should go.", before: "First line\n") == "We should go.")
        #expect(text("We should go.", before: "First line\n   ") == "We should go.")
    }

    @Test func listMarkersAreSentenceStarts() {
        #expect(text("Buy milk.", before: "- ") == "Buy milk.")
        #expect(text("Buy milk.", before: "Shopping\n* ") == "Buy milk.")
        #expect(text("Buy milk.", before: "• ") == "Buy milk.")
        #expect(text("Buy milk.", before: "2. ") == "Buy milk.")
        #expect(text("Buy milk.", before: "Things\n3) ") == "Buy milk.")
    }

    @Test func emojiOrSymbolBeforeKeepsCapital() {
        #expect(text("Thanks.", before: "Done 🎉 ") == "Thanks.")
    }

    // MARK: R2 words that keep their capital

    @Test func pronounIAndContractionsKeepCapital() {
        #expect(text("I will send it.", before: "Yes, ") == "I will send it.")
        #expect(text("I'm not sure.", before: "Honestly ") == "I'm not sure.")
        #expect(text("I’ll see.", before: "Maybe ") == "I’ll see.")
    }

    @Test func acronymsInnerCapitalsAndDictionaryNamesKeepCapital() {
        #expect(text("NASA works.", before: "and ") == "NASA works.")
        #expect(text("HubSpot is open.", before: "and ") == "HubSpot is open.")
        #expect(text("Hark works.", before: "and ") == "Hark works.")
        #expect(text("Wispr Flow works.", before: "and ") == "Wispr Flow works.")
        #expect(text("Grace will go.", before: "and ") == "Grace will go.")
    }

    @Test func wordsUnknownInLowercaseKeepCapital() {
        // Proper nouns the spell checker does not accept in lowercase.
        #expect(text("Rainier will go.", before: "and ") == "Rainier will go.")
        #expect(text("Johannesburg is good.", before: "and ") == "Johannesburg is good.")
    }

    @Test func nameThatIsAlsoAnOrdinaryWordIsLowercasedUnlessInDictionary() {
        // Known ambiguity: Mark, Will, May are ordinary words too. Without a Dictionary entry
        // they are lowercased; this pins what the rule gets wrong.
        #expect(text("Mark is late.", before: "I told ") == "mark is late.")
        #expect(text("Will you go?", before: "and ") == "will you go?")
        // In the Dictionary, the name wins.
        #expect(text("Grace is late.", before: "I told ") == "Grace is late.")
    }

    @Test func leadingNonLetterIsLeftAlone() {
        #expect(text("3 people came.", before: "and ") == "3 people came.")
        #expect(text("\"Go\" he said.", before: "and ") == "\"Go\" he said.")
    }

    // MARK: R3 leading space

    @Test func addsOneSpaceAfterWordOrClosingPunctuation() {
        #expect(text("We should go.", before: "I think") == " we should go.")
        #expect(text("We should go.", before: "It works.") == " We should go.")
        #expect(text("Then lunch.", before: "at three,") == " then lunch.")
        #expect(text("We go.", before: "(see above)") == " we go.")
        #expect(text("We go.", before: "he said \"stop\"") == " we go.")
        #expect(text("We go.", before: "Really?") == " We go.")
    }

    @Test func noSpaceAfterSpaceNewlineOrOpeningBracket() {
        #expect(text("We go.", before: "I think ") == "we go.")
        #expect(text("We go.", before: "Line\n") == "We go.")
        #expect(text("We go.", before: "and (") == "we go.")
        #expect(text("We go.", before: "he said \"") == "we go.")
        #expect(text("We go.", before: "\t") == "We go.")
        #expect(text("We go.", before: "") == "We go.")
    }

    @Test func noSpaceBeforeDictatedPunctuation() {
        #expect(text(", and then lunch.", before: "The meeting") == ", and then lunch.")
        #expect(text(".", before: "It works") == ".")
        #expect(text("?", before: "Really") == "?")
        #expect(text(") and so on.", before: "(see above") == ") and so on.")
    }

    @Test func textAlreadyStartingWithSpaceGetsNoSecondSpace() {
        #expect(text(" we go.", before: "I think") == " we go.")
    }

    // MARK: R4 drop final full stop before following text

    @Test func dropsFinalStopWhenTextFollowsOnSameLine() {
        #expect(text("The meeting is at three.", after: " and then lunch") == "The meeting is at three")
        #expect(text("Then lunch.", before: "I said ", after: " and left.") == "then lunch")
    }

    @Test func keepsStopWhenNothingFollowsOnTheLine() {
        #expect(text("It works.", after: "") == "It works.")
        #expect(text("It works.", after: "   ") == "It works.")
        #expect(text("It works.", after: "\nNext line") == "It works.")
        #expect(text("It works.", after: "  \nNext line") == "It works.")
    }

    @Test func neverDropsQuestionOrExclamationOrEllipsis() {
        #expect(text("Really?", after: " more") == "Really?")
        #expect(text("Yes!", after: " more") == "Yes!")
        #expect(text("Wait...", after: " more") == "Wait...")
    }

    @Test func dropsOnlyTheFinalStopOfSeveralSentences() {
        #expect(text("It works. See you later.", after: " more") == "It works. See you later")
    }

    // MARK: R5 chat apps, empty field

    @Test func chatAppEmptyFieldDropsFinalStopForOneOrTwoSentences() {
        for app in ["com.tinyspeck.slackmacgap", "net.whatsapp.WhatsApp", "com.apple.MobileSMS"] {
            #expect(text("Sounds good.", app: app) == "Sounds good")
            #expect(text("Sounds good. See you later.", app: app) == "Sounds good. See you later")
        }
    }

    @Test func chatAppKeepsStopForThreeSentencesOrNonEmptyField() {
        let slack = "com.tinyspeck.slackmacgap"
        #expect(text("Yes. It works. See you later.", app: slack) == "Yes. It works. See you later.")
        #expect(text("Sounds good.", before: "Hi.\n", app: slack) == "Sounds good.")
        #expect(text("Sounds good?", app: slack) == "Sounds good?")
        #expect(text("Wait...", app: slack) == "Wait...")
    }

    @Test func otherAppsKeepStopInEmptyField() {
        #expect(text("Sounds good.", app: "com.apple.mail") == "Sounds good.")
        #expect(text("Sounds good.", app: "com.apple.TextEdit") == "Sounds good.")
    }

    @Test func abbreviationsCountAsOneSentence() {
        // "e.g." and decimals are not sentence ends: no space follows the inner stops.
        #expect(text("Use 2.5 mg e.g. today.", app: "com.apple.MobileSMS") == "Use 2.5 mg e.g. today")
    }

    // MARK: Selection

    @Test func selectionIsReplacedSoTextOutsideItDecides() {
        // The paste replaces the selection, so before and after are the text outside it.
        #expect(text("We go.", before: "I think ", after: " today", selected: true) == "we go")
        // Whole field selected in a chat app: the field will be empty after the paste.
        #expect(text("Sounds good.", selected: true, app: "com.tinyspeck.slackmacgap") == "Sounds good")
        #expect(text("Sounds good.", before: "x ", selected: true, app: "com.tinyspeck.slackmacgap") == "sounds good.")
    }

    // MARK: Limits, rules reported, determinism

    @Test func onlyTheNearestTwoHundredAndFiftyCharactersAreUsed() {
        let longBefore = "It works. " + String(repeating: "a", count: 300) + " "
        #expect(text("We go.", before: longBefore) == "we go.")
        let longAfter = String(repeating: " ", count: 60) + "more"
        #expect(text("It works.", after: longAfter) == "It works.")
    }

    @Test func reportsWhichRulesFired() {
        let result = format("We should go.", before: "I think", after: " now")
        #expect(result.rules == [.lowercaseStart, .leadingSpace, .dropStopBeforeText])
        #expect(format("Sounds good.", app: "com.apple.MobileSMS").rules == [.dropStopChat])
        #expect(format("We go.").rules.isEmpty)
    }

    @Test func emptyOrWhitespaceTextIsUnchanged() {
        #expect(text("", before: "I think") == "")
        #expect(text("   ", before: "I think") == "   ")
    }

    @Test func isDeterministic() {
        let first = format("We should go.", before: "I think", after: " now")
        for _ in 0..<100 { #expect(format("We should go.", before: "I think", after: " now") == first) }
    }

    @Test func traceCarriesOutcomeAndRuleNamesOnly() throws {
        var trace = PolishTrace(entryID: UUID(), winner: .rules)
        trace.cursorRead = "applied"
        trace.cursorReadMilliseconds = 3
        trace.cursorRules = format("We go.", before: "I think").rules.map(\.rawValue)
        let data = try JSONEncoder().encode(trace)
        let decoded = try JSONDecoder().decode(PolishTrace.self, from: data)
        #expect(decoded.cursorRules == ["lowercaseStart", "leadingSpace"])
        #expect(decoded.cursorRead == "applied")
        #expect(decoded.cursorReadDetail == nil)
        var detailed = trace
        detailed.cursorReadDetail = "sys=-25212 app=ok role=AXTextArea"
        let roundTrip = try JSONDecoder().decode(PolishTrace.self, from: JSONEncoder().encode(detailed))
        #expect(roundTrip.cursorReadDetail == "sys=-25212 app=ok role=AXTextArea")
        // Older lines without the fields still decode.
        var old = trace
        old.cursorRead = nil
        old.cursorReadMilliseconds = nil
        old.cursorRules = nil
        let oldDecoded = try JSONDecoder().decode(PolishTrace.self, from: JSONEncoder().encode(old))
        #expect(oldDecoded.cursorRules == nil)
    }

    @Test func trickyOrdinaryContexts() {
        // After an abbreviation's stop the capital stays: a safe miss, never a wrong lowercase.
        #expect(text("We go.", before: "see e.g. ") == "We go.")
        // A URL or path joins with no space and no rule.
        #expect(text("Then lunch.", before: "https://example.com/") == "then lunch.")
        // A time ends in a digit: the sentence continues.
        #expect(text("Then lunch.", before: "at 3:00 ") == "then lunch.")
        // Inside brackets the stop before the closing bracket goes.
        #expect(text("It works.", before: "(", after: ")") == "It works")
        // A greeting line above: new line, capital stays, stop stays (not a chat app).
        #expect(text("We go.", before: "Hi Sam,\n") == "We go.")
    }

    // MARK: Review fixes

    @Test func stopKeptWhenFollowingTextStartsANewSentence() {
        #expect(text("It works.", before: "Done. ", after: " Next thing.") == "It works.")
        #expect(text("It works.", after: "Next thing.") == "It works.")
        // A placeholder exposed as real text after the cursor, with no placeholder attribute.
        #expect(text("It works.", after: "Reply to Claude...") == "It works.")
        #expect(text("It works.", after: " \u{201C}Quoted\u{201D}") == "It works.")
    }

    @Test func stopDroppedWhenFollowingTextContinuesTheSentence() {
        #expect(text("It works.", after: " and then lunch") == "It works")
        #expect(text("It works.", after: " 3 times") == "It works")
        #expect(text("It works.", after: ", mostly") == "It works")
        #expect(text("It works.", after: ".") == "It works")
        #expect(text("It works.", after: "?") == "It works")
        #expect(text("It works.", after: ")") == "It works")
        // No space is added between the text and a following letter.
        #expect(text("It works.", after: "and more") == "It works")
    }

    @Test func negativeContractionsAreCheckedAsWholeWords() {
        for (word, lowered) in [
            ("Didn't", "didn't"), ("Doesn't", "doesn't"), ("Isn't", "isn't"), ("Couldn't", "couldn't"),
            ("Shouldn't", "shouldn't"), ("Haven't", "haven't"), ("Didn\u{2019}t", "didn\u{2019}t"),
        ] {
            #expect(text("\(word) work.", before: "but ") == "\(lowered) work.")
        }
        #expect(text("I'm not sure.", before: "but ") == "I'm not sure.")
    }

    @Test func markdownCheckboxesAreListMarkers() {
        #expect(text("Buy milk.", before: "- [ ] ") == "Buy milk.")
        #expect(text("Buy milk.", before: "- [x] ") == "Buy milk.")
        #expect(text("Buy milk.", before: "* [X] ") == "Buy milk.")
        #expect(text("Buy milk.", before: "1. [ ] ") == "Buy milk.")
        #expect(text("Buy milk.", before: "Todo\n    - [ ] ") == "Buy milk.")
        #expect(text("Buy milk.", before: "Todo\n\t+ [x] ") == "Buy milk.")
        #expect(text("Buy milk.", before: "  12) ") == "Buy milk.")
    }

    @Test func terminalsAreSkipped() {
        for app in ["com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "com.mitchellh.ghostty"] {
            #expect(CursorFormatter.isTerminal(app))
        }
        #expect(!CursorFormatter.isTerminal("com.apple.TextEdit"))
    }
}
