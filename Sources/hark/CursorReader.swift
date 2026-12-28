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
        /// Step names, Accessibility error codes and the field's role. Never text.
        var detail: String = ""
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
        let front = NSWorkspace.shared.frontmostApplication
        let bundleID = front?.bundleIdentifier ?? "unknown"
        let pid = front?.processIdentifier ?? 0
        if CursorFormatter.isTerminal(bundleID) { return Read(context: nil, outcome: .terminal, milliseconds: 0) }

        let box = ResultBox()
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInteractive).async {
            box.set(readFocused(bundleID: bundleID, pid: pid))
            done.signal()
        }
        let waited = done.wait(timeout: .now() + .milliseconds(deadlineMilliseconds))
        let elapsed = milliseconds(since: began)
        guard waited == .success, let (result, detail) = box.get(), elapsed <= deadlineMilliseconds else {
            return Read(context: nil, outcome: .timeout, milliseconds: elapsed, detail: box.get()?.1 ?? "late")
        }
        switch result {
        case .success(let context): return Read(context: context, outcome: .applied, milliseconds: elapsed, detail: detail)
        case .failure(let failure): return Read(context: nil, outcome: failure.outcome, milliseconds: elapsed, detail: detail)
        }
    }

    private struct Failure: Error {
        let outcome: Outcome
    }

    /// Electron apps build their accessibility tree only when asked. Called when recording
    /// starts, so the cost never lands on the paste. Uses Electron's own switch,
    /// AXManualAccessibility, which only affects that app; AXEnhancedUserInterface is avoided
    /// because it also changes window animations and confuses window managers. Left on, as a
    /// screen reader would leave it.
    static func prepare() {
        guard let app = NSWorkspace.shared.frontmostApplication, let url = app.bundleURL,
            FileManager.default.fileExists(atPath: url.appendingPathComponent("Contents/Frameworks/Electron Framework.framework").path)
        else { return }
        let pid = app.processIdentifier
        DispatchQueue.global(qos: .utility).async {
            let element = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(element, 0.25)
            AXUIElementSetAttributeValue(element, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        }
    }

    /// Holds the background read's result; the caller may have stopped waiting for it.
    private final class ResultBox: @unchecked Sendable {
        private let lock = NSLock()
        private var value: (Result<CursorContext, Failure>, String)?
        func set(_ result: (Result<CursorContext, Failure>, String)) { lock.withLock { value = result } }
        func get() -> (Result<CursorContext, Failure>, String)? { lock.withLock { value } }
    }

    private static func readFocused(bundleID: String, pid: pid_t) -> (Result<CursorContext, Failure>, String) {
        var steps: [String] = []
        let result = readFocused(bundleID: bundleID, pid: pid, steps: &steps)
        return (result, steps.joined(separator: " "))
    }

    /// The focused element: the system-wide answer first, then the frontmost app's own
    /// (Chromium and Electron apps can refuse the system-wide question and still answer the
    /// app-level one).
    private static func focusedElement(pid: pid_t, steps: inout [String]) -> AXUIElement? {
        for (name, source) in [("sys", AXUIElementCreateSystemWide()), ("app", pid > 0 ? AXUIElementCreateApplication(pid) : nil)] {
            guard let source else { continue }
            AXUIElementSetMessagingTimeout(source, messagingTimeout)
            var focused: CFTypeRef?
            let status = AXUIElementCopyAttributeValue(source, kAXFocusedUIElementAttribute as CFString, &focused)
            if status == .success, let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() {
                steps.append("\(name)=ok")
                return (focused as! AXUIElement)
            }
            steps.append("\(name)=\(status.rawValue)")
        }
        return nil
    }

    private static func readFocused(bundleID: String, pid: pid_t, steps: inout [String]) -> Result<CursorContext, Failure> {
        guard let element = focusedElement(pid: pid, steps: &steps) else { return .failure(Failure(outcome: .noElement)) }
        AXUIElementSetMessagingTimeout(element, messagingTimeout)

        let role = string(element, kAXRoleAttribute) ?? ""
        steps.append("role=\(role.isEmpty ? "none" : role)")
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
