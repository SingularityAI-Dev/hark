import AppKit
import HarkCore

/// Turns a raw transcript into the text to paste. The app and `hark --refine` both call
/// this, so the eval measures the path live dictation uses.
enum Dictation {
    /// `server` is passed in rather than read here so the command line can force Apple's
    /// model (`--device-only`); the app passes `PolishServer.from(snapshot)`.
    static func process(
        raw: String, entryID: UUID, snapshot: DictationSnapshot, screen: ScreenContext = .empty,
        localeID: String, server: PolishServer?,
        skip: PolishTrace.Skip?, shiftFlipped: Bool, sink: (@Sendable (PolishTrace) -> Void)?
    ) async -> RefineResult {
        let corrected = TextCleaner.apply(snapshot.corrections, to: raw)
        let cleaned = await clean(corrected, dictionary: snapshot.dictionary, localeID: localeID)
        // Before polish only the Dictionary is used, so a name that came from the screen is
        // never in the text a polish server receives.
        let named = await snap(cleaned, dictionary: snapshot.dictionary, localeID: localeID)
        var result = await Refiner.refine(
            cleaned: named.text, entryID: entryID, dictionary: snapshot.dictionary,
            server: server, skip: skip, shiftFlipped: shiftFlipped, sink: sink)
        let final = await snap(result.text, dictionary: snapshot.dictionary, screen: screen, localeID: localeID)
        result.text = final.text
        result.trace.dictionarySnaps = named.fromDictionary + final.fromDictionary
        result.trace.screenSnaps = final.fromScreen
        return result
    }

    /// The rule-based cleanup, with the spell checker so pause breaks can be joined.
    @MainActor static func clean(_ text: String, dictionary: [String], localeID: String) -> String {
        TextCleaner.clean(text, dictionary: dictionary) { isOrdinaryWord($0, localeID: localeID) }
    }

    /// On the main actor because AppKit's spell checker belongs there.
    @MainActor static func snap(
        _ text: String, dictionary: [String], screen: ScreenContext = .empty, localeID: String
    ) -> LexiconSnap.Result {
        LexiconSnap.snap(text, dictionary: dictionary, screen: screen) { isOrdinaryWord($0, localeID: localeID) }
    }

    /// True when the spell checker knows `word` in the Settings language.
    @MainActor static func isOrdinaryWord(_ word: String, localeID: String) -> Bool {
        NSSpellChecker.shared.checkSpelling(
            of: word, startingAt: 0, language: localeID, wrap: false, inSpellDocumentWithTag: 0, wordCount: nil
        ).location == NSNotFound
    }
}

extension Settings {
    /// The settings a dictation runs with, frozen at the moment it finishes.
    var snapshot: DictationSnapshot {
        DictationSnapshot(
            dictionaryText: dictionaryText, correctionsText: correctionsText,
            polishServerURL: polishServerURL, polishServerModel: polishServerModel)
    }
}
