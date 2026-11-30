import Foundation
@testable import LiveSubtitleCore
import Testing

struct SessionRecordTests {
    private func makeRecord(code: String = "DEMO101", title: String? = "Demo session title") throws -> SessionRecord {
        let record = try SessionRecord.create(code: code, title: title, startedAt: .now)
        return record
    }

    private func transcript(_ record: SessionRecord) throws -> String {
        try String(contentsOf: record.transcriptURL, encoding: .utf8)
    }

    @Test func フォルダ名にコードを使い見出しにタイトルを書く() throws {
        let record = try makeRecord()
        defer { try? FileManager.default.removeItem(at: record.directory) }
        #expect(record.directory.lastPathComponent.hasSuffix("_DEMO101"))
        #expect(try transcript(record).hasPrefix("# DEMO101: Demo session title\n"))
    }

    @Test func 字幕とブックマークを時刻付きで追記する() throws {
        let record = try makeRecord(code: "TEST-RECORD", title: nil)
        defer { try? FileManager.default.removeItem(at: record.directory) }
        record.appendLine(english: "Hello.", japanese: "こんにちは。", time: 3725)
        record.appendBookmark(english: "Hello.", isOn: true, time: 3725)
        let text = try transcript(record)
        #expect(text.contains("- [01:02:05] EN: Hello.\n  - JA: こんにちは。\n"))
        #expect(text.contains("- [01:02:05] ★ ブックマーク: Hello.\n"))
    }

    @Test func 同じ秒のスライドは上書きしない() throws {
        let record = try makeRecord(code: "TEST-SLIDE", title: nil)
        defer { try? FileManager.default.removeItem(at: record.directory) }
        let first = try record.saveSlide(Data([1]), time: 61)
        let second = try record.saveSlide(Data([2]), time: 61)
        #expect(first == "slides/00-01-01.jpg")
        #expect(second == "slides/00-01-01_2.jpg")
        #expect(try Data(contentsOf: record.directory.appending(path: first)) == Data([1]))
        #expect(try transcript(record).contains("スライド: ![](slides/00-01-01_2.jpg)"))
    }

    @Test func 同じ分に同じセッションを始め直しても前の記録を残す() throws {
        let startedAt = Date.now
        let first = try SessionRecord.create(code: "TEST-RESTART", title: nil, startedAt: startedAt)
        defer { try? FileManager.default.removeItem(at: first.directory) }
        first.appendLine(english: "Before the restart.", japanese: "再開前。", time: 1)
        let second = try SessionRecord.create(code: "TEST-RESTART", title: nil, startedAt: startedAt)
        defer { try? FileManager.default.removeItem(at: second.directory) }
        #expect(first.directory != second.directory)
        #expect(try transcript(first).contains("Before the restart."))
    }
}
