import Foundation
import HarkCore
import Security

/// A chat server used for polish instead of Apple's on-device model. Two kinds: Claude
/// (Anthropic's Messages API, when an Anthropic key is in the keychain) and an
/// OpenAI-compatible server such as FreeLLMAPI at http://localhost:3001/v1. Whatever is
/// dictated is sent to it, so it is only used when a key or URL is set.
///
/// Servers are tried in a fixed order, never raced: Claude first, then the OpenAI-compatible
/// server if Claude fails. The same request always goes down the same path.
struct PolishServer {
    enum Kind { case openAI, claude }

    var kind: Kind = .openAI
    var baseURL: URL
    var model: String
    var key: String?
    /// Tried in order when this server fails (error, refusal, timeout).
    var fallbacks: [PolishServer] = []

    /// Claude's own share of the time before the fallback gets a turn. Measured on
    /// 2026-12-11: this Mac's link has ~0.8 s round trips to api.anthropic.com, so a cold
    /// request (TCP + TLS + request) took 2.1-6.9 s and a 4 s cut-off threw away answers
    /// that were on their way. Warm requests take ~1.2 s.
    static let primaryTimeout: TimeInterval = 8

    /// Opens the connection to Anthropic while the user is still speaking, so the polish
    /// request after the key is released skips the TCP and TLS handshakes (about 1.5 s on
    /// this link). Sends no key and no text. Only when a Claude key is set.
    static func warmConnection() {
        guard ProcessInfo.processInfo.environment["HARK_ANTHROPIC"] != "off", Keychain.anthropicKey?.isEmpty == false,
              let url = URL(string: "https://api.anthropic.com/") else { return }
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.httpMethod = "HEAD"
        URLSession.shared.dataTask(with: request).resume()
    }

    /// The servers for one dictation. HARK_POLISH_URL, HARK_POLISH_MODEL and HARK_POLISH_KEY
    /// win when set (used by `make eval`), otherwise the snapshot's URL and model with the
    /// key from the keychain. Claude goes first when HARK_ANTHROPIC_KEY or the keychain has a
    /// key; HARK_ANTHROPIC=off leaves it out and HARK_ANTHROPIC_MODEL picks the model.
    /// Nil means Apple's model only.
    static func from(_ snapshot: DictationSnapshot) -> PolishServer? {
        let environment = ProcessInfo.processInfo.environment
        let address = environment["HARK_POLISH_URL"] ?? snapshot.polishServerURL ?? ""
        var openAI: PolishServer?
        if let url = URL(string: address.trimmingCharacters(in: .whitespaces)), url.scheme != nil {
            let model = environment["HARK_POLISH_MODEL"] ?? snapshot.polishServerModel ?? ""
            openAI = PolishServer(
                baseURL: url, model: model.isEmpty ? "gpt-oss-20b" : model,
                key: environment["HARK_POLISH_KEY"] ?? Keychain.polishServerKey)
        }
        guard environment["HARK_ANTHROPIC"] != "off",
              let claudeKey = environment["HARK_ANTHROPIC_KEY"] ?? Keychain.anthropicKey, !claudeKey.isEmpty
        else { return openAI }
        let model = environment["HARK_ANTHROPIC_MODEL"] ?? ""
        return PolishServer(
            kind: .claude, baseURL: URL(string: "https://api.anthropic.com/v1")!,
            model: model.isEmpty ? ClaudeMessages.defaultModel : model, key: claudeKey,
            fallbacks: openAI.map { [$0] } ?? [])
    }

    struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    /// The reply's text, and the model that answered (FreeLLMAPI may route a request to a
    /// different upstream than the one asked for). Falls through to the fallbacks in order.
    func complete(instructions: String, prompt: String, timeout: TimeInterval = 10) async throws -> (text: String, model: String?) {
        let began = Date()
        let own = fallbacks.isEmpty ? timeout : min(timeout, Self.primaryTimeout)
        do {
            return try await completeHere(instructions: instructions, prompt: prompt, timeout: own)
        } catch {
            var last = error
            for next in fallbacks {
                try Task.checkCancellation()
                let left = timeout - Date().timeIntervalSince(began)
                guard left > 0.5 else { break }
                do { return try await next.completeHere(instructions: instructions, prompt: prompt, timeout: left) }
                catch { last = error }
            }
            throw last
        }
    }

    private func completeHere(instructions: String, prompt: String, timeout: TimeInterval) async throws -> (text: String, model: String?) {
        switch kind {
        case .openAI: try await completeOpenAI(instructions: instructions, prompt: prompt, timeout: timeout)
        case .claude: try await completeClaude(instructions: instructions, prompt: prompt, timeout: timeout)
        }
    }

    private func completeClaude(instructions: String, prompt: String, timeout: TimeInterval) async throws -> (text: String, model: String?) {
        var request = URLRequest(url: baseURL.appendingPathComponent("messages"), timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(ClaudeMessages.apiVersion, forHTTPHeaderField: "anthropic-version")
        if let key, !key.isEmpty { request.setValue(key, forHTTPHeaderField: "x-api-key") }
        request.httpBody = try JSONSerialization.data(
            withJSONObject: ClaudeMessages.body(model: model, instructions: instructions, prompt: prompt))
        let (data, response) = try await withDeadline(timeout) { try await URLSession.shared.data(for: request) }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw Failure(description: "Claude answered HTTP \(status)") }
        return try ClaudeMessages.reply(from: data)
    }

    private func completeOpenAI(instructions: String, prompt: String, timeout: TimeInterval) async throws -> (text: String, model: String?) {
        var request = URLRequest(url: baseURL.appendingPathComponent("chat/completions"), timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let key, !key.isEmpty { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": model,
            "temperature": 0,
            // Reasoning models (Groq's gpt-oss) otherwise think for 2,000 tokens on a long
            // dictation, hit the output cap and return nothing usable: 10 s ceiling every time.
            "reasoning_effort": "low",
            "max_tokens": 4096,
            "messages": [
                ["role": "system", "content": instructions],
                ["role": "user", "content": prompt],
            ],
        ])

        let (data, response) = try await withDeadline(timeout) { try await URLSession.shared.data(for: request) }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw Failure(description: "polish server answered HTTP \(status)") }
        guard
            let body = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            let choices = body["choices"] as? [[String: Any]],
            let message = choices.first?["message"] as? [String: Any],
            let content = message["content"] as? String
        else { throw Failure(description: "polish server reply had no message") }
        return (content, body["model"] as? String)
    }
}

/// Wall-clock cap on one request. URLRequest's timeout only covers a silent connection; an
/// upstream that keeps the connection open can hold a reply far longer.
private func withDeadline<T: Sendable>(_ seconds: TimeInterval, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { group in
        group.addTask { try await work() }
        group.addTask {
            try await Task.sleep(for: .seconds(seconds))
            throw PolishServer.Failure(description: "no answer within \(Int(seconds)) s")
        }
        defer { group.cancelAll() }
        return try await group.next()!
    }
}

/// The polish API keys, kept in the login keychain rather than in preferences.
enum Keychain {
    private static func query(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "dev.hark.app",
            kSecAttrAccount as String: account,
        ]
    }

    /// The Anthropic key, entered by Rain with `security add-generic-password` (account
    /// anthropic-api-key). Read only: Hark never writes it.
    static var anthropicKey: String? { read("anthropic-api-key") }

    private static func read(_ account: String) -> String? {
        var item: CFTypeRef?
        var search = query(account)
        search[kSecReturnData as String] = true
        guard SecItemCopyMatching(search as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static let serverQuery = query("polish-server-key")

    static var polishServerKey: String? {
        get {
            var item: CFTypeRef?
            var search = serverQuery
            search[kSecReturnData as String] = true
            guard SecItemCopyMatching(search as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
            return String(data: data, encoding: .utf8)
        }
        set {
            SecItemDelete(serverQuery as CFDictionary)
            guard let newValue, !newValue.isEmpty else { return }
            var item = serverQuery
            item[kSecValueData as String] = Data(newValue.utf8)
            SecItemAdd(item as CFDictionary, nil)
        }
    }
}
