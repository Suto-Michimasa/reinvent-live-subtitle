import FoundationModels

/// 直近の話の要約。たたんだ表示でも何の話か分かるよう、話題の見出しと要点を分けて出させる。
@Generable
public struct LiveDigest: Equatable, Sendable {
    @Guide(description: "今話している話題を表す日本語の短い見出し。20 文字以内")
    public let topic: String
    @Guide(description: "直近の話の要点。日本語で 1 項目 1 文", .count(1...3))
    public let points: [String]

    public var markdown: String {
        "**\(topic)**\n\n" + points.map { "- \($0)" }.joined(separator: "\n")
    }
}

/// 端末内の Apple Intelligence で、直近の話の要点を日本語でまとめる。ネットワークは使わない。
struct LiveSummarizer {
    static var isAvailable: Bool { SystemLanguageModel.default.isAvailable }

    /// 翻訳済みの日本語ではなく英語の原文を渡す。機械翻訳の誤りを要約に持ち込まないため。
    func summarize(_ englishSentences: [String]) async throws -> LiveDigest {
        // 要約ごとに新しいセッションを作る。続けて使うと会話履歴がコンテキストを圧迫するため。
        let session = LanguageModelSession(instructions: """
            英語の講演を書き起こした文を渡します。直近の話の内容を日本語でまとめてください。
            書き起こしには聞き間違いが含まれることがあります。AWS のサービス名や固有名詞は英語のまま書いてください。
            """)
        return try await session.respond(to: englishSentences.joined(separator: "\n"), generating: LiveDigest.self).content
    }
}
