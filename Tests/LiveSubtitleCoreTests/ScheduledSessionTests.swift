import Foundation
@testable import LiveSubtitleCore
import Testing

struct ScheduledSessionTests {
    private func session(_ code: String, _ start: String, _ end: String, reserved: Bool = false) -> ScheduledSession {
        let parse = { (time: String) in try! Date("2026-12-01T\(time):00-08:00", strategy: .iso8601) }
        return ScheduledSession(sessionId: code, code: code, title: code, start: parse(start), end: parse(end), room: nil, reserved: reserved, type: nil)
    }

    private func at(_ time: String) -> Date {
        try! Date("2026-12-01T\(time):00-08:00", strategy: .iso8601)
    }

    @Test func 終日のイベントより予約済みの講演を選ぶ() {
        let sessions = [session("ALLDAY", "08:00", "17:30"), session("DEMO101", "16:30", "17:30", reserved: true)]
        #expect(ScheduledSession.current(in: sessions, at: at("16:40"))?.code == "DEMO101")
    }

    @Test func 予約がなければ短いほうを選ぶ() {
        let sessions = [session("ALLDAY", "08:00", "17:30"), session("DEMO202", "16:30", "17:30")]
        #expect(ScheduledSession.current(in: sessions, at: at("16:40"))?.code == "DEMO202")
    }

    @Test func 開始15分前から選び終了後は選ばない() {
        let sessions = [session("KEYNOTE1", "08:30", "10:30")]
        #expect(ScheduledSession.current(in: sessions, at: at("08:14")) == nil)
        #expect(ScheduledSession.current(in: sessions, at: at("08:15"))?.code == "KEYNOTE1")
        #expect(ScheduledSession.current(in: sessions, at: at("10:30")) == nil)
    }

    @Test func 講演のないアクティビティは予定に出さない() {
        func entry(_ code: String, _ type: String) -> String {
            #"{"sessionId":"\#(code)","code":"\#(code)","title":"t","start":"2026-12-01T08:00:00-08:00","end":"2026-12-01T09:00:00-08:00","room":null,"type":"\#(type)","reserved":false,"abstract":""}"#
        }
        let json = "[\(entry("PATCH", "Featured experience")),\(entry("PARTY", "Ancillary")),\(entry("KEYNOTE1", "Keynote")),\(entry("GAME301", "Gamified learning"))]"
        #expect(Set(ScheduledSession.parse(Data(json.utf8)).map(\.code)) == ["KEYNOTE1", "GAME301"])
    }
}
