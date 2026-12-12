import SwiftUI

struct LibraryView: View {
    @State private var section = 0
    @State private var words: [String] = SharedStore.shared.vocabulary
    @State private var snippets: [Snippet] = SharedStore.shared.snippets
    @State private var newWord = ""
    @State private var newTrigger = ""
    @State private var newExpansion = ""

    var body: some View {
        NavigationView {
            List {
                Picker("", selection: $section) {
                    Text("Personal dictionary").tag(0)
                    Text("Snippets").tag(1)
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)

                if section == 0 { dictionary } else { snippetSection }
            }
            .navigationTitle("Dictionary")
            .onAppear {
                words = SharedStore.shared.vocabulary
                snippets = SharedStore.shared.snippets
            }
        }
        .navigationViewStyle(.stack)
    }

    private var dictionary: some View {
        Group {
            Section(footer: Text("Names, places, slang and brand terms spelled your way. Spell-check never flags them, the keyboard suggests them, and dictation prefers them (e.g. Lekki, Chiamaka, BobbyMedia).")) {
                HStack {
                    TextField("Add a word or name", text: $newWord)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .onSubmit(addWord)
                    Button("Add", action: addWord).disabled(newWord.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            Section(header: Text("\(words.count) words")) {
                ForEach(words, id: \.self) { Text($0) }
                    .onDelete { idx in words.remove(atOffsets: idx); SharedStore.shared.vocabulary = words }
            }
        }
    }

    private var snippetSection: some View {
        Group {
            Section(footer: Text("Type the shortcut and press space in VoiceWrite Keyboard, tap it in the keyboard's Snippets drawer, or say it while dictating — it expands to the full text.")) {
                TextField("Shortcut (e.g. @email or my address)", text: $newTrigger)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("Expands to…", text: $newExpansion, axis: .vertical).lineLimit(1...5)
                Button("Add snippet", action: addSnippet)
                    .disabled(newTrigger.trimmingCharacters(in: .whitespaces).isEmpty || newExpansion.isEmpty)
            }
            Section(header: Text("\(snippets.count) snippets")) {
                ForEach(snippets) { s in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(s.trigger).font(.subheadline.weight(.semibold)).foregroundColor(Brand.accent)
                        Text(s.expansion).font(.footnote).foregroundColor(.secondary).lineLimit(3)
                    }
                }
                .onDelete { idx in snippets.remove(atOffsets: idx); SharedStore.shared.snippets = snippets }
            }
        }
    }

    private func addWord() {
        let w = newWord.trimmingCharacters(in: .whitespaces)
        guard !w.isEmpty, !words.contains(w) else { return }
        words.insert(w, at: 0)
        SharedStore.shared.vocabulary = words
        newWord = ""
    }

    private func addSnippet() {
        let t = newTrigger.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, !newExpansion.isEmpty else { return }
        snippets.insert(Snippet(trigger: t, expansion: newExpansion), at: 0)
        SharedStore.shared.snippets = snippets
        newTrigger = ""; newExpansion = ""
    }
}
