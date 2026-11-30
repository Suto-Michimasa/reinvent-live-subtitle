import AppKit
import LiveSubtitleCore
import SwiftUI
import Translation
import UniformTypeIdentifiers

@main
struct LiveSubtitleApp: App {
    init() {
        // swift run で起動した場合もウィンドウを前面に出す。
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate()
    }

    var body: some Scene {
        WindowGroup("Live Subtitle") {
            SubtitleView()
                .frame(minWidth: 520, minHeight: 320)
        }
    }
}

struct SubtitleView: View {
    @StateObject private var model = SubtitleModel()
    @State private var configuration = TranslationSession.Configuration(source: Translator.source, target: Translator.target)
    @State private var isPickingFile = false
    @AppStorage("alwaysOnTop") private var alwaysOnTop = true

    var body: some View {
        VStack(spacing: 0) {
            SummaryPanel(model: model)
            SubtitleList(model: model)
            .background(.black.opacity(0.88))

            HStack {
                if model.isRunning {
                    Button("停止", systemImage: "stop.fill") { model.stop() }
                } else {
                    TextField("セッション ID（例: SVS301）", text: $model.sessionCode)
                        .frame(width: 180)
                    Button("マイク開始", systemImage: "mic.fill") { model.startMicrophone() }
                    Button("ファイル…", systemImage: "doc") { isPickingFile = true }
                }
                Toggle("最前面", isOn: $alwaysOnTop)
                    .toggleStyle(.checkbox)
                Spacer()
                Text(model.status)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .padding(8)
        }
        .task {
            model.refreshSchedule()
            await model.preloadModel()
        }
        .translationTask(configuration) { session in
            // 翻訳モデルが未インストールなら、ここでダウンロードの確認ダイアログが出る。
            await model.attach(session: session)
        }
        .fileImporter(isPresented: $isPickingFile, allowedContentTypes: [.audio, .movie]) { result in
            if case .success(let url) = result {
                _ = url.startAccessingSecurityScopedResource()
                model.startFile(url)
            }
        }
        .background(WindowLevelSetter(floating: alwaysOnTop))
    }
}

/// 会場で他のアプリを開いても字幕が隠れないよう、ウィンドウを最前面に固定する。
struct WindowLevelSetter: NSViewRepresentable {
    let floating: Bool

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        DispatchQueue.main.async {
            view.window?.level = floating ? .floating : .normal
        }
    }
}
