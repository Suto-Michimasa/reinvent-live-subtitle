import LiveSubtitleCore
import SwiftUI
import Translation
import UniformTypeIdentifiers

@main
struct LiveSubtitleiOSApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
        }
    }
}

struct RootView: View {
    /// 予定は時刻で今のセッションを選び直すため、聞き取り前はこの間隔で読み込み直す。
    private static let scheduleRefreshInterval: Duration = .seconds(60)

    @StateObject private var model = SubtitleModel()
    @Environment(\.scenePhase) private var scenePhase
    // シミュレータは翻訳に対応しておらず、準備の画面が全体をふさぐため、画面の確認用に止める。
    #if targetEnvironment(simulator)
    @State private var configuration: TranslationSession.Configuration?
    #else
    @State private var configuration: TranslationSession.Configuration? = .init(source: Translator.source, target: Translator.target)
    #endif

    var body: some View {
        Group {
            if model.isRunning {
                ListeningView(model: model)
                    .transition(.opacity)
            } else {
                StartView(model: model)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.35), value: model.isRunning)
        .preferredColorScheme(.dark)
        .sheet(item: $model.finishedSession) { FinishedSessionView(session: $0) }
        .onChange(of: scenePhase) { old, new in
            if new == .background { model.didEnterBackground() }
            if old == .background, new != .background { Task { await model.willEnterForeground() } }
        }
        // 会場で字幕を見続けるので、文字起こし中は画面を消さない。
        .onChange(of: model.isRunning) { UIApplication.shared.isIdleTimerDisabled = model.isRunning }
        .task {
            await model.preloadModel()
            startRehearsalFromLaunchArgument()
        }
        .task {
            while !Task.isCancelled {
                model.refreshSchedule()
                try? await Task.sleep(for: Self.scheduleRefreshInterval)
            }
        }
        // Mac から devicectl --console で、会場での不具合を追えるようにする。
        .onChange(of: model.status) { print("[status] \(model.status)") }
        .onChange(of: model.summary) {
            if isBenchmark, let summary = model.summary { print("[summary] \(summary.markdown)") }
        }
        .onChange(of: model.health) {
            if isBenchmark { print("[health] \(model.health.thermalLabel) \(model.health.memoryMB)MB") }
        }
        .translationTask(configuration) { session in
            await model.attach(session: session)
        }
    }

    /// `-rehearsal <Documents からの相対パス>` で起動すると、Mac から devicectl で遅延を測れる。
    private var rehearsalPath: String? { UserDefaults.standard.string(forKey: "rehearsal") }
    private var isBenchmark: Bool { rehearsalPath != nil }

    private func startRehearsalFromLaunchArgument() {
        guard let rehearsalPath else { return }
        model.isSummaryEnabled = !UserDefaults.standard.bool(forKey: "noSummary")
        model.startRehearsal(URL.documentsDirectory.appending(path: rehearsalPath))
    }
}

// MARK: - 聞き取り前

struct StartView: View {
    @ObservedObject var model: SubtitleModel
    @State private var isShowingSettings = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("セッション ID（例: SVS301）", text: $model.sessionCode)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                    if let name = model.sessionName {
                        Text(name).font(.callout).foregroundStyle(.secondary)
                    }
                    Button {
                        model.startMicrophone()
                    } label: {
                        Label("聞き取りを開始", systemImage: "mic.fill")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .listRowBackground(Color.clear)
                }

                if !todaySessions.isEmpty {
                    Section("今日の予定") {
                        ForEach(todaySessions) { session in
                            ScheduleRow(session: session, isSelected: session.code == model.sessionCode, isNow: session == current)
                                .contentShape(Rectangle())
                                .onTapGesture { model.select(session) }
                        }
                    }
                }

                Section {
                    if !model.isModelReady {
                        Label("音声認識を準備中です。入れ直した直後は数分かかります。開始すると録音はすぐ始まり、字幕は準備ができてから追いつきます", systemImage: "hourglass")
                            .font(.caption)
                    }
                    Text(model.status).font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("字幕")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    NavigationLink { HistoryView() } label: { Label("記録", systemImage: "clock.arrow.circlepath") }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("設定", systemImage: "gearshape") { isShowingSettings = true }
                }
            }
            .sheet(isPresented: $isShowingSettings) { SettingsView(model: model) }
        }
    }

    private var current: ScheduledSession? { ScheduledSession.current(in: model.schedule) }

    private var todaySessions: [ScheduledSession] {
        model.schedule.filter { Calendar.current.isDateInToday($0.start) }
    }
}

struct ScheduleRow: View {
    let session: ScheduledSession
    let isSelected: Bool
    let isNow: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .trailing) {
                Text(session.start, format: .dateTime.hour().minute())
                Text(session.end, format: .dateTime.hour().minute()).foregroundStyle(.secondary)
            }
            .font(.caption.monospacedDigit())
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(session.code).font(.caption.bold())
                    if isNow {
                        Text("今").font(.caption2.bold()).padding(.horizontal, 6).background(.red, in: .capsule)
                    }
                }
                Text(session.title).font(.callout).lineLimit(2)
                if let room = session.room {
                    Text(room).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if isSelected {
                Image(systemName: "checkmark").foregroundStyle(.tint)
            }
        }
    }
}

struct SettingsView: View {
    @ObservedObject var model: SubtitleModel
    @AppStorage(WhisperModel.userDefaultsKey) private var whisperModel = WhisperModel.platformDefault.rawValue
    @State private var picking: PickTarget?
    @Environment(\.dismiss) private var dismiss

    private enum PickTarget: Identifiable {
        case rehearsal, schedule
        var id: Self { self }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("音声認識モデル", selection: $whisperModel) {
                        ForEach(WhisperModel.allCases) { Text($0.label).tag($0.rawValue) }
                    }
                } footer: {
                    Text("リハーサルで「遅延」が増え続けるときは、軽いモデルに切り替えます。初めて使うモデルは Wi-Fi でダウンロードされます。")
                }
                Section {
                    Button("リハーサル（音声ファイルを実時間で流す）", systemImage: "waveform") { picking = .rehearsal }
                    Button("予定（schedule.json）を読み込む", systemImage: "calendar") { picking = .schedule }
                }
            }
            .navigationTitle("設定")
            .toolbar { Button("閉じる") { dismiss() } }
            .onChange(of: whisperModel) { Task { await model.preloadModel() } }
            .fileImporter(
                isPresented: Binding(get: { picking != nil }, set: { if !$0 { picking = nil } }),
                allowedContentTypes: picking == .schedule ? [.json] : [.audio, .movie]
            ) { result in
                guard case .success(let url) = result, let target = picking else { return }
                _ = url.startAccessingSecurityScopedResource()
                switch target {
                case .rehearsal:
                    dismiss()
                    model.startRehearsal(url)
                case .schedule:
                    try? FileManager.default.createDirectory(at: SessionRecord.rootDirectory, withIntermediateDirectories: true)
                    try? FileManager.default.removeItem(at: ScheduledSession.fileURL)
                    try? FileManager.default.copyItem(at: url, to: ScheduledSession.fileURL)
                    model.refreshSchedule()
                }
            }
        }
    }
}

// MARK: - 聞き取り中

struct ListeningView: View {
    @ObservedObject var model: SubtitleModel
    @State private var isShowingCamera = false
    @State private var isConfirmingStop = false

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
        .fullScreenCover(isPresented: $isShowingCamera) { SlideCameraSheet(model: model) }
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
                ControlButton(title: "スライド", systemImage: "camera", tint: .white) { isShowingCamera = true }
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
            UIPasteboard.general.string = text
            UINotificationFeedbackGenerator().notificationOccurred(.success)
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
        .onAppear { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    }
}
