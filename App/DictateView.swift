import SwiftUI

struct DictateView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var dm: DictationManager
    @AppStorage("dictationLocale", store: SharedStore.shared.defaults) var locale = "en-NG"
    @AppStorage("dictationStyle", store: SharedStore.shared.defaults) var style = DictationStyle.polished.rawValue
    @AppStorage("pidginToEnglish", store: SharedStore.shared.defaults) var pidgin = true
    @AppStorage("removeFillers", store: SharedStore.shared.defaults) var fillers = true
    @AppStorage("autoGrammar", store: SharedStore.shared.defaults) var grammar = true
    @AppStorage("spokenPunctuation", store: SharedStore.shared.defaults) var spoken = true
    @AppStorage("tonePreference", store: SharedStore.shared.defaults) var tone = "None"
    @AppStorage("autoSendAfterStop", store: SharedStore.shared.defaults) var autoSend = false
    @State private var sentBanner = false
    @State private var pulse = false
    @State private var translateResult: String?
    @State private var translateError: String?

    static let tonePresets: [(String, RewriteStyle?)] = [("None", nil), ("Professional", .professional), ("Friendly", .friendly),
                                                         ("Shorter", .concise), ("Confident", .confident)]

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 16) {
                    if dm.isRecording && dm.liveToKeyboard { liveBanner }
                    if !LiveBridge.shared.available {
                        Label("App Group missing — keep App Groups enabled when you sign for instant live typing. Using clipboard hand-off for now.", systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote).foregroundColor(.orange).card()
                    }
                    controls
                    micSection
                    if let e = dm.errorMessage {
                        Text(e).font(.footnote).foregroundColor(.red).card()
                    }
                    if !dm.rawText.isEmpty || !dm.cleanText.isEmpty { results }
                    if sentBanner { banner }
                    tips
                }
                .padding()
            }
            .navigationTitle("VoiceWrite AI")
        }
        .navigationViewStyle(.stack)
        .onChange(of: state.startToken) { _ in
            dm.start(live: state.launchedFromKeyboard)
            state.launchedFromKeyboard = false
        }
        .onChange(of: dm.isRecording) { rec in
            if !rec && !dm.cleanText.isEmpty { afterStop() }
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Picker("Accent", selection: $locale) {
                    ForEach(DictationManager.locales.map { $0.id }, id: \.self) { id in Text(DictationManager.localeName(id)).tag(id) }
                }
                .pickerStyle(.menu)
                Spacer()
                Picker("Style", selection: $style) {
                    ForEach(DictationStyle.allCases) { Text($0.rawValue).tag($0.rawValue) }
                }
                .pickerStyle(.menu)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ToggleChip(title: "Pidgin → Clean English", icon: "globe.europe.africa", isOn: $pidgin)
                    ToggleChip(title: "Remove fillers", icon: "wand.and.stars", isOn: $fillers)
                    ToggleChip(title: "Auto-grammar", icon: "checkmark.seal", isOn: $grammar)
                    ToggleChip(title: "Spoken punctuation", icon: "textformat", isOn: $spoken)
                }
            }
            HStack {
                Text("Tone").font(.subheadline.weight(.semibold))
                Picker("Tone", selection: $tone) {
                    ForEach(DictateView.tonePresets.map { $0.0 }, id: \.self) { Text($0).tag($0) }
                }.pickerStyle(.segmented)
            }
        }
        .card()
    }

    private var micSection: some View {
        VStack(spacing: 14) {
            HStack(alignment: .center, spacing: 3) {
                ForEach(Array(dm.levels.enumerated()), id: \.offset) { _, l in
                    Capsule().fill(dm.isRecording ? Brand.accent : Color.gray.opacity(0.35))
                        .frame(width: 4, height: max(4, l * 60))
                }
            }
            .frame(height: 64)
            .animation(.easeOut(duration: 0.08), value: dm.levels)

            Button { dm.toggle() } label: {
                ZStack {
                    Circle().fill(dm.isRecording ? AnyShapeStyle(Color.red) : AnyShapeStyle(Brand.gradient))
                        .frame(width: 110, height: 110)
                        .shadow(color: (dm.isRecording ? Color.red : Brand.accent).opacity(0.45), radius: pulse ? 22 : 8)
                    Image(systemName: dm.isRecording ? "stop.fill" : "mic.fill")
                        .font(.system(size: 44, weight: .bold)).foregroundColor(.white)
                }
                .scaleEffect(dm.isRecording && pulse ? 1.06 : 1)
            }
            .buttonStyle(.plain)
            .onAppear { withAnimation(.easeInOut(duration: 0.9).repeatForever()) { pulse.toggle() } }
            Text(dm.status).font(.subheadline).foregroundColor(.secondary)
            if !dm.isRecording {
                Button { dm.start(live: true) } label: {
                    Label("Start live keyboard typing", systemImage: "keyboard.badge.waveform")
                }
                .buttonStyle(.bordered)
                .font(.footnote)
            }
        }
        .frame(maxWidth: .infinity)
        .card()
    }

    private var results: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !dm.rawText.isEmpty {
                Text("What you said").font(.caption.weight(.semibold)).foregroundColor(.secondary)
                Text(dm.rawText).font(.callout).foregroundColor(.secondary)
            }
            HStack {
                Text(dm.usedAI ? "Clean English · AI" : "Clean English").font(.caption.weight(.semibold)).foregroundColor(Brand.accent)
                Spacer()
                if dm.polishing { ProgressView() }
                let t = WritingEngine.shared.detectTone(dm.cleanText)
                Text(t.tone.emoji + " " + t.tone.rawValue).font(.caption).padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Capsule().fill(Brand.accent.opacity(0.12)))
            }
            TextEditor(text: $dm.cleanText)
                .frame(minHeight: 120)
                .font(.body)
                .scrollContentBackground(.hidden)
            if let tr = translateResult {
                Text(tr).font(.callout).padding(10).background(RoundedRectangle(cornerRadius: 10).fill(Color.blue.opacity(0.08)))
            }
            if let te = translateError { Text(te).font(.caption).foregroundColor(.orange) }
            HStack(spacing: 10) {
                Button { dm.sendToKeyboard(); withAnimation { sentBanner = true } } label: {
                    Label("Send to Keyboard", systemImage: "keyboard.badge.ellipsis").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                Button { copyToClipboard(dm.cleanText) } label: { Image(systemName: "doc.on.doc") }.buttonStyle(.bordered)
                ShareLink(item: dm.cleanText) { Image(systemName: "square.and.arrow.up") }.buttonStyle(.bordered)
                Menu {
                    Button("Open in Write tab") { state.editorText = dm.cleanText; state.tab = 1 }
                    ForEach(RewriteStyle.allCases) { st in
                        Button(st.rawValue) { Task { await dm.applyTone(st) } }
                    }
                    Menu("Translate (AI booster)") {
                        ForEach(["French", "Spanish", "Yoruba", "Igbo", "Hausa", "German", "Portuguese", "Arabic", "Chinese"], id: \.self) { lang in
                            Button(lang) { translate(lang) }
                        }
                    }
                } label: { Image(systemName: "sparkles") }.buttonStyle(.bordered)
            }
        }
        .card()
    }

    private var liveBanner: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Circle().fill(dm.isPaused ? Color.orange : Color.red).frame(width: 12, height: 12)
                    .opacity(pulse || dm.isPaused ? 1 : 0.35)
                Text(dm.isPaused ? "Mic is PAUSED" : "Mic is LIVE").font(.headline)
                Spacer()
                Button(dm.isPaused ? "Resume" : "Pause") { dm.toggleLive() }.buttonStyle(.bordered)
            }
            Text("Mic is ON — tap ◀ WhatsApp (or your app) at top-left. From now on, tapping Mic stays right inside WhatsApp!")
                .font(.subheadline.weight(.semibold))
            Text("Your words type straight into the keyboard as you talk. The background mic stays ready for 15 minutes of no use.")
                .font(.footnote).foregroundColor(.secondary)
            Button(role: .destructive) { dm.stop() } label: {
                Label("End Background Session", systemImage: "stop.circle.fill").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent).tint(.red)
            if !dm.livePartial.isEmpty {
                Text(dm.livePartial).font(.callout).foregroundColor(.secondary).lineLimit(3)
            } else if !dm.lastFinal.isEmpty {
                Text("Last typed: " + dm.lastFinal).font(.callout).foregroundColor(.secondary).lineLimit(3)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16).fill(Color.red.opacity(0.10)))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.red.opacity(0.4), lineWidth: 1))
    }

    private var banner: some View {
        HStack(alignment: .top) {
            Image(systemName: "checkmark.circle.fill").foregroundColor(.green)
            VStack(alignment: .leading, spacing: 4) {
                Text("Ready in your keyboard").font(.subheadline.weight(.semibold))
                Text("Go back to your app (tap ◀ at the top-left). VoiceWrite Keyboard inserts it automatically, or tap “Paste dictation”. It's also on your clipboard.")
                    .font(.footnote).foregroundColor(.secondary)
            }
        }
        .card()
    }

    private var tips: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Voice tricks").font(.subheadline.weight(.semibold))
            Group {
                Text("• Say “comma”, “full stop”, “question mark”, “new line”.")
                Text("• Correct yourself: “Friday at 3pm, actually 4pm” → “Friday at 4pm”.")
                Text("• “scratch that” deletes what you just said.")
                Text("• Say “first … second … third …” to get a numbered list.")
                Text("• Speak Pidgin freely: “abeg I dey come” → “Please, I am coming.”")
            }
            .font(.footnote).foregroundColor(.secondary)
        }
        .card()
    }

    private func afterStop() {
        if dm.liveToKeyboard { return } // already typed live into the keyboard
        Task {
            let preset = DictateView.tonePresets.first { $0.0 == tone }?.1
            if preset != nil || SharedStore.shared.aiConfigured { await dm.applyTone(preset) }
            await MainActor.run {
                if autoSend {
                    dm.sendToKeyboard()
                    withAnimation { sentBanner = true }
                }
            }
        }
    }

    private func translate(_ lang: String) {
        translateError = nil
        Task {
            do {
                let r = try await AIClient.translate(dm.cleanText, to: lang)
                await MainActor.run { translateResult = r }
            } catch {
                await MainActor.run { translateError = error.localizedDescription }
            }
        }
    }
}

struct ToggleChip: View {
    let title: String
    let icon: String
    @Binding var isOn: Bool
    var body: some View {
        Button { isOn.toggle() } label: {
            Label(title, systemImage: isOn ? "checkmark.circle.fill" : icon)
                .font(.footnote.weight(.semibold))
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(Capsule().fill(isOn ? Brand.accent.opacity(0.16) : Color(.tertiarySystemFill)))
                .foregroundColor(isOn ? Brand.accent : .primary)
        }
        .buttonStyle(.plain)
    }
}
