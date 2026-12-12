import Foundation
import AVFoundation
import Speech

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
    @Published var rawText = ""
    @Published var cleanText = ""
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
        "Ikeja", "Lekki", "Port Harcourt", "Ibadan", "Enugu", "Kano", "egusi", "suya", "danfo", "okada", "Naija"]

    private let engine = AVAudioEngine()
    private let box = RequestBox()
    private var recognizer: SFSpeechRecognizer?
    private var task: SFSpeechRecognitionTask?
    private var committed = ""
    private var partial = ""
    private var levelCounter = 0

    func requestPermissions() async -> Bool {
        let speech: Bool = await withCheckedContinuation { c in
            SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) }
        }
        let mic: Bool = await withCheckedContinuation { c in
            AVAudioSession.sharedInstance().requestRecordPermission { c.resume(returning: $0) }
        }
        return speech && mic
    }

    func toggle() { isRecording ? stop() : start() }

    func start() {
        guard !isRecording else { return }
        errorMessage = nil
        Task {
            let ok = await requestPermissions()
            await MainActor.run {
                if ok { self.begin() } else {
                    self.errorMessage = "Allow Microphone and Speech Recognition for VoiceWrite AI in iPhone Settings."
                }
            }
        }
    }

    private func begin() {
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
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.duckOthers, .defaultToSpeaker, .allowBluetooth])
            try session.setActive(true, options: .notifyOthersOnDeactivation)
        } catch {
            errorMessage = "Could not start the microphone: \(error.localizedDescription)"
            return
        }
        committed = ""; partial = ""; rawText = ""; cleanText = ""; usedAI = false
        startTask()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0 else { errorMessage = "No microphone input found."; return }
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
                guard let self = self else { return }
                self.levels.removeFirst(); self.levels.append(lvl)
            }
        }
        engine.prepare()
        do { try engine.start() } catch {
            errorMessage = "Audio engine error: \(error.localizedDescription)"
            return
        }
        isRecording = true
        status = "Listening… (\(store.localeID))"
    }

    private func startTask() {
        guard let recognizer = recognizer else { return }
        let store = SharedStore.shared
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        req.taskHint = .dictation
        if #available(iOS 16.0, *) { req.addsPunctuation = true }
        if store.preferOnDevice && recognizer.supportsOnDeviceRecognition { req.requiresOnDeviceRecognition = true }
        req.contextualStrings = Array((store.vocabulary + store.snippets.map { $0.trigger } + DictationManager.nigerianHints).prefix(100))
        box.req = req
        task = recognizer.recognitionTask(with: req) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self = self else { return }
                if let result = result {
                    self.partial = result.bestTranscription.formattedString
                    self.updateText()
                    if result.isFinal {
                        self.commitPartial()
                        if self.isRecording { self.startTask() } // keep listening past Apple's ~1 min limit
                    }
                } else if error != nil, self.isRecording {
                    self.commitPartial()
                    self.startTask()
                }
            }
        }
    }

    private func commitPartial() {
        let p = partial.trimmingCharacters(in: .whitespaces)
        if !p.isEmpty { committed += (committed.isEmpty ? "" : " ") + p }
        partial = ""
    }

    private func updateText() {
        let raw = [committed, partial].filter { !$0.isEmpty }.joined(separator: " ")
        rawText = raw
        cleanText = WritingEngine.shared.processDictation(raw, DictationOptions.fromStore())
    }

    func stop() {
        guard isRecording else { return }
        isRecording = false
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        box.req?.endAudio()
        task?.finish()
        box.req = nil
        commitPartial()
        updateText()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        status = cleanText.isEmpty ? "Didn't catch that — try again" : "Done ✓ Clean English ready"
        levels = Array(repeating: 0.05, count: 36)
        if !cleanText.isEmpty {
            SharedStore.shared.addHistory(HistoryItem(kind: "Dictation", original: rawText, result: cleanText))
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
