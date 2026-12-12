import SwiftUI

final class AppState: ObservableObject {
    @Published var tab = 0
    @Published var startToken = UUID()
    @Published var launchedFromKeyboard = false
    @Published var editorText = ""
}

@main
struct VoiceWriteAIApp: App {
    @StateObject private var state = AppState()
    @StateObject private var dictation = DictationManager()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(state)
                .environmentObject(dictation)
                .tint(Brand.accent)
                .onChange(of: scenePhase) { phase in
                    if phase == .active { LocalVoiceServer.shared.start() }
                }
                .onOpenURL { url in
                    guard url.scheme == "voicewriteai" else { return }
                    switch url.host {
                    case "dictate":
                        state.tab = 0
                        state.launchedFromKeyboard = true
                        state.startToken = UUID()
                    case "write":
                        state.tab = 1
                    case "setup":
                        state.tab = 3
                    default: break
                    }
                }
        }
    }
}

enum Brand {
    static let accent = Color(red: 0.42, green: 0.27, blue: 0.95)
    static let accent2 = Color(red: 0.13, green: 0.77, blue: 0.55)
    static let gradient = LinearGradient(colors: [Color(red: 0.42, green: 0.27, blue: 0.95), Color(red: 0.13, green: 0.6, blue: 0.95)], startPoint: .topLeading, endPoint: .bottomTrailing)
}

struct RootView: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        TabView(selection: $state.tab) {
            DictateView().tabItem { Label("Dictate", systemImage: "mic.circle.fill") }.tag(0)
            EditorView().tabItem { Label("Write", systemImage: "pencil.and.outline") }.tag(1)
            LibraryView().tabItem { Label("Dictionary", systemImage: "character.book.closed") }.tag(2)
            HistorySetupView().tabItem { Label("History & Setup", systemImage: "gearshape") }.tag(3)
        }
    }
}

extension View {
    func card() -> some View {
        self.padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 16).fill(Color(.secondarySystemBackground)))
    }
}

func copyToClipboard(_ s: String) { UIPasteboard.general.string = s }
