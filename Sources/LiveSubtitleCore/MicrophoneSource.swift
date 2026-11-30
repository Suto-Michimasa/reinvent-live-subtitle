import AVFoundation

/// Whisper は 16kHz モノラルの入力しか受け付けないため、マイク入力を変換する。
final class MicrophoneSource: @unchecked Sendable {
    enum SourceError: Error, CustomStringConvertible {
        case converterUnavailable

        var description: String { "マイク入力を変換する AVAudioConverter を作れませんでした" }
    }

    private static let tapBufferSize: AVAudioFrameCount = 4096

    /// 16kHz モノラルの音声には 32kbps で足り、1 時間でおよそ 18MB に収まる。
    private static let recordingBitRate = 32_000

    private let engine = AVAudioEngine()
    private var recordingFile: AVAudioFile?

    func start(sampleRate: Int, recordingTo recordingURL: URL?, onSamples: @escaping @Sendable ([Float]) -> Void) throws {
        #if os(iOS)
        try AVAudioSession.sharedInstance().setCategory(.record, mode: .default)
        try AVAudioSession.sharedInstance().setActive(true)
        #endif
        let inputFormat = engine.inputNode.outputFormat(forBus: 0)
        guard
            let outputFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(sampleRate), channels: 1, interleaved: false),
            let converter = AVAudioConverter(from: inputFormat, to: outputFormat)
        else {
            throw SourceError.converterUnavailable
        }
        let recordingFile = try recordingURL.map { url in
            try AVAudioFile(
                forWriting: url,
                settings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC,
                    AVSampleRateKey: sampleRate,
                    AVNumberOfChannelsKey: 1,
                    AVEncoderBitRateKey: Self.recordingBitRate,
                ],
                commonFormat: .pcmFormatFloat32,
                interleaved: false
            )
        }
        self.recordingFile = recordingFile
        engine.inputNode.installTap(onBus: 0, bufferSize: Self.tapBufferSize, format: inputFormat) { buffer, _ in
            guard let converted = Self.convert(buffer, with: converter, to: outputFormat),
                  let channel = converted.floatChannelData?[0]
            else { return }
            try? recordingFile?.write(from: converted)
            onSamples(Array(UnsafeBufferPointer(start: channel, count: Int(converted.frameLength))))
        }
        engine.prepare()
        try engine.start()
    }

    func stop() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        // AVAudioFile は解放時にファイルを閉じて m4a を書き終える。
        recordingFile = nil
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }

    private static func convert(_ buffer: AVAudioPCMBuffer, with converter: AVAudioConverter, to format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let ratio = format.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up))
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
        var consumed = false
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            if consumed {
                status.pointee = .noDataNow
                return nil
            }
            consumed = true
            status.pointee = .haveData
            return buffer
        }
        return error == nil ? output : nil
    }
}
