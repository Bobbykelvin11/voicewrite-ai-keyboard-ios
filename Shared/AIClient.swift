import Foundation

/// Optional AI booster: any free OpenAI-compatible endpoint (Groq, OpenRouter, local Ollama, LM Studio...).
/// Everything falls back to the on-device WritingEngine when it is off, offline or fails.
public enum AIClient {
    public struct AIError: LocalizedError {
        public let message: String
        public var errorDescription: String? { message }
    }

    public static let presets: [(name: String, url: String, model: String)] = [
        ("Groq (free key)", "https://api.groq.com/openai/v1", "llama-3.1-8b-instant"),
        ("OpenRouter (free models)", "https://openrouter.ai/api/v1", "meta-llama/llama-3.3-70b-instruct:free"),
        ("Ollama on your Wi-Fi", "http://192.168.1.10:11434/v1", "llama3.2"),
        ("LM Studio on your Wi-Fi", "http://192.168.1.10:1234/v1", "local-model")
    ]

    public static let systemPrompt = """
    You are VoiceWrite AI, a writing assistant inside a keyboard. The user often speaks Nigerian English or Nigerian Pidgin. \
    Always answer in clean, natural, proper English unless told otherwise. Output ONLY the final text, with no quotes, labels or explanations.
    """

    public static func complete(_ prompt: String, system: String = systemPrompt, store: SharedStore = .shared, timeout: TimeInterval = 25) async throws -> String {
        var base = store.aiBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        if !base.hasSuffix("/chat/completions") { base += "/chat/completions" }
        guard let url = URL(string: base) else { throw AIError(message: "The AI server URL is not valid.") }
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let key = store.aiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty { req.setValue("Bearer " + key, forHTTPHeaderField: "Authorization") }
        req.setValue("VoiceWrite AI", forHTTPHeaderField: "X-Title")
        let body: [String: Any] = [
            "model": store.aiModel,
            "temperature": 0.3,
            "messages": [["role": "system", "content": system], ["role": "user", "content": prompt]]
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AIError(message: "Server replied \(code) with unreadable data.")
        }
        if let err = json["error"] as? [String: Any], let msg = err["message"] as? String { throw AIError(message: msg) }
        guard code < 300,
              let choices = json["choices"] as? [[String: Any]],
              let msg = choices.first?["message"] as? [String: Any],
              let content = msg["content"] as? String else {
            throw AIError(message: "Server replied \(code) without a completion.")
        }
        var out = content.trimmingCharacters(in: .whitespacesAndNewlines)
        // Strip reasoning blocks some free models emit.
        if let r = out.range(of: "</think>") { out = String(out[r.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines) }
        if out.hasPrefix("\""), out.hasSuffix("\""), out.count > 1 { out = String(out.dropFirst().dropLast()) }
        return out
    }

    /// Rewrite using the AI endpoint when configured, otherwise the on-device engine.
    public static func rewrite(_ text: String, style: RewriteStyle, store: SharedStore = .shared) async -> (text: String, usedAI: Bool) {
        let engine = WritingEngine.shared
        let local = engine.rewrite(text, style: style, vocabulary: store.vocabulary)
        guard store.aiConfigured, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return (local, false) }
        var vocab = ""
        if !store.vocabulary.isEmpty { vocab = "\nAlways spell these names/terms exactly: " + store.vocabulary.prefix(40).joined(separator: ", ") }
        let prompt = style.instruction + vocab + "\n\nTEXT:\n" + text
        do {
            let out = try await complete(prompt)
            return out.isEmpty ? (local, false) : (out, true)
        } catch {
            return (local, false)
        }
    }

    public static func translate(_ text: String, to language: String, store: SharedStore = .shared) async throws -> String {
        guard store.aiConfigured else { throw AIError(message: "Translation uses your optional AI server. Add a free one in Setup > AI booster.") }
        return try await complete("Translate this into \(language). Output only the translation.\n\nTEXT:\n" + text)
    }

    public static func test(store: SharedStore = .shared) async -> String {
        do {
            let r = try await complete("Reply with exactly: VoiceWrite AI connected", store: store, timeout: 20)
            return "✅ " + r
        } catch {
            return "❌ " + error.localizedDescription
        }
    }
}
