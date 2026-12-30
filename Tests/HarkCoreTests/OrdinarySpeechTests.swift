import Testing
@testable import HarkCore

/// Ordinary sentences written to break the restart and take-back rules: "no" as a
/// determiner, "wait" and "actually" as a verb and an adverb, "sorry" after "be", numbers
/// and weekdays in lists, relative clauses ending in "to", proper names said twice, and a
/// relative clause after "do you have". Every one must come out exactly as it went in.
/// The first five came from review of the first version, which changed or reversed them.
@Suite struct OrdinarySpeechTests {
    static let sentences = [
        "There's an update in the app but no update in the site.",
        "We have tests for iOS and no tests for Android.",
        "I was going and I'm sorry I was late.",
        "The guy I spoke to I really like.",
        "The place we went to we loved.",
        "She has a car but no car insurance.",
        "There is milk in the fridge and no milk in the cupboard.",
        "I have two cats and no dogs.",
        "Choose Monday or Tuesday, no Wednesday meetings.",
        "The scores were 3, 4, no change, 5.",
        "Is it Monday, no?",
        "Monday, no, I can't make it.",
        "Tuesday, no, Tuesday's fine.",
        "Option two, no, option two is right.",
        "The answer is no, two people can't share a seat.",
        "I said two, no more.",
        "We need two, no, not three.",
        "Pick Monday, no, any day but Monday.",
        "He said no, Friday is fine.",
        "There are three no-shows today.",
        "Say no to drugs.",
        "Please wait for the build to finish before you wait for the review.",
        "We can wait until Friday or wait until Monday.",
        "I'll wait two days, then wait three more.",
        "If you can wait, Monday works.",
        "Hold on, wait, Monday is a holiday.",
        "I said Monday, wait, you said Tuesday?",
        "The test actually passed and the build actually shipped.",
        "It was actually Tuesday, not Monday.",
        "I actually met John and actually liked him.",
        "We went on Monday and actually Tuesday too.",
        "On Monday, actually, the office is closed.",
        "We tested it on Monday, actually, on Tuesday it failed.",
        "I like the first one, actually, the first one is best.",
        "We are sorry we missed the call.",
        "He was sorry he said it.",
        "They were so sorry they left early.",
        "I'm really sorry I forgot your birthday.",
        "I'm sorry, Tuesday doesn't work for me.",
        "I feel sorry for the first team and the second team.",
        "We met on Monday, sorry to say, and Tuesday.",
        "The person he talked to he trusted.",
        "Everything I listened to I enjoyed.",
        "The job I applied to I got.",
        "What do you have you can share?",
        "What did you do you regret?",
        "What can you do you haven't done?",
        "What do they have they don't need?",
        "I flew to New York, New York last year.",
        "We said sorry to the first client and the second client.",
        "I owe you a sorry for the first draft and the second draft.",
        "Sorry the fifth floor is closed today.",
        "The answer is two, no, I think it is more.",
        "The team, no, the whole company is invited.",
        "Do you want this one, no, that one?",
        "Yes or no, Friday or Saturday?",
        "Hold on, wait, Friday, I meant the weekend.",
        "I was hoping to I don't know, maybe leave early.",
        "We're going to we'll see how it goes.",
        "She was trying to she's busy now.",
        "What were you going to you said earlier?",
        "Have you seen what I have seen?",
        "When did you have you been there?",
        "Walla Walla, Washington is far.",
        "I visited Baden Baden, Baden Baden is lovely.",
        "We went to Bora Bora. Bora Bora is beautiful.",
        "Sorry to bother you, Monday is fine.",
    ]

    @Test(arguments: sentences) func staysAsSpoken(_ sentence: String) {
        #expect(TextCleaner.clean(sentence) == sentence)
    }
}
