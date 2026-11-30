import Foundation
@testable import LiveSubtitleCore
import Testing

struct SavedSessionTests {
    @Test func SessionRecordが書いた記録を読み戻せる() throws {
        let record = try SessionRecord.create(code: "TEST-READ", title: "Reading back", startedAt: .now)
        defer { try? FileManager.default.removeItem(at: record.directory) }
        record.appendLine(english: "First.", japanese: "一つ目。", time: 5)
        record.appendBookmark(english: "First.", isOn: true, time: 5)
        record.appendLine(english: "Second.", japanese: "二つ目。", time: 3661)
        record.appendBookmark(english: "Second.", isOn: true, time: 3661)
        record.appendBookmark(english: "Second.", isOn: false, time: 3661)
        let slide = try record.saveSlide(Data([1]), time: 10)
        record.appendSummary("**話題**\n\n- 要点 1\n- 要点 2", time: 300)
        record.appendLine(english: "Third.", japanese: "三つ目。", time: 301)

        let session = SavedSession.parse(try String(contentsOf: record.transcriptURL, encoding: .utf8), directory: record.directory)

        #expect(session.heading == "TEST-READ: Reading back")
        #expect(session.startedLabel != nil)
        #expect(session.entries == [
            .line(time: 5, english: "First.", japanese: "一つ目。"),
            .line(time: 3661, english: "Second.", japanese: "二つ目。"),
            .slide(time: 10, path: slide),
            .summary(time: 300, markdown: "**話題**\n\n- 要点 1\n- 要点 2"),
            .line(time: 301, english: "Third.", japanese: "三つ目。"),
        ])
        #expect(session.bookmarkedEnglish == ["First."])
    }
}
