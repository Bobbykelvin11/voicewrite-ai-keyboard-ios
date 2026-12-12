import SwiftUI

struct HistorySetupView: View {
    @State private var section = 0
    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                Picker("", selection: $section) {
                    Text("History").tag(0)
                    Text("Keyboard setup").tag(1)
                    Text("Settings").tag(2)
                }
                .pickerStyle(.segmented)
                .padding()
                switch section {
                case 0: HistoryList()
                case 1: SetupGuide()
                default: SettingsForm()
                }
            }
            .navigationTitle("History & Setup")
        }
        .navigationViewStyle(.stack)
    }
}

struct HistoryList: View {
    @EnvironmentObject var state: AppState
    @State private var items: [HistoryItem] = SharedStore.shared.history
    var body: some View {
        List {
            if items.isEmpty {
                Text("Your dictations and rewrites will show up here.").foregroundColor(.secondary)
            }
            ForEach(items) { item in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(item.kind).font(.caption.weight(.bold)).foregroundColor(Brand.accent)
                        Spacer()
                        Text(item.date, style: .relative).font(.caption2).foregroundColor(.secondary)
                    }
                    Text(item.result).font(.subheadline).lineLimit(4)
                    if item.original != item.result {
                        Text(item.original).font(.caption).foregroundColor(.secondary).lineLimit(2)
                    }
                    HStack(spacing: 14) {
                        Button { copyToClipboard(item.result) } label: { Label("Copy", systemImage: "doc.on.doc") }
                        Button { SharedStore.shared.setPending(item.result); copyToClipboard(item.result) } label: { Label("To keyboard", systemImage: "keyboard") }
                        Button { state.editorText = item.result; state.tab = 1 } label: { Label("Edit", systemImage: "pencil") }
                    }
                    .font(.caption).buttonStyle(.borderless)
                }
                .padding(.vertical, 4)
            }
            .onDelete { idx in items.remove(atOffsets: idx); SharedStore.shared.history = items }
            if !items.isEmpty {
                Button("Clear all history", role: .destructive) { items = []; SharedStore.shared.history = [] }
            }
        }
        .onAppear { items = SharedStore.shared.history }
    }
}

struct SetupGuide: View {
    var body: some View {
        List {
            Section(header: Text("Add VoiceWrite Keyboard")) {
                step(1, "Open iPhone Settings › General › Keyboard › Keyboards.")
                step(2, "Tap “Add New Keyboard…” and choose VoiceWrite AI.")
                step(3, "Tap VoiceWrite AI again and turn on “Allow Full Access” (needed for the mic button, shared dictionary, clipboard, haptics and the optional AI booster).")
                step(4, "In any app, hold 🌐 and pick VoiceWrite AI.")
                Button { if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) } } label: {
                    Label("Open Settings", systemImage: "gear")
                }
            }
            Section(header: Text("Live voice typing in any app")) {
                step(1, "Tap 🎙 on the keyboard. The first time, VoiceWrite AI opens and the mic goes LIVE.")
                step(2, "Tap ◀ at the top-left to go back to WhatsApp, Notes, Instagram… and keep talking.")
                step(3, "Your words type straight into the text box as you speak, then get cleaned into proper English when you pause.")
                step(4, "While the mic is warm, tap 🎙 (or ■ Stop) on the keyboard to pause/resume without leaving the app.")
            }
            Section(header: Text("In the keyboard")) {
                Text("• Top bar: 🎙 Mic, Reply (smart replies: Romantic, Flirty, Sweet, Friendly, Apology, Professional), Improve, Tones (Romantic, Flirty, Sweet, Friendly, Casual, Funny, Apologetic, Confident, Professional, Clean English)\n• Suggestion bar with autocorrect on space (backspace undoes it), grammar chips and “Fix all”\n• Snippets drawer and typed shortcuts\n• Emoji, accents (hold a vowel), space-bar cursor (slide on space), double-space full stop, caps lock (double-tap shift)")
                    .font(.footnote)
            }
            Section(header: Text("Status")) {
                Label(SharedStore.shared.usingAppGroup ? "App Group active — app and keyboard share data" : "App Group missing — sign with an App Group-capable profile, or rely on clipboard hand-off",
                      systemImage: SharedStore.shared.usingAppGroup ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundColor(SharedStore.shared.usingAppGroup ? .green : .orange)
                    .font(.footnote)
            }
        }
    }

    private func step(_ n: Int, _ t: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(n)").font(.caption.weight(.bold)).foregroundColor(.white)
                .frame(width: 22, height: 22).background(Circle().fill(Brand.accent))
            Text(t).font(.subheadline)
        }
    }
}

struct SettingsForm: View {
    @AppStorage("dictationLocale", store: SharedStore.shared.defaults) var locale = "en-NG"
    @AppStorage("dictationStyle", store: SharedStore.shared.defaults) var style = DictationStyle.polished.rawValue
    @AppStorage("preferOnDevice", store: SharedStore.shared.defaults) var onDevice = false
    @AppStorage("autoSendAfterStop", store: SharedStore.shared.defaults) var autoSend = false
    @AppStorage("pidginToEnglish", store: SharedStore.shared.defaults) var pidgin = true
    @AppStorage("removeFillers", store: SharedStore.shared.defaults) var fillers = true
    @AppStorage("autoPunctuation", store: SharedStore.shared.defaults) var autoPunct = true
    @AppStorage("autoGrammar", store: SharedStore.shared.defaults) var grammar = true
    @AppStorage("spokenPunctuation", store: SharedStore.shared.defaults) var spoken = true
    @AppStorage("numberedLists", store: SharedStore.shared.defaults) var lists = true
    @AppStorage("selfCorrections", store: SharedStore.shared.defaults) var corrections = true
    @AppStorage("autoInsert", store: SharedStore.shared.defaults) var autoInsert = true
    @AppStorage("haptics", store: SharedStore.shared.defaults) var haptics = true
    @AppStorage("keyClicks", store: SharedStore.shared.defaults) var clicks = true
    @AppStorage("autoCapitalize", store: SharedStore.shared.defaults) var autoCap = true
    @AppStorage("doubleSpacePeriod", store: SharedStore.shared.defaults) var doubleSpace = true
    @AppStorage("aiEnabled", store: SharedStore.shared.defaults) var aiEnabled = false
    @AppStorage("aiBaseURL", store: SharedStore.shared.defaults) var aiURL = "https://api.groq.com/openai/v1"
    @AppStorage("aiKey", store: SharedStore.shared.defaults) var aiKey = ""
    @AppStorage("aiModel", store: SharedStore.shared.defaults) var aiModel = "llama-3.1-8b-instant"
    @State private var testResult = ""
    @State private var testing = false

    var body: some View {
        Form {
            Section(header: Text("Dictation")) {
                Picker("Accent / language", selection: $locale) {
                    ForEach(DictationManager.locales.map { $0.id }, id: \.self) { Text(DictationManager.localeName($0)).tag($0) }
                }
                Picker("Writing style", selection: $style) {
                    ForEach(DictationStyle.allCases) { Text($0.rawValue).tag($0.rawValue) }
                }
                Text(DictationStyle(rawValue: style)?.blurb ?? "").font(.caption).foregroundColor(.secondary)
                Toggle("Nigerian Pidgin → clean English", isOn: $pidgin)
                Toggle("Remove filler words & stutters", isOn: $fillers)
                Toggle("Understand self-corrections (“actually…”, “scratch that”)", isOn: $corrections)
                Toggle("Spoken punctuation (“comma”, “new line”)", isOn: $spoken)
                Toggle("“First… second…” → numbered list", isOn: $lists)
                Toggle("Auto-punctuation & capitals", isOn: $autoPunct)
                Toggle("Auto-fix grammar", isOn: $grammar)
                Toggle("Prefer on-device (offline) recognition", isOn: $onDevice)
                Toggle("Always send to keyboard after stop", isOn: $autoSend)
            }
            Section(header: Text("Keyboard")) {
                Toggle("Auto-insert dictation when I return", isOn: $autoInsert)
                Toggle("Haptic feedback", isOn: $haptics)
                Toggle("Key click sounds", isOn: $clicks)
                Toggle("Auto-capitalization", isOn: $autoCap)
                Toggle("Double-space types a full stop", isOn: $doubleSpace)
            }
            Section(header: Text("AI booster (optional, free)"),
                    footer: Text("Everything works offline without this. Turn it on to send rewrites to any OpenAI-compatible server — e.g. a free Groq or OpenRouter key, or Ollama/LM Studio running on your own computer. Your text only goes to the server you enter.")) {
                Toggle("Use AI booster", isOn: $aiEnabled)
                Menu("Fill from a free preset") {
                    ForEach(0..<AIClient.presets.count, id: \.self) { i in
                        Button(AIClient.presets[i].name) { aiURL = AIClient.presets[i].url; aiModel = AIClient.presets[i].model }
                    }
                }
                TextField("Base URL", text: $aiURL).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                SecureField("API key (blank for local servers)", text: $aiKey)
                TextField("Model", text: $aiModel).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button {
                    testing = true
                    Task {
                        let r = await AIClient.test()
                        await MainActor.run { testResult = r; testing = false }
                    }
                } label: { HStack { Text("Test connection"); if testing { ProgressView() } } }
                if !testResult.isEmpty { Text(testResult).font(.footnote) }
            }
            Section(header: Text("Privacy")) {
                Text("Speech is transcribed by Apple's speech recognizer (on-device when supported). VoiceWrite AI has no account, no analytics and no servers. Spelling, grammar, tone, Pidgin cleanup and rewrites run on your iPhone.")
                    .font(.footnote).foregroundColor(.secondary)
            }
        }
    }
}
