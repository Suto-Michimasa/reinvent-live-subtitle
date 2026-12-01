import Foundation
@preconcurrency import WhisperKit

public enum TranscriptEvent: Sendable {
    /// 確定前の暫定結果。後続の結果で置き換わる。
    case volatile(String)
    /// 確定した結果。`endTime` は入力開始からの秒数。
    case final(String, endTime: TimeInterval)
    /// 音声の区間を 1 つ処理し終えた。無音の区間でも出すので、これが途絶えたら文字起こしが止まっている。
    case progress
}

/// WhisperKit を読み込んで使い回す。読み込みに数秒かかるため。選ばれたモデルが変わったときだけ読み込み直す。
actor WhisperEngine {
    static let shared = WhisperEngine()

    private var loading: (name: String, task: Task<WhisperKit, Error>)?

    /// 次の load() で読み込み直させる。
    func reset() {
        loading = nil
    }

    func load() async throws -> WhisperKit {
        let name = WhisperModel.selectedName
        if let loading, loading.name == name { return try await loading.task.value }
        let folder = WhisperModel.downloadedFolder(for: name)
        let task = Task {
            try await WhisperKit(WhisperKitConfig(model: name, modelFolder: folder?.path, verbose: false, prewarm: true, load: true))
        }
        loading = (name, task)
        do {
            return try await task.value
        } catch {
            loading = nil
            throw error
        }
    }
}

/// WhisperKit による端末内の文字起こし。
public final class Transcriber: @unchecked Sendable {
    private static let sampleRate = WhisperKit.sampleRate
    private static let minNewSamples = sampleRate
    /// Whisper は 30 秒単位で処理するため、それより短い長さで強制的に確定させる。
    private static let maxWindowSamples = 25 * sampleRate
    /// 0.1 秒ごとの音量（RMS）がすべてこれ未満なら無音とみなす。無音で Whisper が架空の文を出すのを防ぐ。
    private static let silenceRMS: Float = 0.004
    private static let energyFrameSamples = sampleRate / 10
    private static let pollInterval: Duration = .milliseconds(100)
    /// 区間の末尾付近の単語は次の音声で変わりやすいので、この秒数より前に終わった単語だけ確定する。
    private static let stableMarginSeconds: Float = 0.8
    private static let trailingCutMarginSeconds: Float = 0.3
    /// 文末が来ないまま話が続くと字幕が出ないため、区間がこの長さを超えたら読点でも確定する。
    private static let clauseSplitSeconds: Float = 10

    private let language: String
    private let vocabulary: [String]
    private var microphone: MicrophoneSource?
    private var buffer: SampleBuffer?

    public init(language: String = "en", vocabulary: [String] = Vocabulary.aws) {
        self.language = language
        self.vocabulary = vocabulary
    }

    /// 出発前にモデルをダウンロードしておくために使う。
    public static func prepare() async throws {
        _ = try await WhisperEngine.shared.load()
    }

    /// iPhone で長く裏に回っていると、戻ったあとに文字起こしが進まなくなることがあったため、読み込み直せるようにする。
    public static func reload() async throws {
        await WhisperEngine.shared.reset()
        try await prepare()
    }

    /// ストリーミングせず、ファイル全体を処理してから結果を返す。
    public func transcribe(fileURL: URL) -> AsyncThrowingStream<TranscriptEvent, Error> {
        AsyncThrowingStream { continuation in
            Task {
                do {
                    let whisper = try await WhisperEngine.shared.load()
                    let results = try await whisper.transcribe(
                        audioPath: fileURL.path,
                        decodeOptions: decodingOptions(for: whisper, chunking: true)
                    )
                    for segment in results.flatMap(\.segments) {
                        if let text = Self.clean(segment.text) {
                            continuation.yield(.final(text, endTime: TimeInterval(segment.end)))
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
    }

    /// マイク入力をリアルタイムに文字起こしする。`stop()` で終了する。
    /// - Parameter recordingURL: 指定すると、Whisper に渡すのと同じ音声を AAC で保存する。
    public func transcribeMicrophone(recordingTo recordingURL: URL? = nil) -> AsyncThrowingStream<TranscriptEvent, Error> {
        stream { buffer in
            let microphone = MicrophoneSource()
            try microphone.start(sampleRate: Self.sampleRate, recordingTo: recordingURL) { buffer.append($0) }
            self.microphone = microphone
        }
    }

    /// 音声ファイルを実時間のペースで流し込み、マイク入力と同じ処理で文字起こしする。遅延や長時間動作の検証用。
    /// - Parameters:
    ///   - speed: 流し込む速さの倍率。1 で実時間。
    public func transcribeSimulated(fileURL: URL, speed: Double = 1, repeatCount: Int = 1) -> AsyncThrowingStream<TranscriptEvent, Error> {
        stream { buffer in
            let samples = try AudioProcessor.loadAudioAsFloatArray(fromPath: fileURL.path)
            let chunkSize = Self.energyFrameSamples
            let interval = Duration.seconds(Double(chunkSize) / Double(Self.sampleRate) / speed)
            Task {
                let clock = ContinuousClock()
                var next = clock.now
                for _ in 0..<repeatCount {
                    for start in stride(from: 0, to: samples.count, by: chunkSize) {
                        if buffer.snapshot().isFinished { return }
                        buffer.append(Array(samples[start..<min(start + chunkSize, samples.count)]))
                        next = next.advanced(by: interval)
                        try? await clock.sleep(until: next)
                    }
                }
                buffer.finishInput()
            }
        }
    }

    public func stop() async {
        microphone?.stop()
        microphone = nil
        buffer?.finishInput()
    }

    private func stream(startInput: @escaping (SampleBuffer) throws -> Void) -> AsyncThrowingStream<TranscriptEvent, Error> {
        AsyncThrowingStream { continuation in
            Task {
                do {
                    // 入れ直した直後はモデルの読み込みに数分かかる。その間の音声も失わないよう、先に入力を始めてためておく。
                    let buffer = SampleBuffer()
                    self.buffer = buffer
                    try startInput(buffer)
                    let whisper = try await WhisperEngine.shared.load()
                    try await transcribeContinuously(buffer, with: whisper, to: continuation)
                    continuation.finish()
                } catch {
                    await self.stop()
                    continuation.finish(throwing: error)
                }
                self.buffer = nil
            }
        }
    }

    private func transcribeContinuously(
        _ buffer: SampleBuffer,
        with whisper: WhisperKit,
        to continuation: AsyncThrowingStream<TranscriptEvent, Error>.Continuation
    ) async throws {
        let options = decodingOptions(for: whisper, chunking: false)
        var processedCount = 0

        while true {
            let snapshot = buffer.snapshot()
            let window = snapshot.samples
            if snapshot.isFinished {
                if window.isEmpty { break }
            } else if window.count - processedCount < Self.minNewSamples {
                try await Task.sleep(for: Self.pollInterval)
                continue
            }
            processedCount = window.count
            defer { continuation.yield(.progress) }

            let forceConfirm = snapshot.isFinished || window.count >= Self.maxWindowSamples
            if Self.isSilent(window) {
                if forceConfirm {
                    buffer.drop(window.count)
                    processedCount = 0
                }
                continue
            }

            let segments = try await whisper.transcribe(audioArray: window, decodeOptions: options).flatMap(\.segments)
            let words = segments.flatMap { $0.words ?? [] }
            let windowSeconds = Float(window.count) / Float(Self.sampleRate)
            let confirmedCount = forceConfirm
                ? words.count
                : Self.confirmableWordCount(words, windowSeconds: windowSeconds)
            let windowStart = TimeInterval(snapshot.droppedCount) / TimeInterval(Self.sampleRate)
            for sentence in Self.sentences(in: words.prefix(confirmedCount)) {
                if let text = Self.clean(sentence.map(\.word).joined()), let last = sentence.last {
                    continuation.yield(.final(text, endTime: windowStart + TimeInterval(last.end)))
                }
            }
            continuation.yield(.volatile(Self.clean(words.dropFirst(confirmedCount).map(\.word).joined()) ?? ""))

            let dropCount: Int
            if forceConfirm {
                dropCount = window.count
            } else if confirmedCount > 0 {
                // 単語の終了時刻は実際より早めに出ることがあり、そこで切ると語尾が次の区間に残って重複するため、次の単語の開始位置で切る。
                let cutSeconds = confirmedCount < words.count
                    ? words[confirmedCount].start
                    : words[confirmedCount - 1].end + Self.trailingCutMarginSeconds
                dropCount = min(Int(cutSeconds * Float(Self.sampleRate)), window.count)
            } else {
                dropCount = 0
            }
            buffer.drop(dropCount)
            processedCount -= dropCount
        }
    }

    private static func confirmableWordCount(_ words: [WordTiming], windowSeconds: Float) -> Int {
        let stableLimit = windowSeconds - stableMarginSeconds
        let allowClause = windowSeconds >= clauseSplitSeconds
        let index = words.lastIndex { word in
            guard word.end <= stableLimit else { return false }
            let trimmed = word.word.trimmingCharacters(in: .whitespaces)
            return trimmed.hasSuffix(".") || trimmed.hasSuffix("?") || trimmed.hasSuffix("!")
                || (allowClause && trimmed.hasSuffix(","))
        }
        return index.map { $0 + 1 } ?? 0
    }

    /// 字幕 1 行が長くなりすぎないよう、文ごとに分ける。
    private static func sentences(in words: ArraySlice<WordTiming>) -> [[WordTiming]] {
        var result: [[WordTiming]] = []
        var current: [WordTiming] = []
        for word in words {
            current.append(word)
            let trimmed = word.word.trimmingCharacters(in: .whitespaces)
            if trimmed.hasSuffix(".") || trimmed.hasSuffix("?") || trimmed.hasSuffix("!") {
                result.append(current)
                current = []
            }
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    private static func isSilent(_ samples: [Float]) -> Bool {
        stride(from: 0, to: samples.count, by: energyFrameSamples).allSatisfy { start in
            let frame = samples[start..<min(start + energyFrameSamples, samples.count)]
            let meanSquare = frame.reduce(0) { $0 + $1 * $1 } / Float(frame.count)
            return meanSquare.squareRoot() < silenceRMS
        }
    }

    /// ストリーミングでは自前で区間を管理するので、VAD による分割はファイル入力のときだけ使う。
    private func decodingOptions(for whisper: WhisperKit, chunking: Bool) -> DecodingOptions {
        DecodingOptions(
            task: .transcribe,
            language: language,
            skipSpecialTokens: true,
            wordTimestamps: !chunking,
            // プロンプトを渡すと WhisperKit の単語タイムスタンプが崩れるため、ストリーミングでは使わない。
            promptTokens: chunking ? promptTokens(for: whisper) : nil,
            chunkingStrategy: chunking ? .vad : nil
        )
    }

    /// 固有名詞を Whisper のプロンプトに入れて、表記を寄せる。
    private func promptTokens(for whisper: WhisperKit) -> [Int]? {
        guard let tokenizer = whisper.tokenizer, !vocabulary.isEmpty else { return nil }
        let prompt = " " + vocabulary.joined(separator: ", ") + "."
        return tokenizer.encode(text: prompt).filter { $0 < tokenizer.specialTokens.specialTokenBegin }
    }

    private static func clean(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
