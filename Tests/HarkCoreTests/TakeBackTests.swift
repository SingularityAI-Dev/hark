import Testing
@testable import HarkCore

/// Spec F5 (plan step 4): "X, sorry, I mean Y" keeps Y and drops X and the cue, without the
/// language model. The cue words are also ordinary speech, so the rule fires only when the
/// replacement clearly matches what it replaces; otherwise the text stays as spoken.
@Suite struct TakeBackTests {
    @Test func nameReplacedAfterIMean() {
        #expect(TextCleaner.clean("send it to John I mean to Sarah by Friday") == "Send it to Sarah by Friday")
        #expect(TextCleaner.clean("ask John I mean Sarah.") == "Ask Sarah.")
    }

    @Test func weekdayReplacedAfterNoWait() {
        #expect(TextCleaner.clean("Tuesday no wait Wednesday at three") == "Wednesday at three")
        #expect(TextCleaner.clean("let's meet on Tuesday no wait Wednesday at three") == "Let's meet on Wednesday at three")
        #expect(TextCleaner.clean("Let's meet Tuesday. No, wait, Wednesday.") == "Let's meet Wednesday.")
    }

    @Test func weekdayReplacedAfterBareNo() {
        #expect(TextCleaner.clean("the meeting is on monday, no, tuesday at ten") == "The meeting is on tuesday at ten")
        // Without commas a lone "no" may be a determiner ("no update in the site"), so it stays.
        #expect(TextCleaner.clean("the meeting is on monday no tuesday at ten") == "The meeting is on monday no tuesday at ten")
    }

    @Test func ordinalReplacedAfterSorry() {
        #expect(
            TextCleaner.clean("book the flight for the fifth sorry the sixth of November")
                == "Book the flight for the sixth of November")
    }

    @Test func ordinalReplacedAfterSetOffSorry() {
        #expect(TextCleaner.clean("The second, sorry, the third option.") == "The third option.")
    }

    @Test func numberReplacedAfterNo() {
        #expect(TextCleaner.clean("there were two, no, three of them") == "There were three of them")
    }

    @Test func restatedPhraseReplacesTheFirstAttempt() {
        #expect(TextCleaner.clean("send it to marketing actually no send it to the whole team") == "Send it to the whole team")
        #expect(TextCleaner.clean("it's at five, no, it's at six") == "It's at six")
    }

    @Test func cueWordsInOrdinarySpeechAreLeftAlone() {
        let unchanged = [
            "I'm sorry I missed it",
            "I'm sorry, I meant to call you",
            "I actually like it",
            "No, I mean it",
            "I mean that sincerely",
            "I have 3 kids, no one is older than 10",
            "I'll take two. Sorry, one more thing",
            "Monday, no problem, Tuesday works",
            "I said no to the first offer",
            "Ask John, I mean, Apple has the data",
            "I can't wait for Friday",
            "Oh no, the server is down",
            "Wait for me at the door",
            "We'll wait two days, wait, three days",
            "The bus will stop, no doubt about it",
            "I don't know what you mean",
            // Found by replaying history: a list in which every item starts with the cue word.
            "There should be no reference to Alpha, no reference to Beta, no reference to Gamma",
            "Is there no screen 2, no screen 3, no screen 4",
        ]
        for text in unchanged {
            #expect(TextCleaner.clean(text) == text)
        }
    }

    @Test func sameInputGivesTheSameOutput() {
        let input = "send it to marketing actually no send it to the whole team on monday no tuesday"
        let first = TextCleaner.clean(input)
        for _ in 0..<100 { #expect(TextCleaner.clean(input) == first) }
    }
}
