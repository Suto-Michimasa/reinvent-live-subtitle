import AppKit
import LiveSubtitleCore
import SwiftUI

@main
struct LiveSubtitleApp: App {
    init() {
        // swift run で起動した場合もウィンドウを前面に出す。
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate()
    }

    var body: some Scene {
        WindowGroup("Live Subtitle") {
            MainWindow()
                .frame(minWidth: 520, minHeight: 480)
        }
    }
}

struct MainWindow: View {
    @AppStorage(AppSettings.alwaysOnTopKey) private var alwaysOnTop = true

    var body: some View {
        RootView()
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
