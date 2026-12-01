import Foundation

/// 保存済みのセッションを、`SessionRecord` が書いた `transcript.md` から読み戻したもの。
public struct SavedSession: Identifiable, Sendable {
    public enum Entry: Sendable, Equatable {
        case line(time: TimeInterval, english: String, japanese: String)
        case slide(time: TimeInterval, path: String)
        case summary(time: TimeInterval, markdown: String)
    }

    public let directory: URL
    public let heading: String
    public let startedLabel: String?
    public let entries: [Entry]
    /// 最後の状態がブックマーク済みの英文。解除も追記で残るため、末尾まで読んで決める。
    public let bookmarkedEnglish: Set<String>

    public var id: URL { directory }
    public var audioURL: URL? {
        let url = directory.appending(path: "audio.m4a")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// 新しいものが先。
    public static func loadAll(in root: URL = SessionRecord.rootDirectory) -> [SavedSession] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return folders
            .compactMap(load(from:))
            .sorted { $0.directory.lastPathComponent > $1.directory.lastPathComponent }
    }

    public static func load(from directory: URL) -> SavedSession? {
        guard let text = try? String(contentsOf: directory.appending(path: "transcript.md"), encoding: .utf8) else { return nil }
        return parse(text, directory: directory)
    }

    static func parse(_ text: String, directory: URL) -> SavedSession {
        var heading = directory.lastPathComponent
        var startedLabel: String?
        var entries: [Entry] = []
        var bookmarked = Set<String>()
        var pendingEnglish: (time: TimeInterval, text: String)?
        var summary: (time: TimeInterval, lines: [String])?

        func flushSummary() {
            guard let current = summary else { return }
            let markdown = current.lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !markdown.isEmpty { entries.append(.summary(time: current.time, markdown: markdown)) }
            summary = nil
        }

        for line in text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
            if line.hasPrefix("# ") {
                heading = String(line.dropFirst(2))
            } else if let match = line.firstMatch(of: #/^- (?:録音)?開始: (.+)$/#) {
                startedLabel = String(match.1)
            } else if let match = line.firstMatch(of: #/^## 要約（〜(\d+):(\d\d):(\d\d)）$/#) {
                flushSummary()
                summary = (seconds(match.1, match.2, match.3), [])
            } else if let match = line.firstMatch(of: #/^- \[(\d+):(\d\d):(\d\d)\] (.*)$/#) {
                flushSummary()
                let time = seconds(match.1, match.2, match.3)
                let body = String(match.4)
                if body.hasPrefix("EN: ") {
                    pendingEnglish = (time, String(body.dropFirst(4)))
                } else if body.hasPrefix("★ ブックマーク: ") {
                    bookmarked.insert(String(body.dropFirst("★ ブックマーク: ".count)))
                } else if body.hasPrefix("☆ ブックマーク解除: ") {
                    bookmarked.remove(String(body.dropFirst("☆ ブックマーク解除: ".count)))
                } else if let slide = body.firstMatch(of: #/^スライド: !\[\]\((.+)\)$/#) {
                    entries.append(.slide(time: time, path: String(slide.1)))
                }
            } else if let match = line.firstMatch(of: #/^  - JA: (.*)$/#), let english = pendingEnglish {
                entries.append(.line(time: english.time, english: english.text, japanese: String(match.1)))
                pendingEnglish = nil
            } else if summary != nil {
                summary?.lines.append(line)
            }
        }
        flushSummary()
        return SavedSession(directory: directory, heading: heading, startedLabel: startedLabel, entries: entries, bookmarkedEnglish: bookmarked)
    }

    private static func seconds(_ hours: Substring, _ minutes: Substring, _ seconds: Substring) -> TimeInterval {
        TimeInterval((Int(hours) ?? 0) * 3600 + (Int(minutes) ?? 0) * 60 + (Int(seconds) ?? 0))
    }
}
