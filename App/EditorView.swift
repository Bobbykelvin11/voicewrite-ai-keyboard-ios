import SwiftUI

struct EditorView: View {
    @EnvironmentObject var state: AppState
    @State private var issues: [WritingIssue] = []
    @State private var dismissed: Set<String> = []
    @State private var rewriteResult: String?
    @State private var rewriteStyle: RewriteStyle?
    @State private var rewriting = false
    @State private var usedAI = false
    @State private var showReplies = false
    @FocusState private var focused: Bool
    private let engine = WritingEngine.shared

    private var visibleIssues: [WritingIssue] {
        issues.filter { !dismissed.contains(key($0)) }
    }
    private func key(_ i: WritingIssue) -> String { i.original + "→" + (i.replacement ?? "") + i.message }

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 14) {
                    editor
                    toneAndStats
                    rewritePills
                    if rewriting { ProgressView("Rewriting…").card() }
                    if let r = rewriteResult { rewriteCard(r) }
                    if showReplies { repliesCard }
                    issuesSection
                }
                .padding()
            }
            .navigationTitle("Write & Rewrite")
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { focused = false }
                }
            }
        }
        .navigationViewStyle(.stack)
        .task(id: state.editorText) {
            try? await Task.sleep(nanoseconds: 350_000_000)
            let text = state.editorText
            let vocab = SharedStore.shared.vocabulary
            issues = engine.check(text, vocabulary: vocab)
        }
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .topLeading) {
                if state.editorText.isEmpty {
                    Text("Type or paste a message, email or post… (Pidgin welcome — it will be cleaned into proper English)")
                        .foregroundColor(.secondary).padding(.top, 8).padding(.leading, 5)
                }
                TextEditor(text: $state.editorText)
                    .focused($focused)
                    .frame(minHeight: 180)
                    .scrollContentBackground(.hidden)
            }
            HStack {
                Button { if let s = UIPasteboard.general.string { state.editorText = s } } label: { Label("Paste", systemImage: "doc.on.clipboard") }
                Button { copyToClipboard(state.editorText) } label: { Label("Copy", systemImage: "doc.on.doc") }
                Spacer()
                Button(role: .destructive) { state.editorText = ""; rewriteResult = nil } label: { Image(systemName: "trash") }
            }
            .font(.footnote)
            .buttonStyle(.bordered)
        }
        .card()
    }

    private var toneAndStats: some View {
        let tone = engine.detectTone(state.editorText)
        let st = engine.stats(state.editorText)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(state.editorText.isEmpty ? "Tone detector" : tone.summary).font(.subheadline.weight(.semibold))
                Spacer()
                let fixable = visibleIssues.filter { $0.replacement != nil }
                if !fixable.isEmpty {
                    Button {
                        state.editorText = engine.apply(fixable, to: state.editorText)
                    } label: { Label("Fix all (\(fixable.count))", systemImage: "wand.and.stars") }
                    .buttonStyle(.borderedProminent).tint(Brand.accent2).font(.footnote)
                }
            }
            HStack(spacing: 14) {
                stat("\(st.words)", "words")
                stat("\(st.sentences)", "sentences")
                stat(st.gradeLabel, "readability")
                stat("\(max(1, st.readingSeconds))s", "read time")
                stat("\(visibleIssues.count)", "suggestions")
            }
        }
        .card()
    }

    private func stat(_ v: String, _ l: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(v).font(.subheadline.weight(.bold)).lineLimit(1).minimumScaleFactor(0.6)
            Text(l).font(.caption2).foregroundColor(.secondary)
        }
    }

    private var rewritePills: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(SharedStore.shared.aiConfigured ? "One-tap rewrite · AI booster on" : "One-tap rewrite · on-device")
                .font(.caption.weight(.semibold)).foregroundColor(.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(RewriteStyle.allCases) { st in
                        Button { run(st) } label: {
                            Label(st.rawValue, systemImage: st.icon).font(.footnote.weight(.semibold))
                                .padding(.horizontal, 12).padding(.vertical, 8)
                                .background(Capsule().fill(Brand.accent.opacity(0.13)))
                        }
                        .buttonStyle(.plain)
                    }
                    Button { withAnimation { showReplies.toggle() } } label: {
                        Label("Reply ideas", systemImage: "bubble.left.and.bubble.right").font(.footnote.weight(.semibold))
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .background(Capsule().fill(Brand.accent2.opacity(0.15)))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .card()
    }

    private func run(_ st: RewriteStyle) {
        let text = state.editorText
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        rewriting = true; rewriteStyle = st
        Task {
            let r = await AIClient.rewrite(text, style: st)
            await MainActor.run {
                rewriteResult = r.text; usedAI = r.usedAI; rewriting = false
                SharedStore.shared.addHistory(HistoryItem(kind: "Rewrite · " + st.rawValue, original: text, result: r.text))
            }
        }
    }

    private func rewriteCard(_ r: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("\(rewriteStyle?.rawValue ?? "Rewrite")\(usedAI ? " · AI" : "")").font(.caption.weight(.semibold)).foregroundColor(Brand.accent)
            Text(r).textSelection(.enabled)
            HStack {
                Button("Replace") { state.editorText = r; rewriteResult = nil }.buttonStyle(.borderedProminent)
                Button("Copy") { copyToClipboard(r) }.buttonStyle(.bordered)
                ShareLink(item: r) { Image(systemName: "square.and.arrow.up") }.buttonStyle(.bordered)
                Spacer()
                Button { rewriteResult = nil } label: { Image(systemName: "xmark") }
            }
        }
        .card()
    }

    private var repliesCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Quick replies to this message").font(.caption.weight(.semibold)).foregroundColor(.secondary)
            ForEach(engine.replies(to: state.editorText), id: \.self) { r in
                Button { copyToClipboard(r) } label: {
                    HStack { Text(r).multilineTextAlignment(.leading); Spacer(); Image(systemName: "doc.on.doc") }
                }
                .buttonStyle(.plain)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color(.tertiarySystemFill)))
            }
            Button { run(.reply) } label: { Label("Write a custom reply", systemImage: "sparkles") }.font(.footnote)
        }
        .card()
    }

    private var issuesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            if visibleIssues.isEmpty && !state.editorText.isEmpty {
                Label("No issues found. Nice writing!", systemImage: "checkmark.seal.fill").foregroundColor(.green).card()
            }
            ForEach(visibleIssues) { issue in
                IssueCard(issue: issue,
                          accept: { state.editorText = engine.apply(issue, to: state.editorText) },
                          dismiss: { dismissed.insert(key(issue)) },
                          showAdd: issue.kind == .spelling,
                          addWord: {
                              var v = SharedStore.shared.vocabulary; v.append(issue.original); SharedStore.shared.vocabulary = v
                              dismissed.insert(key(issue))
                          })
            }
        }
    }
}

struct IssueCard: View {
    let issue: WritingIssue
    let accept: () -> Void
    let dismiss: () -> Void
    let showAdd: Bool
    let addWord: () -> Void

    var color: Color {
        switch issue.kind {
        case .spelling: return .red; case .grammar: return .orange; case .punctuation: return .pink
        case .clarity: return .blue; case .conciseness: return .teal; case .cleanEnglish: return Brand.accent
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Circle().fill(color).frame(width: 8, height: 8)
                Text(issue.kind.rawValue).font(.caption.weight(.bold)).foregroundColor(color)
                Spacer()
                Button(action: dismiss) { Image(systemName: "xmark").font(.caption) }.buttonStyle(.plain).foregroundColor(.secondary)
            }
            Text(issue.message).font(.footnote).foregroundColor(.secondary)
            if let rep = issue.replacement {
                HStack(spacing: 8) {
                    if !issue.original.isEmpty { Text(issue.original).strikethrough().foregroundColor(.secondary) }
                    Image(systemName: "arrow.right").font(.caption)
                    Button(action: accept) {
                        Text(rep.isEmpty ? "(remove)" : rep).font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(Capsule().fill(color.opacity(0.15)))
                    }
                    .buttonStyle(.plain)
                    Spacer()
                    if showAdd {
                        Button("Add to dictionary", action: addWord).font(.caption)
                    }
                }
            } else {
                Text("“\(issue.original.prefix(80))”").font(.footnote.italic())
            }
        }
        .card()
    }
}
