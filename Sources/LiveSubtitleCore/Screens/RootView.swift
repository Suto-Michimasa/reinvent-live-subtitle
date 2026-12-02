import SwiftUI
import Translation
import UniformTypeIdentifiers
#if os(iOS)
import UIKit
#endif

/// iPhone と Mac で共通の画面。聞き取り前と聞き取り中を切り替える。
public struct RootView: View {
    /// 予定は時刻で今のセッションを選び直すため、聞き取り前はこの間隔で読み込み直す。
    private static let scheduleRefreshInterval: Duration = .seconds(60)

    @StateObject private var model = SubtitleModel()
    @Environment(\.scenePhase) private var scenePhase
    #if os(macOS)
    @State private var awakeActivity: NSObjectProtocol?
    #endif
    // シミュレータは翻訳に対応しておらず、準備の画面が全体をふさぐため、画面の確認用に止める。
    #if targetEnvironment(simulator)
    @State private var configuration: TranslationSession.Configuration?
    #else
    @State private var configuration: TranslationSession.Configuration? = .init(source: Translator.source, target: Translator.target)
    #endif

    public init() {}

    public var body: some View {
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
        .onChange(of: model.isRunning) { keepScreenAwake(model.isRunning) }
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
            // 翻訳モデルが未インストールなら、ここでダウンロードの確認ダイアログが出る。
            await model.attach(session: session)
        }
    }

    private func keepScreenAwake(_ isOn: Bool) {
        #if os(iOS)
        UIApplication.shared.isIdleTimerDisabled = isOn
        #else
        if isOn {
            awakeActivity = ProcessInfo.processInfo.beginActivity(options: [.idleDisplaySleepDisabled, .userInitiated], reason: "字幕を表示中")
        } else if let awakeActivity {
            ProcessInfo.processInfo.endActivity(awakeActivity)
            self.awakeActivity = nil
        }
        #endif
    }

    /// `-rehearsal <Documents からの相対パス>` で起動すると、Mac から devicectl で遅延を測れる。
    private var rehearsalPath: String? { UserDefaults.standard.string(forKey: "rehearsal") }
    private var isBenchmark: Bool { rehearsalPath != nil }

    private func startRehearsalFromLaunchArgument() {
        guard let rehearsalPath else { return }
        // 指定しないと、予定から今のセッションが選ばれ、リハーサルの記録が実際のセッションと紛れる。
        if let code = UserDefaults.standard.string(forKey: "sessionCode") { model.sessionCode = code }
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
                        #if os(iOS)
                        .textInputAutocapitalization(.characters)
                        #endif
                        .autocorrectionDisabled()
                    if let name = model.sessionName {
                        Text(name).font(.callout).foregroundStyle(.secondary)
                    }
                    if let previous = model.previousSessionCode, previous != model.sessionCode {
                        Button {
                            model.sessionCode = previous
                        } label: {
                            Label("前回と同じ: \(previous)", systemImage: "arrow.uturn.backward")
                                .font(.callout)
                                .lineLimit(1)
                        }
                    }
                    Button {
                        model.startMicrophone()
                    } label: {
                        Label("聞き取りを開始", systemImage: "mic.fill")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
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
                ToolbarItem(placement: .navigation) {
                    NavigationLink { HistoryView() } label: { Label("記録", systemImage: "clock.arrow.circlepath") }
                }
                ToolbarItem(placement: .primaryAction) {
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
    #if os(macOS)
    @AppStorage(AppSettings.alwaysOnTopKey) private var alwaysOnTop = true
    #endif
    @State private var picking: PickTarget?
    @Environment(\.dismiss) private var dismiss

    private enum PickTarget: Identifiable {
        case rehearsal, file, schedule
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
                #if os(macOS)
                Section {
                    Toggle("字幕のウィンドウを最前面に置く", isOn: $alwaysOnTop)
                }
                #endif
                Section {
                    Button("リハーサル（音声ファイルを実時間で流す）", systemImage: "waveform") { picking = .rehearsal }
                    #if os(macOS)
                    Button("音声ファイルから字幕を作る（できるだけ速く）", systemImage: "doc") { picking = .file }
                    #endif
                    Button("予定（schedule.json）を読み込む", systemImage: "calendar") { picking = .schedule }
                }
            }
            .formStyle(.grouped)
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
                case .file:
                    dismiss()
                    model.startFile(url)
                case .schedule:
                    try? FileManager.default.createDirectory(at: SessionRecord.rootDirectory, withIntermediateDirectories: true)
                    try? FileManager.default.removeItem(at: ScheduledSession.fileURL)
                    try? FileManager.default.copyItem(at: url, to: ScheduledSession.fileURL)
                    model.refreshSchedule()
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 360)
        #endif
    }
}

public enum AppSettings {
    public static let alwaysOnTopKey = "alwaysOnTop"
}
