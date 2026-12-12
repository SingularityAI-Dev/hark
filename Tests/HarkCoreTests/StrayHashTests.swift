import Testing
@testable import HarkCore

/// Apple's recogniser sometimes glues a "#" to the front of a word ("#So", "the #plan").
/// It appeared in about one dictation in eight, usually mid-sentence, and the rules kept it.
@Suite struct StrayHashTests {
    @Test func removesHashAtStart() {
        #expect(TextCleaner.clean("#So I was thinking about it") == "So I was thinking about it")
    }

    @Test func removesHashMidSentence() {
        #expect(TextCleaner.clean("this is #the plan for #today") == "This is the plan for today")
    }

    @Test func removesHashBeforePunctuation() {
        #expect(TextCleaner.clean("is that right #?") == "Is that right?")
        #expect(TextCleaner.clean("#, so anyway") == "So anyway")
    }

    @Test func keepsNumberSign() {
        #expect(TextCleaner.clean("ticket #42 is done") == "Ticket #42 is done")
    }

    @Test func leavesSpokenWordAlone() {
        #expect(TextCleaner.clean("add the hashtag launch") == "Add the hashtag launch")
    }
}
