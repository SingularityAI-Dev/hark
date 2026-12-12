import Testing
@testable import HarkCore

/// Every case runs with Corrections empty, so it proves the matching rule and not an old
/// "heard = meant" line.
private let ordinary: Set<String> = [
    "hub", "stop", "spot", "spots", "the", "bus", "will", "at", "to", "list", "add", "it", "apps", "labs",
    "laps", "tabs", "spat", "open", "have", "i", "clause", "line", "are", "cloud", "flare", "paste", "target", "eleven",
    "step", "type", "less", "typeless", "make", "file", "read", "text", "a", "in", "is", "and",
]
private func isWord(_ word: String) -> Bool { ordinary.contains(word.lowercased()) }

private func snap(_ text: String, dictionary: [String] = [], confirmed: [String] = [], names: [String] = []) -> String {
    LexiconSnap.snap(text, dictionary: dictionary, screen: ScreenContext(confirmed: confirmed, names: names), isWord: isWord).text
}

@Suite struct SpokenKeyTests {
    @Test func numbersBecomeWords() {
        #expect(LexiconSnap.spokenKey("11 labs") == "elevenlabs")
        #expect(LexiconSnap.spokenKey("ElevenLabs") == "elevenlabs")
        #expect(LexiconSnap.spokenKey("11 4") == LexiconSnap.spokenKey("eleven4"))
        #expect(LexiconSnap.spokenKey("42") == "fortytwo")
    }

    @Test func punctuationIsDropped() {
        #expect(LexiconSnap.spokenKey("hub, spot") == "hubspot")
        #expect(LexiconSnap.spokenKey("elevenlabs.io") == "elevenlabsdotio")
        #expect(LexiconSnap.spokenKey("11.4") != LexiconSnap.spokenKey("eleven4"))
    }
}

@Suite struct LexiconSnapTests {
    // The table in the approved plan.
    @Test func twoLettersOffNeedsDictionaryAndScreen() {
        #expect(snap("add it to hub stop", dictionary: ["HubSpot"], confirmed: ["HubSpot"]) == "add it to HubSpot")
        #expect(snap("add it to hub stop", dictionary: ["HubSpot"]) == "add it to hub stop")
        #expect(snap("add it to hub stop", names: ["HubSpot"]) == "add it to hub stop")
    }

    @Test func sameSoundSnapsToAScreenName() {
        #expect(snap("add it to hub, spot", names: ["HubSpot"]) == "add it to HubSpot")
        #expect(snap("hub, spot") == "hub, spot")
    }

    @Test func neverAbsorbsANeighbour() {
        #expect(snap("add hub spot to the list", dictionary: ["HubSpot"], confirmed: ["HubSpot"]) == "add HubSpot to the list")
        #expect(snap("11 labs is open", dictionary: ["ElevenLabs"], confirmed: ["ElevenLabs"]) == "ElevenLabs is open")
        #expect(snap("add it to typeless", dictionary: ["Typeless"], confirmed: ["Typeless"]) == "add it to Typeless")
        #expect(snap("add it to HubSpot to", dictionary: ["HubSpot"], confirmed: ["HubSpot"]) == "add it to HubSpot to")
    }

    @Test func leavesOrdinarySentencesAlone() {
        #expect(snap("the bus will stop at the hub", dictionary: ["HubSpot"], confirmed: ["HubSpot"]) == "the bus will stop at the hub")
        #expect(snap("I have 11 apps open", dictionary: ["ElevenLabs"]) == "I have 11 apps open")
    }

    @Test func sameSoundAndOneLetterOff() {
        #expect(snap("use free LLM API and cloud flare", dictionary: ["FreeLLMAPI", "Cloudflare"]) == "use FreeLLMAPI and Cloudflare")
        #expect(snap("add it to hub spat", dictionary: ["HubSpot"]) == "add it to HubSpot")
        #expect(snap("I use typless", dictionary: ["Typeless"]) == "I use Typeless")
    }

    /// "11 tabs" and "11 laps" are both one letter from "11 labs", so a count of ordinary
    /// things needs the name on screen.
    @Test func countedThingsNeedTheScreen() {
        #expect(snap("I have 11 tabs open", dictionary: ["ElevenLabs"]) == "I have 11 tabs open")
        #expect(snap("I use 11 laps for voice", dictionary: ["ElevenLabs"]) == "I use 11 laps for voice")
        #expect(snap("I use 11 laps for voice", dictionary: ["ElevenLabs"], confirmed: ["ElevenLabs"]) == "I use ElevenLabs for voice")
    }

    @Test func ordinaryWordIsNeverASoundAlike() {
        #expect(snap("read the clause", dictionary: ["Claude"], confirmed: ["Claude"]) == "read the clause")
        #expect(snap("the line are", dictionary: ["Linear"]) == "the line are")
        #expect(snap("it is typeless", names: ["TypeLess"]) == "it is typeless")
    }

    @Test func keepsPunctuationAndEndings() {
        #expect(snap("is it (hub spot)?", dictionary: ["HubSpot"]) == "is it (HubSpot)?")
        #expect(snap("hubspot's list", dictionary: ["HubSpot"]) == "HubSpot's list")
        #expect(snap("two cloudflares, open", dictionary: ["Cloudflare"]) == "two Cloudflares, open")
    }

    @Test func sentenceAndLineBreaksBlockAMatch() {
        #expect(snap("the hub. Spot it", dictionary: ["HubSpot"]) == "the hub. Spot it")
        #expect(snap("the hub\nspot it", dictionary: ["HubSpot"]) == "the hub\nspot it")
    }

    @Test func numbersInAListAreNotAName() {
        #expect(snap("steps 11, 4 and 9", dictionary: ["eleven4"]) == "steps 11, 4 and 9")
        #expect(snap("use 11 4 now", dictionary: ["eleven4"]) == "use eleven4 now")
    }

    @Test func spokenDomain() {
        #expect(snap("go to 11 labs dot io now", dictionary: ["elevenlabs.io"]) == "go to elevenlabs.io now")
        #expect(snap("go to 11 laps.io", dictionary: ["elevenlabs.io"]) == "go to elevenlabs.io")
    }

    @Test func addressesAndPathsAreLeftAlone() {
        #expect(snap("mail me@hubspot or src/hubspot", dictionary: ["HubSpot"]) == "mail me@hubspot or src/hubspot")
    }

    @Test func countsSnapsBySource() {
        let result = LexiconSnap.snap(
            "cloud flare and hub, spot and HubSpot", dictionary: ["Cloudflare"],
            screen: ScreenContext(confirmed: [], names: ["HubSpot"]), isWord: isWord)
        #expect(result.fromDictionary == 1)
        #expect(result.fromScreen == 1)
    }

    @Test func secondPassChangesNothingAndRunsAreIdentical() {
        let text = "put 11 laps and hub stop and cloud flare in the list"
        let terms = ["ElevenLabs", "HubSpot", "Cloudflare"]
        let once = snap(text, dictionary: terms, confirmed: terms)
        #expect(once == "put ElevenLabs and HubSpot and Cloudflare in the list")
        #expect(snap(once, dictionary: terms, confirmed: terms) == once)
        for _ in 0..<100 { #expect(snap(text, dictionary: terms, confirmed: terms) == once) }
    }
}

@Suite struct ScreenContextTests {
    private let session = """
        ❯ push this to SalesForce please
          and tell ZenDesk too

        ⏺ I checked HubSpot and elevenlabs.io. The eleven4 voice works; see step3.

        ⏺ Bash(cat PasteTarget.swift)
          ⎿  struct FileManager PipeDrive

        ⏺ The PasteTarget type reads text with readText. Ask DeepGram next.

        ✻ Worked for 5s with MailChimp

        ❯ draft about DropBox
        """

    private func extract(_ text: String, dictionary: [String] = []) -> ScreenContext {
        ScreenContext.claudeCode(text, dictionary: dictionary, isWord: isWord)
    }

    @Test func takesOnlyClaudesProse() {
        #expect(Set(extract(session).names) == ["HubSpot", "elevenlabs.io", "eleven4", "DeepGram"])
    }

    @Test func nameOnlyInOwnMessageIsIgnored() {
        let context = extract(session)
        #expect(LexiconSnap.snap("zen desk", dictionary: [], screen: context, isWord: isWord).text == "zen desk")
        #expect(LexiconSnap.snap("hub, spot", dictionary: [], screen: context, isWord: isWord).text == "HubSpot")
    }

    @Test func dictionaryTermOnScreenIsConfirmed() {
        let context = extract(session, dictionary: ["HubSpot", "Typeless", "ZenDesk"])
        #expect(context.confirmed == ["HubSpot"])
        #expect(!context.names.contains("HubSpot"))
    }

    @Test func proseWithBracketsIsNotAToolCall() {
        #expect(extract("⏺ I checked HubSpot (the CRM) and it works").names == ["HubSpot"])
        #expect(extract("⏺ Web Search(\"HubSpot\")").names == [])
        #expect(extract("⏺ files - search (MCP)(query: \"HubSpot\")").names == [])
    }

    @Test func noMarkersMeansNothing() {
        #expect(extract("$ ls\nHubSpot notes\n$ ") == .empty)
    }

    @Test func keepsTheHundredNewest() {
        let reply = (0..<150).map { n in
            "Na" + String(UnicodeScalar(97 + n / 26)!) + String(UnicodeScalar(97 + n % 26)!) + "Corp"
        }
        let names = extract("⏺ " + reply.joined(separator: " ")).names
        #expect(names.count == 100)
        #expect(names.contains(reply[149]))
        #expect(!names.contains(reply[0]))
    }
}
