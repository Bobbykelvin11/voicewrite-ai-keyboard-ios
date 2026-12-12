import Foundation
import AVFoundation
import Speech
import UIKit

/// Thread-safe holder so the audio tap never touches main-actor state.
final class RequestBox {
    private let lock = NSLock()
    private var _req: SFSpeechAudioBufferRecognitionRequest?
    var req: SFSpeechAudioBufferRecognitionRequest? {
        get { lock.lock(); defer { lock.unlock() }; return _req }
        set { lock.lock(); _req = newValue; lock.unlock() }
    }
}

final class DictationManager: ObservableObject {
    @Published var isRecording = false
    @Published var isPaused = false
    @Published var liveToKeyboard = false
    @Published var rawText = ""
    @Published var cleanText = ""
    @Published var livePartial = ""
    @Published var lastFinal = ""
    @Published var levels: [CGFloat] = Array(repeating: 0.05, count: 36)
    @Published var status = "Tap the mic and start talking"
    @Published var errorMessage: String?
    @Published var usedAI = false
    @Published var polishing = false

    static let locales: [(id: String, name: String)] = [
        ("en-NG", "🇳🇬 English (Nigeria)"), ("en-US", "🇺🇸 English (US)"), ("en-GB", "🇬🇧 English (UK)"),
        ("en-AU", "🇦🇺 English (Australia)"), ("en-ZA", "🇿🇦 English (South Africa)"), ("en-GH", "🇬🇭 English (Ghana)")
    ]
    static func localeName(_ id: String) -> String { locales.first { $0.id == id }?.name ?? id }

    static let nigerianHints = ["abeg", "wetin", "wahala", "oga", "sabi", "pikin", "jollof", "naira", "Lagos", "Abuja",
        "oya", "sha", "abi", "dey", "japa", "kpele", "biko", "comot", "chop", "una", "shey", "na", "how far", "no wahala",
        "Ikeja", "Lekki", "Port Harcourt", "Ibadan", "Enugu", "Kano", "egusi", "suya", "danfo", "okada", "Naija", "babe"]

    private let engine = AVAudioEngine()
    private let box = RequestBox()
    private let bridge = LiveBridge.shared
    private var recognizer: SFSpeechRecognizer?
    private var task: SFSpeechRecognitionTask?
    private var committed = ""
    private var partial = ""
    private var utterance: Int64 = 0
    private var lastPartialChange = Date()
    private var lastSpeech = Date()
    private var finals: [LiveFinal] = []
    private var ticker: Timer?
    private var tickCount = 0
    private var lastCommandTS: Double = 0

    init() {
        bridge.observe(LiveBridge.toggleListening) { [weak self] in self?.toggleLive() }
        bridge.observe(LiveBridge.command) { [weak self] in self?.handleCommand() }
        NotificationCenter.default.addObserver(self, selector: #selector(interruption(_:)), name: AVAudioSession.interruptionNotification, object: nil)
        LocalVoiceServer.shared.route = { [weak self] method, path, query in
            self?.handleLocal(method, path, query) ?? ["ok": false, "alive": true]
        }
        LocalVoiceServer.shared.start()
    }

    // MARK: Localhost bridge (works even when the signer stripped the App Group)

    func handleLocal(_ method: String, _ path: String, _ q: [String: String]) -> [String: Any] {
        switch path {
        case "/status", "/":
            break
        case "/start", "/resume":
            startFromKeyboard()
        case "/stop", "/pause":
            pause()
        case "/toggle":
            if isRecording && !isPaused { pause() } else { startFromKeyboard() }
        case "/end":
            stop()
        case "/ack":
            if let id = Int64(q["id"] ?? "") {
                finals.removeAll { $0.id <= id }
                writeLive()
            }
        default:
            return ["ok": false, "alive": true, "error": "unknown endpoint"]
        }
        return statusDict()
    }

    private func startFromKeyboard() {
        lastSpeech = Date()
        if isRecording {
            if !liveToKeyboard { liveToKeyboard = true }
            if isPaused { resume() } else { writeLive() }
            return
        }
        // Cold start from the background only works if permissions were already granted.
        guard SFSpeechRecognizer.authorizationStatus() == .authorized else { return }
        begin(live: true)
    }

    func statusDict() -> [String: Any] {
        [
            "ok": true,
            "alive": true,
            "warm": isRecording,
            "listening": isRecording && !isPaused,
            "utteranceId": String(utterance),
            "partial": partial,
            "finalized": finals.map { ["id": String($0.id), "text": $0.text, "ts": $0.ts] as [String: Any] },
            "heartbeat": Date().timeIntervalSince1970,
            "appGroup": bridge.available,
            "locale": SharedStore.shared.localeID,
            "error": errorMessage ?? ""
        ]
    }

    // MARK: Permissions

    func requestPermissions() async -> Bool {
        let speech: Bool = await withCheckedContinuation { c in
            SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) }
        }
        let mic: Bool = await withCheckedContinuation { c in
            AVAudioSession.sharedInstance().requestRecordPermission { c.resume(returning: $0) }
        }
        return speech && mic
    }

    // MARK: Public controls

    func toggle() { isRecording ? stop() : start(live: false) }

    /// live = true streams every word straight into VoiceWrite Keyboard in whatever app you go back to.
    func start(live: Bool) {
        if isRecording {
            if live && !liveToKeyboard { liveToKeyboard = true; writeLive() }
            if isPaused { resume() }
            return
        }
        errorMessage = nil
        Task {
            let ok = await requestPermissions()
            await MainActor.run {
                if ok { self.begin(live: live) } else {
                    self.errorMessage = "Allow Microphone and Speech Recognition for VoiceWrite AI in iPhone Settings."
                }
            }
        }
    }

    func toggleLive() {
        guard isRecording else { return }
        isPaused ? resume() : pause()
    }

    func pause() {
        guard isRecording, !isPaused else { return }
        finalizeUtterance(restart: false)
        isPaused = true
        status = "Paused — tap Mic on the keyboard to continue"
        writeLive()
    }

    func resume() {
        guard isRecording, isPaused else { return }
        isPaused = false
        lastSpeech = Date()
        try? AVAudioSession.sharedInstance().setActive(true)
        if !engine.isRunning { _ = installTapAndStart() }
        startTask()
        status = "Listening… (\(SharedStore.shared.localeID))"
        writeLive()
    }

    private func handleCommand() {
        guard let c = bridge.readCommand(), c.ts > lastCommandTS else { return }
        lastCommandTS = c.ts
        switch c.cmd {
        case "toggle": toggleLive()
        case "pause": pause()
        case "resume": if isRecording { resume() } else { start(live: true) }
        case "stop": stop()
        default: break
        }
    }

    // MARK: Engine

    private func begin(live: Bool) {
        let store = SharedStore.shared
        var rec = SFSpeechRecognizer(locale: Locale(identifier: store.localeID))
        if rec == nil || rec?.isAvailable == false { rec = SFSpeechRecognizer(locale: Locale(identifier: "en-US")) }
        guard let recognizer = rec, recognizer.isAvailable else {
            errorMessage = "Speech recognition is not available right now. Check your internet connection or try English (US)."
            return
        }
        self.recognizer = recognizer
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker, .allowBluetooth, .mixWithOthers])
            try session.setActive(true, options: .notifyOthersOnDeactivation)
        } catch {
            errorMessage = "Could not start the microphone: \(error.localizedDescription)"
            return
        }
        committed = ""; partial = ""; rawText = ""; cleanText = ""; livePartial = ""; usedAI = false
        liveToKeyboard = live
        guard installTapAndStart() else { return }
        isRecording = true
        isPaused = false
        lastSpeech = Date()
        startTask()
        status = "Listening… (\(store.localeID))"
        startTicker()
        writeLive()
    }

    private func installTapAndStart() -> Bool {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0 else { errorMessage = "No microphone input found."; return false }
        input.removeTap(onBus: 0)
        let box = self.box
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            box.req?.append(buffer)
            guard let ch = buffer.floatChannelData?[0] else { return }
            let n = Int(buffer.frameLength)
            var sum: Float = 0
            for i in stride(from: 0, to: n, by: 4) { sum += ch[i] * ch[i] }
            let rms = sqrt(sum / Float(max(1, n / 4)))
            let lvl = CGFloat(min(1, max(0.04, rms * 9)))
            DispatchQueue.main.async {
                guard let self = self, UIApplication.shared.applicationState == .active else { return }
                self.levels.removeFirst(); self.levels.append(lvl)
            }
        }
        engine.prepare()
        do { try engine.start() } catch {
            errorMessage = "Audio engine error: \(error.localizedDescription)"
            return false
        }
        return true
    }

    private func startTask() {
        guard let recognizer = recognizer, isRecording || !isPaused else { return }
        task?.cancel()
        let store = SharedStore.shared
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        req.taskHint = .dictation
        if #available(iOS 16.0, *) { req.addsPunctuation = true }
        if store.preferOnDevice && recognizer.supportsOnDeviceRecognition { req.requiresOnDeviceRecognition = true }
        req.contextualStrings = Array((store.vocabulary + store.snippets.map { $0.trigger } + DictationManager.nigerianHints).prefix(100))
        utterance = Int64(Date().timeIntervalSince1970 * 1000)
        let uid = utterance
        partial = ""
        box.req = req
        task = recognizer.recognitionTask(with: req) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self = self, uid == self.utterance, self.isRecording, !self.isPaused else { return }
                if let result = result {
                    let text = result.bestTranscription.formattedString
                    if text != self.partial {
                        self.partial = text
                        self.lastPartialChange = Date()
                        self.lastSpeech = Date()
                        self.updateText()
                        self.writeLive()
                    }
                    if result.isFinal { self.finalizeUtterance(restart: true) }
                } else if error != nil {
                    if self.partial.isEmpty {
                        // "No speech detected" etc. — just listen again.
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                            if uid == self.utterance && self.isRecording && !self.isPaused { self.startTask() }
                        }
                    } else {
                        self.finalizeUtterance(restart: true)
                    }
                }
            }
        }
    }

    /// Ends the current sentence: cleans it into proper English and hands it to the keyboard.
    private func finalizeUtterance(restart: Bool) {
        let text = partial.trimmingCharacters(in: .whitespacesAndNewlines)
        let uid = utterance
        utterance = 0 // ignore late callbacks from the old task
        box.req?.endAudio()
        task?.cancel()
        task = nil
        box.req = nil
        partial = ""
        if !text.isEmpty {
            committed += (committed.isEmpty ? "" : " ") + text
            updateText()
            var opts = DictationOptions.fromStore()
            opts.numberedLists = false
            let clean = WritingEngine.shared.processDictation(text, opts)
            if !clean.isEmpty {
                lastFinal = clean
                if liveToKeyboard {
                    finals.append(LiveFinal(id: uid, text: clean + " ", ts: Date().timeIntervalSince1970))
                    if finals.count > 20 { finals.removeFirst(finals.count - 20) }
                    if !bridge.available { mirrorToPasteboard(clean + " ") }
                }
            }
        }
        livePartial = ""
        writeLive()
        if restart && isRecording && !isPaused { startTask() }
    }

    private func mirrorToPasteboard(_ text: String) {
        let marker = String(Date().timeIntervalSince1970)
        UIPasteboard.general.setItems([["public.utf8-plain-text": text, LiveBridge.pasteMarker: Data(marker.utf8)]])
    }

    private func startTicker() {
        ticker?.invalidate()
        tickCount = 0
        ticker = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(ticker!, forMode: .common)
    }

    private func tick() {
        guard isRecording else { return }
        tickCount += 1
        // A short pause ends the sentence so it's cleaned and typed right away.
        if !isPaused, !partial.isEmpty, Date().timeIntervalSince(lastPartialChange) > 1.3 {
            finalizeUtterance(restart: true)
        }
        // Save battery: pause after 3 minutes of silence (session stays warm for the keyboard).
        if !isPaused, Date().timeIntervalSince(lastSpeech) > 180 { pause() }
        // End the background session after 15 minutes with no use.
        if isPaused, Date().timeIntervalSince(lastSpeech) > 900 { stop(); status = "Background mic ended after 15 minutes idle" }
        if tickCount % 4 == 0 { writeLive() } // heartbeat every second
    }

    private func updateText() {
        let raw = [committed, partial].filter { !$0.isEmpty }.joined(separator: " ")
        rawText = raw
        livePartial = partial
        cleanText = WritingEngine.shared.processDictation(raw, DictationOptions.fromStore())
    }

    private func writeLive() {
        guard liveToKeyboard || !isRecording else { return }
        var s = LiveState()
        s.sessionAlive = isRecording
        s.isListening = isRecording && !isPaused
        s.utteranceId = utterance
        s.partial = partial
        s.finals = finals
        s.heartbeat = Date().timeIntervalSince1970
        s.locale = SharedStore.shared.localeID
        bridge.write(s)
        bridge.post(LiveBridge.transcriptUpdated)
    }

    @objc private func interruption(_ n: Notification) {
        guard let raw = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        DispatchQueue.main.async {
            if type == .began {
                if self.isRecording { self.finalizeUtterance(restart: false) }
            } else if self.isRecording {
                try? AVAudioSession.sharedInstance().setActive(true)
                if !self.engine.isRunning { _ = self.installTapAndStart() }
                if !self.isPaused { self.startTask() }
            }
        }
    }

    func stop() {
        guard isRecording else { return }
        finalizeUtterance(restart: false)
        isRecording = false
        isPaused = false
        ticker?.invalidate(); ticker = nil
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        updateText()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        status = cleanText.isEmpty ? "Didn't catch that — try again" : "Done ✓ Clean English ready"
        levels = Array(repeating: 0.05, count: 36)
        writeLive()
        if !cleanText.isEmpty {
            SharedStore.shared.addHistory(HistoryItem(kind: liveToKeyboard ? "Live dictation" : "Dictation", original: rawText, result: cleanText))
        }
    }

    /// Optional tone preset / AI polish after dictation.
    func applyTone(_ style: RewriteStyle?) async {
        guard !cleanText.isEmpty else { return }
        await MainActor.run { polishing = true }
        let base = cleanText
        var result = base
        var ai = false
        if let style = style {
            let r = await AIClient.rewrite(base, style: style)
            result = r.text; ai = r.usedAI
        } else if SharedStore.shared.aiConfigured {
            let r = await AIClient.rewrite(rawText, style: .cleanEnglish)
            result = r.text; ai = r.usedAI
        }
        await MainActor.run {
            self.cleanText = result
            self.usedAI = ai
            self.polishing = false
        }
    }

    func sendToKeyboard() {
        SharedStore.shared.setPending(cleanText)
        copyToClipboard(cleanText)
    }
}
