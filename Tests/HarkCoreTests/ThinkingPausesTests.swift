import Foundation
import Testing

@testable import HarkCore

/// Lowercase forms the stand-in spell checker knows. Names and brands are absent, so they
/// keep their capital.
private let ordinary: Set<String> = [
    "red", "car", "office", "he", "she", "said", "yes", "report", "new", "one", "best", "way", "plan",
    "team", "meeting", "next", "we", "it", "then", "people", "first", "thing", "other", "problem",
    "shop", "they", "you", "probably", "big", "budget", "client", "old", "version", "price", "that",
    "i'm", "didn't", "last", "week", "there", "nobody", "still", "the", "blue",
]
private func isWord(_ word: String) -> Bool { ordinary.contains(word) }
private let dictionary = ["HubSpot", "Hark", "Grace"]

private func join(_ text: String) -> String {
    ThinkingPauses.join(text, dictionary: dictionary, isOrdinaryWord: isWord)
}

@Suite struct ThinkingPausesTests {
    // MARK: False breaks that are joined

    @Test(arguments: [
        ("I want to buy the. Red car tomorrow.", "I want to buy the red car tomorrow."),
        ("I want to buy the... Red car tomorrow.", "I want to buy the red car tomorrow."),
        ("I want to buy the… Red car tomorrow.", "I want to buy the red car tomorrow."),
        ("I called him and. He said yes.", "I called him and he said yes."),
        ("Can we get a? New one for the team.", "Can we get a new one for the team."),
        ("It's an. Old version.", "It's an old version."),
        ("Talk to my. Team first.", "Talk to my team first."),
        ("Is that your? Plan for next week?", "Is that your plan for next week?"),
        ("We moved our. Meeting to Friday.", "We moved our meeting to Friday."),
        ("They lost their. Budget.", "They lost their budget."),
        ("I tried but. Nobody answered.", "I tried but nobody answered."),
        ("I left because. The price was wrong.", "I left because the price was wrong."),
        ("Tell me if. They call.", "Tell me if they call."),
        ("Red or. Blue, I don't mind.", "Red or blue, I don't mind."),
    ])
    func joinsAFalseBreak(input: String, expected: String) {
        #expect(join(input) == expected)
    }

    @Test func keepsTheCapitalOfINamesAndUnknownWords() {
        #expect(join("I finished and. I sent it.") == "I finished and I sent it.")
        #expect(join("Log it in the. HubSpot account.") == "Log it in the HubSpot account.")
        #expect(join("Ask the. Grace team.") == "Ask the Grace team.")
        #expect(join("Open the. API docs.") == "Open the API docs.")
        #expect(join("Buy the. iPhone case.") == "Buy the iPhone case.")
        #expect(join("Meet the. Zorblat crew.") == "Meet the Zorblat crew.")
    }

    @Test func joinsThroughAFiller() {
        #expect(join("I want the, um. Red car.") == "I want the, um red car.")
        #expect(join("I want the uh. Red car.") == "I want the uh red car.")
    }

    @Test func joinsSeveralBreaksInOneDictation() {
        #expect(join("I want the. Red car and. The big one.") == "I want the red car and the big one.")
    }

    @Test func joinsADigit() {
        #expect(join("We need the. 2 reports.") == "We need the 2 reports.")
    }

    // MARK: Left alone

    @Test(arguments: [
        // A word that can end a sentence.
        "What is it for? I need to know.",
        "I think it is. Then we go.",
        "Yes, I will. Thanks.",
        "Who did you go with? Nobody told me.",
        "That's the one I was talking about. It works.",
        "I came in. Nobody was there.",
        "Turn it on. Then wait.",
        "I don't know that. Ask Grace.",
        "Do you have it? I need it.",
        "I think so. Then we go.",
        "Plan A. Then plan B.",
        "We need vitamin A. It helps.",
        "He got an A. She got a B.",
        "Grade A. Best in class.",
        "Section A? Or section B?",
        // A one-word sentence.
        "And? What happened next?",
        "But. Still, it worked.",
        "Because. That's why.",
        "Or? Do you want both?",
        "The. That was the whole message.",
        "So. What now?",
        // A question that ends in the word.
        "What if? Then we stop.",
        "Only if. Then fine.",
        "Even if. It still counts.",
        "Are you coming or? I can wait.",
        "As if! Nobody believes that.",
        // The word ends the whole dictation.
        "I want to buy the.",
        "I called him and.",
        "Pick a or b, or.",
        // Real endings on ordinary words.
        "I finished the draft. Then I sent it to Sam.",
        "Did you finish the draft? I need it today.",
        "We met at the office. It was fine.",
        "Send it to the team. They know.",
        "She bought a car. It's red.",
        "That's mine. Yours is there.",
        "It's not theirs. It's ours.",
        "This is for you. Enjoy.",
        "Let's go. The car is ready.",
        "He left early. Because of the rain, we stayed.",
        "Call me later. If you can, bring it.",
        "I'll take it. And thank you.",
        "Okay. But not today.",
        "We tried. Or at least we started.",
        // A restart: the speaker abandoned the phrase and began a new one (history replay).
        "We need to have a. We call it a hub.",
        "Yeah, here is your. Here is the link.",
        "I need to open a. I'll open it now.",
        "Send the URL to the? Where is it?",
        "It's sort of a. What he wants.",
        "There is a. Their phone number is new.",
        "We can go to the. A monthly summary works.",
        "Let's just finish the. I think we're done.",
        "Yeah, the... Okay, thank you.",
        "It's like a. The wide catalogue.",
        "Take me back to a. Or just leave it.",
        "Sort of in our. Through the API.",
        "I didn't say goodbye and. But I saw it.",
        "Okay, and... Yes, that works.",
        "Oh, my... No. So, Charlie.",
        "Oh, my... Game four.",
        "Okay, and... Um... Oh, God.",
        "Take me back to a. ah or just to the start.",
        // Not a sentence break.
        "The end of the road...",
        "Buy the 3.5 version.",
        "Visit example.com. The site is up.",
        "Talk to the U.S. Team about it.",
        "Use the. \"quoted\" word.",
        "",
        "the",
        "No punctuation at all here",
    ])
    func leavesOrdinarySpeechAlone(input: String) {
        #expect(join(input) == input)
    }
}

@Suite struct ThinkingPausesCleanTests {
    /// The join runs before the restart rules, so a restart after a false break is
    /// collapsed: "the. The red car" becomes "the red car", not "the. The red car".
    @Test func runsBeforeRepeatsAndFillers() {
        let clean = { (text: String) in
            TextCleaner.clean(text, dictionary: dictionary, isOrdinaryWord: isWord)
        }
        #expect(clean("I want to buy the. The red car.") == "I want to buy the red car.")
        #expect(clean("I want to buy the um. Red car.") == "I want to buy the red car.")
        #expect(clean("Book the flight for the. The fifth, sorry, the sixth.")
            == "Book the flight for the sixth.")
    }

    @Test func withoutASpellCheckerNothingIsJoined() {
        #expect(TextCleaner.clean("I want to buy the. Red car.") == "I want to buy the. Red car.")
    }
}

@Suite struct ThinkingPausesSpeedTests {
    @Test func longDictationWithManyStopsStaysFast() {
        let sentence = "I want to buy the. Red car. It works. We went to the shop and. Then home. "
        let text = String(repeating: sentence, count: 700)  // about 10,000 words
        let began = ContinuousClock.now
        _ = TextCleaner.clean(text, dictionary: dictionary, isOrdinaryWord: isWord)
        #expect(ContinuousClock.now - began < .milliseconds(500))
    }
}
