import AppKit
import ApplicationServices
import Foundation
import HarkCore

/// Reads the text beside the cursor of the focused field just before a paste, for
/// `CursorFormatter`. The text is used for that one paste and dropped: it is never logged,
/// traced, stored, used for word correction or sent to any model. Only the outcome name and
/// the read time go in the trace.
///
/// The read runs on a background thread and the paste waits for it at most
/// `deadlineMilliseconds`, so a hung app cannot hold the paste back. A late, failed or
/// refused read pastes the text as is.
enum CursorReader {
    enum Outcome: String, Sendable {
        case applied, terminal, noElement, notText, secure, noCaret, unreadable, timeout
    }

    struct Read: Sendable {
        var context: CursorContext?
        var outcome: Outcome
        var milliseconds: Int
    }

    static let deadlineMilliseconds = 50
    /// Per Accessibility call, so the background thread also gives up soon after the deadline.
    private static let messagingTimeout: Float = 0.04
    private static let textRoles: Set<String> = [
        kAXTextAreaRole as String, kAXTextFieldRole as String, kAXComboBoxRole as String, "AXSearchField",
    ]

    /// The text fitted to the cursor, the formatter's rules, and the read outcome.
    @MainActor
    static func fit(_ text: String, dictionary: [String], localeID: String) -> (
        text: String, rules: [CursorFormatter.Rule], read: Read
    ) {
        let read = read()
        guard let context = read.context else { return (text, [], read) }
        let result = CursorFormatter.format(
            text, context: context, dictionary: dictionary,
            isOrdinaryWord: { Dictation.isOrdinaryWord($0, localeID: localeID) })
        return (result.text, result.rules, read)
    }

    /// Reads the focused field, waiting at most `deadlineMilliseconds`.
    static func read() -> Read {
        let began = ContinuousClock.now
        let bundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "unknown"
        if CursorFormatter.isTerminal(bundleID) { return Read(context: nil, outcome: .terminal, milliseconds: 0) }

        let box = ResultBox()
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInteractive).async {
            box.set(readFocused(bundleID: bundleID))
            done.signal()
        }
        let waited = done.wait(timeout: .now() + .milliseconds(deadlineMilliseconds))
        let elapsed = milliseconds(since: began)
        guard waited == .success, let result = box.get(), elapsed <= deadlineMilliseconds else {
            return Read(context: nil, outcome: .timeout, milliseconds: elapsed)
        }
        switch result {
        case .success(let context): return Read(context: context, outcome: .applied, milliseconds: elapsed)
        case .failure(let failure): return Read(context: nil, outcome: failure.outcome, milliseconds: elapsed)
        }
    }

    private struct Failure: Error {
        let outcome: Outcome
    }

    /// Holds the background read's result; the caller may have stopped waiting for it.
    private final class ResultBox: @unchecked Sendable {
        private let lock = NSLock()
        private var value: Result<CursorContext, Failure>?
        func set(_ result: Result<CursorContext, Failure>) { lock.withLock { value = result } }
        func get() -> Result<CursorContext, Failure>? { lock.withLock { value } }
    }

    private static func readFocused(bundleID: String) -> Result<CursorContext, Failure> {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, messagingTimeout)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
            let focused, CFGetTypeID(focused) == AXUIElementGetTypeID()
        else { return .failure(Failure(outcome: .noElement)) }
        let element = focused as! AXUIElement
        AXUIElementSetMessagingTimeout(element, messagingTimeout)

        let role = string(element, kAXRoleAttribute) ?? ""
        let subrole = string(element, kAXSubroleAttribute) ?? ""
        if subrole == (kAXSecureTextFieldSubrole as String) { return .failure(Failure(outcome: .secure)) }
        guard textRoles.contains(role) else { return .failure(Failure(outcome: .notText)) }
        guard let selection = selectedRange(element), selection.location >= 0, selection.length >= 0,
            selection.location < Int(Int32.max)
        else { return .failure(Failure(outcome: .noCaret)) }
        let hasSelection = selection.length > 0

        var total: CFTypeRef?
        let count = AXUIElementCopyAttributeValue(element, kAXNumberOfCharactersAttribute as CFString, &total) == .success
            ? total as? Int : nil

        // A field showing only its placeholder is empty.
        if let placeholder = string(element, kAXPlaceholderValueAttribute), !placeholder.isEmpty,
            count == nil || count! <= placeholder.utf16.count,
            let value = string(element, kAXValueAttribute), value.isEmpty || value == placeholder
        {
            return .success(CursorContext(before: "", after: "", hasSelection: hasSelection, bundleID: bundleID))
        }

        let beforeStart = max(0, selection.location - CursorFormatter.beforeLimit)
        let afterStart = selection.location + selection.length
        let afterLength = count.map { max(0, min(CursorFormatter.afterLimit, $0 - afterStart)) }
            ?? CursorFormatter.afterLimit
        guard let before = text(element, location: beforeStart, length: selection.location - beforeStart),
            let after = text(element, location: afterStart, length: afterLength)
        else { return .failure(Failure(outcome: .unreadable)) }
        return .success(CursorContext(before: before, after: after, hasSelection: hasSelection, bundleID: bundleID))
    }

    private static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    private static func selectedRange(_ element: AXUIElement) -> CFRange? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &value) == .success,
            let value, CFGetTypeID(value) == AXValueGetTypeID()
        else { return nil }
        var range = CFRange()
        guard AXValueGetValue(value as! AXValue, .cfRange, &range) else { return nil }
        return range
    }

    /// Text in a UTF-16 range through the parameterised attribute, or a slice of the whole
    /// value for apps that do not support it. Nil when neither works.
    private static func text(_ element: AXUIElement, location: Int, length: Int) -> String? {
        guard length > 0 else { return "" }
        var range = CFRange(location: location, length: length)
        if let value = AXValueCreate(.cfRange, &range) {
            var result: CFTypeRef?
            if AXUIElementCopyParameterizedAttributeValue(
                element, kAXStringForRangeParameterizedAttribute as CFString, value, &result) == .success,
                let string = result as? String
            { return string }
        }
        guard let string = string(element, kAXValueAttribute) else { return nil }
        let utf16 = Array(string.utf16)
        let lower = min(max(0, location), utf16.count)
        let upper = min(lower + length, utf16.count)
        return String(decoding: utf16[lower..<upper], as: UTF16.self)
    }

    private static func milliseconds(since start: ContinuousClock.Instant) -> Int {
        let duration = ContinuousClock.now - start
        return Int(duration.components.seconds * 1000 + duration.components.attoseconds / 1_000_000_000_000_000)
    }
}
