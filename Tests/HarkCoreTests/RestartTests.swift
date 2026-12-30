import Testing
@testable import HarkCore

/// Spec F6 (plan step 2): a speaker restarts a phrase with a comma or full stop between the
/// copies, or abandons a few words and starts again. When unsure, the text stays as spoken.
@Suite struct RestartTests {
    @Test func repeatAcrossCommaCollapses() {
        #expect(TextCleaner.clean("it does that, It does that") == "It does that")
        #expect(TextCleaner.clean("if you, if you want to come along") == "If you want to come along")
    }

    @Test func repeatAcrossFullStopCollapses() {
        #expect(TextCleaner.clean("we can ship it. We can ship it on Friday") == "We can ship it on Friday")
    }

    @Test func partialRestartWithArticleKeepsTheLongerPhrase() {
        #expect(TextCleaner.clean("it takes long a long time") == "It takes a long time")
        // The restart replaces the whole noun phrase, determiner included.
        #expect(TextCleaner.clean("write it for another agent an agent in the browser") == "Write it for an agent in the browser")
    }

    @Test func wholeSentenceSaidTwiceForEmphasisStays() {
        #expect(TextCleaner.clean("You got this. You got this.") == "You got this. You got this.")
        #expect(TextCleaner.clean("I don't know. I don't know. Just do it.") == "I don't know. I don't know. Just do it.")
    }

    @Test func abandonedClauseBeforeTheSameSubjectIsDropped() {
        #expect(
            TextCleaner.clean("I was going to I wanted to ask whether the invoice was paid")
                == "I wanted to ask whether the invoice was paid")
        #expect(TextCleaner.clean("we need to we have to leave now") == "We have to leave now")
    }

    @Test func abandonedQuestionOpeningIsDropped() {
        #expect(TextCleaner.clean("do you have you found the file") == "Have you found the file")
        #expect(TextCleaner.clean("so can we should we wait") == "So should we wait")
        #expect(TextCleaner.clean("So could you would you be able to help?") == "So would you be able to help?")
    }

    @Test func singleWordRepeatsStayAsToday() {
        #expect(TextCleaner.clean("that that is fine") == "That that is fine")
        #expect(TextCleaner.clean("He had had enough") == "He had had enough")
    }

    @Test func ordinarySentencesAreLeftAlone() {
        let unchanged = [
            "Walk the walk and talk the talk",
            "Fight the good fight",
            "I dreamed a dream last night",
            "I think I can do it",
            "I went to the shop to buy milk",
            "Did you send it to you",
            "I want to talk to you later",
            "Do you have your keys",
            "What do you have, you said",
            "Would you have you know the answer",
            "Bye, bye",
        ]
        for text in unchanged {
            #expect(TextCleaner.clean(text) == text)
        }
    }

    @Test func longDictationStaysFast() {
        let sentence = "so I was thinking that we could go to the shop, the shop on the corner and buy some milk "
        let text = String(repeating: sentence, count: 500)  // about 10,000 words
        let began = ContinuousClock.now
        _ = TextCleaner.clean(text)
        let elapsed = ContinuousClock.now - began
        // Guards against quadratic blow-ups only. The plan's target is 20 ms in a release
        // build; debug builds are several times slower and other suites run in parallel.
        #expect(elapsed < .milliseconds(500))
    }
}
