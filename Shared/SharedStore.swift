import Foundation

/// Settings and data shared between the VoiceWrite AI app and its keyboard.
/// Uses the App Group container when the entitlement is present and silently
/// falls back to standard UserDefaults when the app is sideloaded without it.
public struct HistoryItem: Codable, Identifiable, Equatable {
    public var id: UUID
    public var date: Date
    public var kind: String      // "Dictation" or "Rewrite"
    public var original: String
    public var result: String

    public init(kind: String, original: String, result: String) {
        self.id = UUID(); self.date = Date(); self.kind = kind
        self.original = original; self.result = result
    }
}

public struct Snippet: Codable, Identifiable, Equatable {
    public var id: UUID
    public var trigger: String
    public var expansion: String
    public init(trigger: String, expansion: String) {
        self.id = UUID(); self.trigger = trigger; self.expansion = expansion
    }
}

public enum DictationStyle: String, CaseIterable, Codable, Identifiable {
    case polished = "Polished", casual = "Casual", notes = "Notes", verbatim = "Verbatim"
    public var id: String { rawValue }
    public var blurb: String {
        switch self {
        case .polished: return "Clean sentences, grammar fixed, proper punctuation."
        case .casual: return "Relaxed and chatty, light cleanup."
        case .notes: return "Short note-style lines without padding."
        case .verbatim: return "Exactly what you said, word for word."
        }
    }
}

public final class SharedStore {
    public static let appGroup = "group.com.bobbymedia.voicewriteai"
    public static let shared = SharedStore()

    public let defaults: UserDefaults
    public let usingAppGroup: Bool

    private init() {
        #if os(iOS)
        if let g = UserDefaults(suiteName: SharedStore.appGroup),
           FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: SharedStore.appGroup) != nil {
            defaults = g; usingAppGroup = true
        } else {
            defaults = .standard; usingAppGroup = false
        }
        #else
        defaults = .standard; usingAppGroup = false
        #endif
        registerDefaults()
    }

    private func registerDefaults() {
        defaults.register(defaults: [
            K.pidginToEnglish: true,
            K.removeFillers: true,
            K.autoPunctuation: true,
            K.autoGrammar: true,
            K.spokenPunctuation: true,
            K.numberedLists: true,
            K.selfCorrections: true,
            K.locale: "en-NG",
            K.tone: "None",
            K.style: DictationStyle.polished.rawValue,
            K.preferOnDevice: false,
            K.autoInsert: true,
            K.haptics: true,
            K.keyClicks: true,
            K.autoCapitalize: true,
            K.doubleSpacePeriod: true,
            K.aiEnabled: false,
            K.aiBaseURL: "https://api.groq.com/openai/v1",
            K.aiModel: "llama-3.1-8b-instant",
            K.autoSendAfterStop: false
        ])
    }

    enum K {
        static let pending = "pendingText", pendingDate = "pendingDate"
        static let history = "history", vocab = "vocabulary", snippets = "snippets"
        static let pidginToEnglish = "pidginToEnglish", removeFillers = "removeFillers"
        static let autoPunctuation = "autoPunctuation", autoGrammar = "autoGrammar"
        static let spokenPunctuation = "spokenPunctuation", numberedLists = "numberedLists"
        static let selfCorrections = "selfCorrections"
        static let locale = "dictationLocale", tone = "tonePreference", style = "dictationStyle"
        static let preferOnDevice = "preferOnDevice", autoInsert = "autoInsert"
        static let haptics = "haptics", keyClicks = "keyClicks", autoCapitalize = "autoCapitalize"
        static let doubleSpacePeriod = "doubleSpacePeriod"
        static let aiEnabled = "aiEnabled", aiBaseURL = "aiBaseURL", aiKey = "aiKey", aiModel = "aiModel"
        static let autoSendAfterStop = "autoSendAfterStop"
    }

    private func bool(_ k: String) -> Bool { defaults.bool(forKey: k) }
    private func set(_ v: Any?, _ k: String) { defaults.set(v, forKey: k) }

    // MARK: Toggles
    public var pidginToEnglish: Bool { get { bool(K.pidginToEnglish) } set { set(newValue, K.pidginToEnglish) } }
    public var removeFillers: Bool { get { bool(K.removeFillers) } set { set(newValue, K.removeFillers) } }
    public var autoPunctuation: Bool { get { bool(K.autoPunctuation) } set { set(newValue, K.autoPunctuation) } }
    public var autoGrammar: Bool { get { bool(K.autoGrammar) } set { set(newValue, K.autoGrammar) } }
    public var spokenPunctuation: Bool { get { bool(K.spokenPunctuation) } set { set(newValue, K.spokenPunctuation) } }
    public var numberedLists: Bool { get { bool(K.numberedLists) } set { set(newValue, K.numberedLists) } }
    public var selfCorrections: Bool { get { bool(K.selfCorrections) } set { set(newValue, K.selfCorrections) } }
    public var preferOnDevice: Bool { get { bool(K.preferOnDevice) } set { set(newValue, K.preferOnDevice) } }
    public var autoInsert: Bool { get { bool(K.autoInsert) } set { set(newValue, K.autoInsert) } }
    public var haptics: Bool { get { bool(K.haptics) } set { set(newValue, K.haptics) } }
    public var keyClicks: Bool { get { bool(K.keyClicks) } set { set(newValue, K.keyClicks) } }
    public var autoCapitalize: Bool { get { bool(K.autoCapitalize) } set { set(newValue, K.autoCapitalize) } }
    public var doubleSpacePeriod: Bool { get { bool(K.doubleSpacePeriod) } set { set(newValue, K.doubleSpacePeriod) } }
    public var autoSendAfterStop: Bool { get { bool(K.autoSendAfterStop) } set { set(newValue, K.autoSendAfterStop) } }

    public var localeID: String { get { defaults.string(forKey: K.locale) ?? "en-NG" } set { set(newValue, K.locale) } }
    public var tonePreference: String { get { defaults.string(forKey: K.tone) ?? "None" } set { set(newValue, K.tone) } }
    public var dictationStyle: DictationStyle {
        get { DictationStyle(rawValue: defaults.string(forKey: K.style) ?? "") ?? .polished }
        set { set(newValue.rawValue, K.style) }
    }

    // MARK: AI endpoint (optional, any OpenAI-compatible server)
    public var aiEnabled: Bool { get { bool(K.aiEnabled) } set { set(newValue, K.aiEnabled) } }
    public var aiBaseURL: String { get { defaults.string(forKey: K.aiBaseURL) ?? "" } set { set(newValue, K.aiBaseURL) } }
    public var aiKey: String { get { defaults.string(forKey: K.aiKey) ?? "" } set { set(newValue, K.aiKey) } }
    public var aiModel: String { get { defaults.string(forKey: K.aiModel) ?? "" } set { set(newValue, K.aiModel) } }
    public var aiConfigured: Bool { aiEnabled && !aiBaseURL.trimmingCharacters(in: .whitespaces).isEmpty && !aiModel.isEmpty }

    // MARK: Dictation hand-off (app -> keyboard)
    public func setPending(_ text: String) {
        set(text, K.pending); set(Date().timeIntervalSince1970, K.pendingDate)
    }
    public var pendingText: String? {
        guard let t = defaults.string(forKey: K.pending), !t.isEmpty else { return nil }
        let age = Date().timeIntervalSince1970 - defaults.double(forKey: K.pendingDate)
        return age < 600 ? t : nil
    }
    public var pendingIsFresh: Bool {
        pendingText != nil && Date().timeIntervalSince1970 - defaults.double(forKey: K.pendingDate) < 120
    }
    public func clearPending() { defaults.removeObject(forKey: K.pending) }

    // MARK: Collections
    private func load<T: Decodable>(_ k: String, _ t: T.Type) -> T? {
        guard let d = defaults.data(forKey: k) else { return nil }
        return try? JSONDecoder().decode(T.self, from: d)
    }
    private func save<T: Encodable>(_ v: T, _ k: String) {
        if let d = try? JSONEncoder().encode(v) { set(d, k) }
    }

    public var history: [HistoryItem] {
        get { load(K.history, [HistoryItem].self) ?? [] }
        set { save(Array(newValue.prefix(200)), K.history) }
    }
    public func addHistory(_ item: HistoryItem) {
        guard !item.result.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        var h = history; h.insert(item, at: 0); history = h
    }

    public var vocabulary: [String] {
        get { defaults.stringArray(forKey: K.vocab) ?? [] }
        set { set(Array(NSOrderedSet(array: newValue.filter { !$0.isEmpty })) as? [String] ?? newValue, K.vocab) }
    }

    public var snippets: [Snippet] {
        get {
            if let s = load(K.snippets, [Snippet].self) { return s }
            return [Snippet(trigger: "@sig", expansion: "Best regards,\nBobby"),
                    Snippet(trigger: "brb", expansion: "Be right back.")]
        }
        set { save(newValue, K.snippets) }
    }
}
