import Foundation

/// re:Invent の予約・お気に入りのセッション。Claude Code で awsevents MCP から書き出した
/// `schedule/reinvent2026.json` を `Documents/LiveSubtitle/schedule.json` に置いて使う。
public struct ScheduledSession: Codable, Identifiable, Hashable, Sendable {
    public let sessionId: String
    public let code: String
    public let title: String
    public let start: Date
    public let end: Date
    public let room: String?
    /// 席を予約したセッション。お気に入りだけのものより、実際に聞きに行く可能性が高い。
    public let reserved: Bool
    public let type: String?

    public var id: String { sessionId }

    /// 早めに着席して始めることが多いため、開始前のこの時間からそのセッションとみなす。
    private static let leadTime: TimeInterval = 15 * 60

    public static var fileURL: URL { SessionRecord.rootDirectory.appending(path: "schedule.json") }

    /// ノベルティ配布やパーティーなど、字幕を付ける話がない種別。お気に入りに入っていても予定に出さない。
    static let typesWithoutTalk: Set<String> = ["Featured experience", "Ancillary"]

    public static func loadAll() -> [ScheduledSession] {
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        return parse(data)
    }

    static func parse(_ data: Data) -> [ScheduledSession] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return ((try? decoder.decode([ScheduledSession].self, from: data)) ?? [])
            .filter { !typesWithoutTalk.contains($0.type ?? "") }
            .sorted { $0.start < $1.start }
    }

    /// 時間が重なるときは、予約済みを優先し、次に短いものを選ぶ。
    /// 予定には終日のノベルティ配布なども入っていて、長いものを選ぶと実際の講演が隠れるため。
    public static func current(in sessions: [ScheduledSession], at date: Date = .now) -> ScheduledSession? {
        sessions
            .filter { $0.start.addingTimeInterval(-leadTime) <= date && date < $0.end }
            .min { lhs, rhs in
                if lhs.reserved != rhs.reserved { return lhs.reserved }
                return lhs.end.timeIntervalSince(lhs.start) < rhs.end.timeIntervalSince(rhs.start)
            }
    }
}
