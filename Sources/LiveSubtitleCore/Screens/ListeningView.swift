import SwiftUI

// MARK: - 聞き取り中

struct ListeningView: View {
    @ObservedObject var model: SubtitleModel
    @State private var isConfirmingStop = false
    #if os(iOS)
    @State private var isShowingCamera = false
    #else
    private static let toastDuration: Duration = .seconds(2)
    @State private var slideToast: SlideToast?
    #endif

    var body: some View {
        VStack(spacing: 0) {
            header
            if model.isStalled {
                NoticeBanner("字幕が止まっています。停止して、アプリを開き直してください", systemImage: "exclamationmark.octagon.fill", color: .red)
            }
            if model.isFallingBehind {
                NoticeBanner("処理が追いついていません。停止して、設定で軽いモデルに切り替えてください", systemImage: "exclamationmark.triangle.fill", color: .orange)
            }
            if !model.isModelReady {
                NoticeBanner("音声認識を準備中です。録音は始まっています。字幕は準備ができてから追いつきます", systemImage: "hourglass", color: .blue)
            }
            if model.health.isHot {
                NoticeBanner("端末が熱くなっています。字幕を優先して要約を止めています", systemImage: "thermometer.high", color: .orange)
            }
            SummaryPanel(model: model)
            SubtitleList(model: model, japaneseSize: 24, englishSize: 14)
                .background(.black)
            controls
        }
        .overlay {
            if model.isStopping {
                VStack(spacing: 12) {
                    ProgressView().controlSize(.large)
                    Text("保存しています…").font(.headline)
                    Text("残りの音声を文字起こししてから保存します").font(.caption).foregroundStyle(.secondary)
                }
                .padding(24)
                .background(.regularMaterial, in: .rect(cornerRadius: 16))
                .transition(.opacity)
            }
        }
        .animation(.easeInOut, value: model.isStopping)
        #if os(iOS)
        .fullScreenCover(isPresented: $isShowingCamera) { SlideCameraSheet(model: model) }
        #else
        .overlay(alignment: .bottom) {
            if let slideToast {
                slideToast.label
                    .padding(.bottom, 96)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.25), value: slideToast)
        #endif
        // 会場で誤って押すと記録が途中で切れるため、確認してから止める。
        .confirmationDialog("聞き取りを停止して保存しますか？", isPresented: $isConfirmingStop, titleVisibility: .visible) {
            Button("停止して保存", role: .destructive) { model.stop() }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Circle().fill(.red).frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 0) {
                Text(model.sessionCode.isEmpty ? "無題のセッション" : model.sessionCode).font(.caption.bold())
                if let name = model.sessionName {
                    Text(name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer()
            CopyAllButton(text: model.englishSoFar)
            Label("\(model.health.thermalLabel) \(model.health.memoryMB)MB", systemImage: "thermometer.medium")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(model.health.isHot ? .orange : .secondary)
            if let startedAt = model.startedAt {
                TimelineView(.periodic(from: startedAt, by: 1)) { context in
                    Text(Duration.seconds(context.date.timeIntervalSince(startedAt)), format: .time(pattern: .hourMinuteSecond))
                        .font(.caption.monospacedDigit())
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var controls: some View {
        VStack(spacing: 6) {
            HStack(spacing: 12) {
                ControlButton(title: "直前に印", systemImage: "star", tint: .yellow) { model.bookmarkLatest() }
                    .keyboardShortcut("b", modifiers: .command)
                ControlButton(title: "スライド", systemImage: slideIcon, tint: .white, action: takeSlide)
                    .keyboardShortcut("s", modifiers: .command)
                ControlButton(title: "停止", systemImage: "stop.fill", tint: .red) { isConfirmingStop = true }
            }
            .disabled(model.isStopping)
            Text(model.status)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(12)
    }

    #if os(iOS)
    private var slideIcon: String { "camera" }

    private func takeSlide() { isShowingCamera = true }
    #else
    private var slideIcon: String { "rectangle.dashed" }

    /// Mac ではスライドを配信や画面共有で見ることが多いので、カメラではなく画面の範囲を撮る。
    private func takeSlide() {
        Task {
            guard let result = await ScreenSlideCapture.selectRegion() else { return }
            let toast: SlideToast = switch result {
            case .success(let jpeg): model.addSlide(jpeg).map(SlideToast.saved) ?? .failed
            case .failure: .failed
            }
            slideToast = toast
            try? await Task.sleep(for: Self.toastDuration)
            if slideToast == toast { slideToast = nil }
        }
    }
    #endif
}

/// スライドを撮った結果。撮れたかどうかが画面の動きだけでは分からないため、文字で知らせる。
enum SlideToast: Equatable {
    case saved(TimeInterval)
    case failed

    var label: some View {
        let (text, icon, color): (String, String, Color) = switch self {
        case .saved(let time):
            ("保存しました（\(Duration.seconds(time).formatted(.time(pattern: .hourMinuteSecond)))）", "checkmark.circle.fill", .green)
        case .failed:
            ("撮れませんでした。もう一度押してください", "exclamationmark.triangle.fill", .red)
        }
        return Label(text, systemImage: icon)
            .font(.callout.bold())
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(color.opacity(0.85), in: .capsule)
    }
}

/// 片手で押しやすいよう、アイコンを大きく、文字を小さく縦に並べる。
struct ControlButton: View {
    let title: String
    let systemImage: String
    let tint: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: systemImage).font(.title3)
                Text(title).font(.caption2)
            }
            .frame(maxWidth: .infinity, minHeight: 52)
        }
        .buttonStyle(.bordered)
        .tint(tint)
    }
}

struct NoticeBanner: View {
    let text: String
    let systemImage: String
    let color: Color

    init(_ text: String, systemImage: String, color: Color) {
        self.text = text
        self.systemImage = systemImage
        self.color = color
    }

    var body: some View {
        Label(text, systemImage: systemImage)
            .font(.caption)
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(color.opacity(0.3))
    }
}

/// ここまでの原文をまとめてコピーする。Claude などに貼って、その場で質問するときに使う。
struct CopyAllButton: View {
    private static let feedbackDuration: Duration = .seconds(1.5)

    let text: String
    @State private var didCopy = false

    var body: some View {
        Button {
            Pasteboard.copy(text)
            Haptics.success()
            didCopy = true
            Task {
                try? await Task.sleep(for: Self.feedbackDuration)
                didCopy = false
            }
        } label: {
            Label(didCopy ? "コピーしました" : "全文コピー", systemImage: didCopy ? "checkmark" : "doc.on.doc")
                .font(.caption2)
        }
        .buttonStyle(.bordered)
        .controlSize(.mini)
        .tint(didCopy ? .green : .gray)
        .disabled(text.isEmpty)
    }
}

/// 停止して保存し終えたときに、何が残ったかを見せる。
struct FinishedSessionView: View {
    let session: FinishedSession
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 56))
                    .foregroundStyle(.green)
                Text("保存しました").font(.title2.bold())
                Text(session.title).font(.headline).multilineTextAlignment(.center)
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
                    GridRow { Text("時間").foregroundStyle(.secondary); Text(Duration.seconds(session.duration), format: .time(pattern: .hourMinuteSecond)) }
                    GridRow { Text("字幕").foregroundStyle(.secondary); Text("\(session.lineCount) 行") }
                    GridRow { Text("ブックマーク").foregroundStyle(.secondary); Text("\(session.bookmarkCount) 件") }
                    GridRow { Text("スライド").foregroundStyle(.secondary); Text("\(session.slideCount) 枚") }
                    GridRow { Text("録音").foregroundStyle(.secondary); Text(session.hasAudio ? "あり" : "なし") }
                }
                .font(.callout.monospacedDigit())
                Spacer()
                if let saved = SavedSession.load(from: session.directory) {
                    NavigationLink {
                        SavedSessionView(session: saved)
                    } label: {
                        Text("記録を見る").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                }
                Button("閉じる") { dismiss() }
            }
            .padding(24)
        }
        .presentationDetents([.medium, .large])
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 480)
        #endif
        .onAppear { Haptics.success() }
    }
}
