import Foundation

/// 1 回の聞き取りの記録。`Documents/LiveSubtitle/<開始日時>_<セッション ID>/` に字幕と録音をまとめ、
/// あとで Claude にフォルダごと渡して振り返れるようにする。
public struct SessionRecord: Sendable {
    public let directory: URL
    public var transcriptURL: URL { directory.appending(path: "transcript.md") }
    public var audioURL: URL { directory.appending(path: "audio.m4a") }

    public static var rootDirectory: URL { URL.documentsDirectory.appending(path: "LiveSubtitle") }

    /// - Parameters:
    ///   - code: re:Invent のセッション ID（例: SVS301）など。フォルダ名に使う。
    ///   - title: 見出しに使う。予定から選んだときのセッション名。
    public static func create(code: String, title: String?, startedAt: Date = .now) throws -> SessionRecord {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd_HHmm"
        let safeCode = code
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: CharacterSet(charactersIn: "/:\\"))
            .joined(separator: "-")
        let name = [formatter.string(from: startedAt), safeCode].filter { !$0.isEmpty }.joined(separator: "_")
        // 誤って停止して同じ分のうちに再開しても、前の字幕と録音を上書きしない。
        var directory = rootDirectory.appending(path: name)
        var suffix = 2
        while FileManager.default.fileExists(atPath: directory.path) {
            directory = rootDirectory.appending(path: "\(name)_\(suffix)")
            suffix += 1
        }
        let record = SessionRecord(directory: directory)
        try FileManager.default.createDirectory(at: record.directory, withIntermediateDirectories: true)
        // 振り返りで予定（現地時刻）と突き合わせられるよう、タイムゾーンを付けて書く。
        formatter.dateFormat = "yyyy-MM-dd HH:mm zzz"
        let startedLabel = formatter.string(from: startedAt)
        let heading = [safeCode, title].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ": ")
        let header = "# \(heading.isEmpty ? "無題のセッション" : heading)\n\n- 録音開始: \(startedLabel)\n"
        try Data(header.utf8).write(to: record.transcriptURL)
        return record
    }

    /// `time` は録音開始からの秒数。録音のどこを聞き直せばよいか分かるように残す。
    public func appendLine(english: String, japanese: String, time: TimeInterval) {
        append("\n- [\(Self.timestamp(time))] EN: \(english)\n  - JA: \(japanese)\n")
    }

    public func appendSummary(_ summary: String, time: TimeInterval) {
        append("\n## 要約（〜\(Self.timestamp(time))）\n\n\(summary)\n")
    }

    /// 取り消しも追記で残す。記録は追記だけにして、途中で落ちても壊れないようにするため。
    public func appendBookmark(english: String, isOn: Bool, time: TimeInterval) {
        append("\n- [\(Self.timestamp(time))] \(isOn ? "★ ブックマーク" : "☆ ブックマーク解除"): \(english)\n")
    }

    /// - Returns: 記録のフォルダからの相対パス。
    @discardableResult
    public func saveSlide(_ jpeg: Data, time: TimeInterval) throws -> String {
        let slides = directory.appending(path: "slides")
        try FileManager.default.createDirectory(at: slides, withIntermediateDirectories: true)
        let stem = "slides/\(Self.timestamp(time).replacingOccurrences(of: ":", with: "-"))"
        var path = "\(stem).jpg"
        var suffix = 2
        while FileManager.default.fileExists(atPath: directory.appending(path: path).path) {
            path = "\(stem)_\(suffix).jpg"
            suffix += 1
        }
        try jpeg.write(to: directory.appending(path: path))
        append("\n- [\(Self.timestamp(time))] スライド: ![](\(path))\n")
        return path
    }

    private func append(_ text: String) {
        let data = Data(text.utf8)
        guard let handle = try? FileHandle(forWritingTo: transcriptURL) else { return }
        defer { try? handle.close() }
        handle.seekToEndOfFile()
        handle.write(data)
    }

    static func timestamp(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        return String(format: "%02d:%02d:%02d", total / 3600, total / 60 % 60, total % 60)
    }
}
