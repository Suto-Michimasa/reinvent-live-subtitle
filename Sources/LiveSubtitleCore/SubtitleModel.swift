import Foundation
import SwiftUI
import Translation

public struct Line: Identifiable, Sendable {
    public let id = UUID()
    public let english: String
    public var japanese: String?
    public internal(set) var isBookmarked = false
    /// 録音開始から話し終わりまでの秒数。
    let time: TimeInterval
}

/// 停止して保存し終えたセッション。何が残ったかを利用者に見せる。
public struct FinishedSession: Identifiable, Sendable {
    public let directory: URL
    public let title: String
    public let duration: TimeInterval
    public let lineCount: Int
    public let bookmarkCount: Int
    public let slideCount: Int
    public let hasAudio: Bool
    public var id: URL { directory }
}

@MainActor
public final class SubtitleModel: ObservableObject {
    /// 無音でも区間の処理は 1 秒ごとに進むため、これだけ進まなければ文字起こしが止まっている。
    private static let stallSeconds: TimeInterval = 20
    /// これより長く裏に回っていたら、前面に戻ったときにモデルを読み込み直す。
    private static let reloadAfterBackgroundSeconds: TimeInterval = 5 * 60

    private static let summaryInterval: Duration = .seconds(60)
    private static let summaryWindowSeconds: TimeInterval = 5 * 60
    /// 処理が追いついているときの遅延は 1〜5 秒。これを超える行が続いたら、軽いモデルへの切り替えを促す。
    private static let fallingBehindLatency: TimeInterval = 8
    private static let fallingBehindLineCount = 3
    private static let healthInterval: Duration = .seconds(5)

    @Published public private(set) var lines: [Line] = []
    @Published public private(set) var volatileText = ""
    @Published public private(set) var volatileJapanese = ""
    @Published public private(set) var isRunning = false
    @Published public private(set) var status = "停止中"
    /// re:Invent のセッション ID など。記録のフォルダ名と見出しに使う。
    @Published public var sessionCode = ""
    /// 予定にない名前で区切りながら記録するとき、同じ名前を打ち直さずに選び直せるようにする。
    @Published public private(set) var previousSessionCode = UserDefaults.standard.string(forKey: previousSessionCodeKey)
    private static let previousSessionCodeKey = "previousSessionCode"
    @Published public private(set) var schedule: [ScheduledSession] = []
    /// 予定にある ID なら、そのセッション名。手で入れた ID でも予定から引く。
    public var sessionName: String? { schedule.first { $0.code == sessionCode }?.title }
    @Published public private(set) var startedAt: Date?
    @Published public private(set) var isFallingBehind = false
    /// 入れ直した直後は端末向けの最適化で数分かかるため、準備中であることを画面に出す。
    @Published public private(set) var isModelReady = false
    @Published public private(set) var isStopping = false
    @Published public private(set) var isStalled = false
    @Published public private(set) var slideCount = 0
    @Published public var finishedSession: FinishedSession?
    private var lastProgressAt = Date()
    private var enteredBackgroundAt: Date?
    @Published public private(set) var health = DeviceHealth.current()
    private var healthTask: Task<Void, Never>?
    private var slowLineCount = 0
    @Published public private(set) var summary: LiveDigest?
    public var isSummaryEnabled = true

    private var transcriber: Transcriber?
    private var runTask: Task<Void, Never>?
    private var sleepActivity: NSObjectProtocol?
    private var pending: [UUID] = []
    private var translator: Translator?
    // 確定前の訳は確定後の訳と並行して走るので、セッションを分ける。
    private var volatileTranslator: Translator?
    private var isTranslatingVolatile = false
    private var record: SessionRecord?
    private var summaryTask: Task<Void, Never>?
    private var summarizedLineCount = 0
    private var lastSavedSummaryTime: TimeInterval = 0
    private var lastSavedSummary: LiveDigest?

    public init() {}

    /// 予定を読み込み直し、今の時刻のセッションを選ぶ。手で入力済みなら上書きしない。
    public func refreshSchedule(now: Date = .now) {
        schedule = ScheduledSession.loadAll()
        guard !isRunning, sessionCode.isEmpty, let current = ScheduledSession.current(in: schedule, at: now) else { return }
        select(current)
    }

    public func select(_ session: ScheduledSession) {
        sessionCode = session.code
    }

    public func toggleBookmark(_ id: UUID) {
        guard let index = lines.firstIndex(where: { $0.id == id }) else { return }
        lines[index].isBookmarked.toggle()
        record?.appendBookmark(english: lines[index].english, isOn: lines[index].isBookmarked, time: lines[index].time)
    }

    /// 字幕を追っていて手が離せないときのため、行を探さずに直近の行へ印を付ける。
    public func bookmarkLatest() {
        guard let latest = lines.last, !latest.isBookmarked else { return }
        toggleBookmark(latest.id)
    }

    /// - Returns: 保存できたら、録音開始からの秒数。
    public func addSlide(_ jpeg: Data) -> TimeInterval? {
        guard let record, let startedAt else { return nil }
        let time = Date().timeIntervalSince(startedAt)
        do {
            try record.saveSlide(jpeg, time: time)
            slideCount += 1
            return time
        } catch {
            status = "スライドを保存できませんでした: \(error.localizedDescription)"
            return nil
        }
    }

    /// 聞き取り中に Claude などへ貼り付けて質問できるよう、ここまでの原文をまとめる。
    public var englishSoFar: String {
        (lines.map(\.english) + [volatileText]).filter { !$0.isEmpty }.joined(separator: "\n")
    }

    public func didEnterBackground() {
        enteredBackgroundAt = .now
    }

    public func willEnterForeground() async {
        defer { enteredBackgroundAt = nil }
        guard !isRunning, let enteredBackgroundAt,
              Date().timeIntervalSince(enteredBackgroundAt) > Self.reloadAfterBackgroundSeconds
        else { return }
        status = "音声認識モデルを読み込み直しています…"
        isModelReady = false
        do {
            try await Transcriber.reload()
            isModelReady = true
            if !isRunning { status = "準備ができました" }
        } catch {
            status = "モデルの読み込みに失敗しました: \(error)"
        }
    }

    public func preloadModel() async {
        status = "音声認識モデルを読み込み中…"
        isModelReady = false
        do {
            try await Transcriber.prepare()
            isModelReady = true
            if !isRunning { status = "準備ができました" }
        } catch {
            status = "モデルの読み込みに失敗しました: \(error)"
        }
    }

    /// `.translationTask` のセッションはクロージャの外で使うとクラッシュするため、
    /// ここでは翻訳モデルのダウンロードだけに使い、実際の翻訳は独立したセッションで行う。
    public func attach(session: TranslationSession) async {
        do {
            try await session.prepareTranslation()
            translator = try await Translator.installed()
            volatileTranslator = try await Translator.installed()
            for id in pending { await translate(id) }
            pending.removeAll()
        } catch {
            status = "翻訳の準備に失敗しました: \(error.localizedDescription)"
        }
    }

    public func startMicrophone() {
        run(label: "マイクから文字起こし中", isRealtime: true) { transcriber, record in
            transcriber.transcribeMicrophone(recordingTo: record.audioURL)
        }
    }

    /// 会場のマイク入力と同じ処理で、ファイルを実時間のペースで流す。端末が実時間に追いつくかの確認用。
    public func startRehearsal(_ url: URL) {
        run(label: "\(url.lastPathComponent) を実時間で再生中", isRealtime: true) { transcriber, _ in transcriber.transcribeSimulated(fileURL: url) }
    }

    public func startFile(_ url: URL) {
        run(label: "\(url.lastPathComponent) を文字起こし中", isRealtime: false) { transcriber, _ in transcriber.transcribe(fileURL: url) }
    }

    public func stop() {
        guard let transcriber, !isStopping else { return }
        isStopping = true
        Task { await transcriber.stop() }
    }

    private func run(label: String, isRealtime: Bool, _ makeStream: @escaping (Transcriber, SessionRecord) -> AsyncThrowingStream<TranscriptEvent, Error>) {
        guard !isRunning else { return }
        let record: SessionRecord
        do {
            record = try SessionRecord.create(code: sessionCode, title: sessionName)
        } catch {
            status = "記録フォルダを作れませんでした: \(error.localizedDescription)"
            return
        }
        self.record = record
        lines.removeAll()
        pending.removeAll()
        slideCount = 0
        isStalled = false
        lastProgressAt = .now
        summary = nil
        summarizedLineCount = 0
        lastSavedSummaryTime = 0
        lastSavedSummary = nil
        slowLineCount = 0
        isFallingBehind = false
        if isSummaryEnabled, LiveSummarizer.isAvailable {
            summaryTask = Task { await summarizePeriodically() }
        }
        healthTask = Task {
            while !Task.isCancelled {
                health = .current()
                if isModelReady {
                    isStalled = Date().timeIntervalSince(lastProgressAt) > Self.stallSeconds
                } else {
                    lastProgressAt = .now
                }
                try? await Task.sleep(for: Self.healthInterval)
            }
        }
        let transcriber = Transcriber()
        self.transcriber = transcriber
        isRunning = true
        sleepActivity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled],
            reason: "字幕の文字起こし中"
        )
        status = label
        let startedAt = Date()
        self.startedAt = startedAt
        runTask = Task {
            do {
                for try await event in makeStream(transcriber, record) {
                    switch event {
                    case .progress:
                        lastProgressAt = .now
                        isStalled = false
                    case .volatile(let text):
                        volatileText = text
                        Task { await translateVolatile() }
                    case .final(let text, let endTime):
                        if isRealtime {
                            // 話し終わってから字幕が確定するまでの遅れ。増え続けるなら端末の処理が追いついていない。
                            let latency = Date().timeIntervalSince(startedAt) - endTime
                            status = "\(label)（遅延 \(latency.formatted(.number.precision(.fractionLength(1)))) 秒）"
                            slowLineCount = latency > Self.fallingBehindLatency ? slowLineCount + 1 : 0
                            isFallingBehind = slowLineCount >= Self.fallingBehindLineCount
                        }
                        volatileText = ""
                        volatileJapanese = ""
                        let line = Line(english: text, time: endTime)
                        lines.append(line)
                        await translate(line.id)
                    }
                }
                status = "停止しました（記録: \(record.directory.path)）"
            } catch {
                status = "エラー: \(error)"
            }
            volatileText = ""
            volatileJapanese = ""
            summaryTask?.cancel()
            summaryTask = nil
            healthTask?.cancel()
            healthTask = nil
            // 5 分に満たない最後の区間の要約も残す。
            if let summary, summary != lastSavedSummary, let last = lines.last {
                record.appendSummary(summary.markdown, time: last.time)
            }
            // 翻訳モデルが使えないまま止めても、英文は記録に残す。
            for line in lines where pending.contains(line.id) {
                record.appendLine(english: line.english, japanese: "（未翻訳）", time: line.time)
            }
            pending.removeAll()
            let title = [sessionCode, sessionName ?? ""].filter { !$0.isEmpty }.joined(separator: ": ")
            finishedSession = FinishedSession(
                directory: record.directory,
                title: title.isEmpty ? "無題のセッション" : title,
                duration: Date().timeIntervalSince(startedAt),
                lineCount: lines.count,
                bookmarkCount: lines.filter(\.isBookmarked).count,
                slideCount: slideCount,
                hasAudio: FileManager.default.fileExists(atPath: record.audioURL.path)
            )
            self.startedAt = nil
            isStopping = false
            isStalled = false
            isRunning = false
            if !sessionCode.isEmpty {
                previousSessionCode = sessionCode
                UserDefaults.standard.set(sessionCode, forKey: Self.previousSessionCodeKey)
            }
            // 次のセッションを予定から選び直せるようにする。
            sessionCode = ""
            refreshSchedule()
            if let sleepActivity { ProcessInfo.processInfo.endActivity(sleepActivity) }
            sleepActivity = nil
            self.transcriber = nil
        }
    }

    /// 翻訳中に届いた暫定結果は捨て、終わった時点の最新だけを訳す。
    private func translateVolatile() async {
        guard let volatileTranslator, !isTranslatingVolatile else { return }
        isTranslatingVolatile = true
        defer { isTranslatingVolatile = false }
        let source = volatileText
        guard !source.isEmpty else {
            volatileJapanese = ""
            return
        }
        guard let japanese = try? await volatileTranslator.translate(source), !volatileText.isEmpty else { return }
        volatileJapanese = japanese
    }

    private func translate(_ id: UUID) async {
        guard let translator else {
            pending.append(id)
            return
        }
        guard let index = lines.firstIndex(where: { $0.id == id }) else { return }
        let japanese = (try? await translator.translate(lines[index].english)) ?? "（翻訳に失敗しました）"
        guard let current = lines.firstIndex(where: { $0.id == id }) else { return }
        lines[current].japanese = japanese
        record?.appendLine(english: lines[current].english, japanese: japanese, time: lines[current].time)
    }

    private func summarizePeriodically() async {
        let summarizer = LiveSummarizer()
        while !Task.isCancelled {
            try? await Task.sleep(for: Self.summaryInterval)
            guard !Task.isCancelled, lines.count > summarizedLineCount, let latest = lines.last else { continue }
            // 熱で処理速度が落ちているときは、要約より字幕を優先する。
            if health.isHot { continue }
            summarizedLineCount = lines.count
            let recent = lines.filter { $0.time >= latest.time - Self.summaryWindowSeconds }.map(\.english)
            // 不適切と判定された内容などで失敗しても、字幕は止めずに前回の要約を残す。
            guard let text = try? await summarizer.summarize(recent), !Task.isCancelled else { continue }
            summary = text
            if latest.time - lastSavedSummaryTime >= Self.summaryWindowSeconds {
                lastSavedSummaryTime = latest.time
                lastSavedSummary = text
                record?.appendSummary(text.markdown, time: latest.time)
            }
        }
    }
}
