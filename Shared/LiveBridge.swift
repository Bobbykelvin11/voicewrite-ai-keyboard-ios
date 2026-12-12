import Foundation

/// One finished sentence of live dictation, already cleaned into proper English.
public struct LiveFinal: Codable, Equatable {
    public var id: Int64
    public var text: String
    public var ts: Double
    public init(id: Int64, text: String, ts: Double) { self.id = id; self.text = text; self.ts = ts }
}

/// Live voice state the app streams to the keyboard (atomic JSON file in the App Group container).
public struct LiveState: Codable {
    public var sessionAlive = false
    public var isListening = false
    public var utteranceId: Int64 = 0
    public var partial = ""
    public var finals: [LiveFinal] = []
    public var heartbeat: Double = 0
    public var locale = "en-NG"
    public init() {}
    public var heartbeatFresh: Bool { sessionAlive && Date().timeIntervalSince1970 - heartbeat < 5 }
}

/// App <-> keyboard bridge: shared-container JSON + Darwin notifications (no UserDefaults caching issues).
public final class LiveBridge {
    public static let shared = LiveBridge()

    public static let transcriptUpdated = "com.bobbymedia.voicewriteai.transcriptUpdated"
    public static let command = "com.bobbymedia.voicewriteai.command"
    public static let toggleListening = "com.bobbymedia.voicewriteai.toggleListening"
    public static let pasteMarker = "com.bobbymedia.voicewriteai.voice"

    public let container: URL?
    public var available: Bool { container != nil }
    private var handlers: [String: () -> Void] = [:]
    private var registered = Set<String>()

    private init() {
        #if os(iOS)
        container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: SharedStore.appGroup)
        #else
        container = nil
        #endif
    }

    private var stateURL: URL? { container?.appendingPathComponent("live-state.json") }
    private var commandURL: URL? { container?.appendingPathComponent("live-command.json") }

    public func write(_ s: LiveState) {
        guard let u = stateURL, let d = try? JSONEncoder().encode(s) else { return }
        try? d.write(to: u, options: .atomic)
    }

    public func read() -> LiveState? {
        guard let u = stateURL, let d = try? Data(contentsOf: u) else { return nil }
        return try? JSONDecoder().decode(LiveState.self, from: d)
    }

    public func post(_ name: String) {
        #if canImport(Darwin)
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFNotificationName(name as CFString), nil, nil, true)
        #endif
    }

    /// Commands from the keyboard: "toggle", "pause", "resume", "stop".
    public func sendCommand(_ cmd: String) {
        if let u = commandURL, let d = try? JSONSerialization.data(withJSONObject: ["cmd": cmd, "ts": Date().timeIntervalSince1970]) {
            try? d.write(to: u, options: .atomic)
        }
        post(LiveBridge.command)
    }

    public func readCommand() -> (cmd: String, ts: Double)? {
        guard let u = commandURL, let d = try? Data(contentsOf: u),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let c = j["cmd"] as? String, let t = j["ts"] as? Double else { return nil }
        return (c, t)
    }

    /// Handlers run on the main queue. Call from the main thread.
    public func observe(_ name: String, _ handler: @escaping () -> Void) {
        handlers[name] = handler
        guard !registered.contains(name) else { return }
        registered.insert(name)
        #if canImport(Darwin)
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                        Unmanaged.passUnretained(self).toOpaque(),
                                        { _, observer, cfName, _, _ in
                                            guard let observer = observer, let cfName = cfName else { return }
                                            let bridge = Unmanaged<LiveBridge>.fromOpaque(observer).takeUnretainedValue()
                                            let n = cfName.rawValue as String
                                            DispatchQueue.main.async { bridge.handlers[n]?() }
                                        },
                                        name as CFString, nil, .deliverImmediately)
        #endif
    }
}
