import AppKit
import ApplicationServices
import HarkCore
import os

/// Reads what is on screen when a dictation starts. In Terminal it returns the names Claude
/// used, for that dictation only. In the Claude app and Chrome it only counts what could be
/// read (`ScreenProbe`). Screen text is never stored, logged or sent anywhere.
enum ScreenReader {
    /// A read that takes longer is thrown away whole: using part of it would make the result
    /// depend on timing.
    static let deadline = 150
    /// UTF-16 units from the end of the terminal text. Claude Code pads its rows with blanks,
    /// so this is a few screens.
    private static let tailLength = 24_000
    private static let log = Logger(subsystem: "dev.hark.app", category: "screen")

    @MainActor static func start(dictionary: [String], localeID: String) -> Task<ScreenContext, Never>? {
        guard let app = NSWorkspace.shared.frontmostApplication, let bundleID = app.bundleIdentifier else { return nil }
        let pid = app.processIdentifier
        if ScreenProbe.bundleIDs.contains(bundleID) {
            Task.detached(priority: .utility) { await ScreenProbe.shared.run(pid: pid, bundleID: bundleID) }
            return nil
        }
        guard bundleID == "com.apple.Terminal" else { return nil }
        return Task.detached(priority: .userInitiated) {
            let began = ContinuousClock.now
            let tail = terminalTail(pid: pid)
            let readTime = milliseconds(since: began)
            guard let tail, readTime <= deadline else {
                log.notice("screen read dropped after \(readTime) ms")
                return .empty
            }
            return await MainActor.run {
                let began = ContinuousClock.now
                let context = ScreenContext.claudeCode(tail, dictionary: dictionary) {
                    Dictation.isOrdinaryWord($0, localeID: localeID)
                }
                let markers = ScreenContext.markerCounts(tail)
                log.notice("screen read in \(readTime) ms, \(tail.count) characters, \(markers.claude) Claude and \(markers.speaker) speaker markers, \(context.confirmed.count) terms and \(context.names.count) names found in \(milliseconds(since: began)) ms")
                return context
            }
        }
    }

    private static func terminalTail(pid: pid_t) -> String? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.15)
        guard let focused = attribute(app, kAXFocusedUIElementAttribute), CFGetTypeID(focused) == AXUIElementGetTypeID()
        else { return nil }
        let element = focused as! AXUIElement
        AXUIElementSetMessagingTimeout(element, 0.15)
        guard attribute(element, kAXRoleAttribute) as? String == kAXTextAreaRole,
            let length = attribute(element, kAXNumberOfCharactersAttribute) as? Int, length > 0
        else { return nil }
        var range = CFRange(location: max(0, length - tailLength), length: min(length, tailLength))
        guard let value = AXValueCreate(.cfRange, &range) else { return nil }
        var text: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(
            element, kAXStringForRangeParameterizedAttribute as CFString, value, &text) == .success
        else { return nil }
        return text as? String
    }

    static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }
}

/// Measures whether the Claude app and Chrome let Hark read a window, in
/// `screen-probe-counts-2.json`: how many pieces of text, how long it took and whether Claude's
/// messages are marked apart from the speaker's. Numbers only, never text. Stops after
/// `maximumRuns` dictations in each app.
actor ScreenProbe {
    static let shared = ScreenProbe()
    private static let claude = "com.anthropic.claudefordesktop"
    static let bundleIDs: Set<String> = [claude, "com.google.Chrome"]
    private static let maximumRuns = 30
    private static let limit = Duration.seconds(1)
    /// Electron's documented switch for showing its text to other apps.
    private static let wakeAttribute = "AXManualAccessibility"

    struct Reading: Codable {
        var step: String
        var nodes = 0
        var texts = 0
        var characters = 0
        var milliseconds = 0
        var finished = true
        var speakerMarks = 0
        var claudeMarks = 0
        /// The app's own style names that look like message markers ("font-claude-message"),
        /// to learn how it tells the two sides apart. Part of the app's code, not its text.
        var styleNames: Set<String> = []
        /// How many elements of each kind were found, such as "AXGroup".
        var roles: [String: Int] = [:]
    }
    struct Run: Codable {
        var bundleID: String
        var readings: [Reading]
        /// What the app answered when asked to show its text (0 is success, see `AXError`),
        /// and whether the switch reads back as on.
        var wakeStatus: Int?
        var wakeReadsOn: Bool?
    }

    private let url = HarkPaths.supportFolder.appendingPathComponent("screen-probe-counts-2.json")

    private var busy = false

    private func load() -> [Run] {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode([Run].self, from: $0) } ?? []
    }

    func run(pid: pid_t, bundleID: String) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        var runs = load()
        guard runs.count(where: { $0.bundleID == bundleID }) < Self.maximumRuns else { return }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        var run = Run(bundleID: bundleID, readings: [Self.read(app, step: "asIs")])
        if bundleID == Self.claude, ScreenReader.attribute(app, Self.wakeAttribute) as? Bool != true {
            run.wakeStatus = Int(AXUIElementSetAttributeValue(app, Self.wakeAttribute as CFString, kCFBooleanTrue).rawValue)
            run.wakeReadsOn = ScreenReader.attribute(app, Self.wakeAttribute) as? Bool
            let woken = ContinuousClock.now
            for delay in [300, 1300, 3000, 6000] {
                try? await Task.sleep(until: woken + .milliseconds(delay))
                let reading = Self.read(app, step: "woken\(delay)ms")
                run.readings.append(reading)
                if reading.texts > 0, delay >= 1300 { break }
            }
            AXUIElementSetAttributeValue(app, Self.wakeAttribute as CFString, kCFBooleanFalse)
        }
        runs.append(run)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(runs) { try? data.write(to: url, options: .atomic) }
    }

    private static func read(_ app: AXUIElement, step: String) -> Reading {
        let began = ContinuousClock.now
        var reading = walk(app, step: step, began: began)
        reading.milliseconds = milliseconds(since: began)
        return reading
    }

    private static func walk(_ app: AXUIElement, step: String, began: ContinuousClock.Instant) -> Reading {
        var reading = Reading(step: step)
        guard let window = ScreenReader.attribute(app, kAXFocusedWindowAttribute), CFGetTypeID(window) == AXUIElementGetTypeID()
        else { return reading }
        let names = [kAXRoleAttribute, kAXChildrenAttribute, kAXValueAttribute, "AXDOMClassList", "AXDOMIdentifier"] as CFArray
        var stack = [window as! AXUIElement]
        while let element = stack.popLast() {
            guard ContinuousClock.now - began < limit else {
                reading.finished = false
                break
            }
            reading.nodes += 1
            var result: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(element, names, [], &result) == .success,
                let values = result as? [Any], values.count == 5
            else { continue }
            let styles = values[3] as? [String] ?? []
            if reading.styleNames.count < 40 {
                reading.styleNames.formUnion(styles.filter { style in
                    ["user", "human", "claude", "assistant", "message"].contains { style.lowercased().contains($0) }
                })
            }
            let marks = (styles + [values[4] as? String ?? ""]).joined(separator: " ").lowercased()
            if marks.contains("user-message") { reading.speakerMarks += 1 }
            if marks.contains("font-claude") || marks.contains("claude-response") { reading.claudeMarks += 1 }
            reading.roles[values[0] as? String ?? "unknown", default: 0] += 1
            switch values[0] as? String {
            case kAXStaticTextRole:
                reading.texts += 1
                reading.characters += (values[2] as? String)?.count ?? 0
            case kAXTextAreaRole, kAXTextFieldRole: break  // what the speaker is typing
            default: stack.append(contentsOf: values[1] as? [AXUIElement] ?? [])
            }
        }
        return reading
    }
}
