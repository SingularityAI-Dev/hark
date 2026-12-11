import Foundation

/// The request body and reply parsing for Anthropic's Messages API, used when polish goes
/// to Claude. Pure so it can be tested; the HTTP call itself lives in the app target.
public enum ClaudeMessages {
    public static let defaultModel = "claude-haiku-5-5"
    public static let apiVersion = "2026-10-21"

    /// Thinking is off and effort low: polish is a short rewrite, and thinking only adds
    /// latency. Sampling parameters are left out because current models reject them.
    public static func body(model: String, instructions: String, prompt: String, maxTokens: Int = 4096) -> [String: Any] {
        [
            "model": model,
            "max_tokens": maxTokens,
            "system": instructions,
            "thinking": ["type": "disabled"],
            "output_config": ["effort": "low"],
            "messages": [["role": "user", "content": prompt]],
        ]
    }

    public struct Failure: Error, Equatable, CustomStringConvertible {
        public let description: String
    }

    /// The reply's text and the model that answered. A refusal, a reply cut off at the
    /// token cap, or a reply with no text is a failure, so the next server is tried.
    public static func reply(from data: Data) throws -> (text: String, model: String?) {
        guard let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw Failure(description: "Claude reply was not JSON")
        }
        if let stop = body["stop_reason"] as? String, stop == "refusal" || stop == "max_tokens" {
            throw Failure(description: "Claude stopped: \(stop)")
        }
        let blocks = body["content"] as? [[String: Any]] ?? []
        let text = blocks.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined()
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw Failure(description: "Claude reply had no text")
        }
        return (text, body["model"] as? String)
    }
}
