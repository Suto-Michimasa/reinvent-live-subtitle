import Foundation
import Translation

public enum TranslatorError: Error, CustomStringConvertible {
    case notInstalled(LanguageAvailability.Status)

    public var description: String {
        switch self {
        case .notInstalled(let status):
            "英語→日本語の翻訳モデルが端末にありません（status: \(status)）。システム設定 > 一般 > 言語と地域 > 翻訳言語 から英語と日本語をダウンロードしてください"
        }
    }
}

/// Translation framework による端末内の英日翻訳。
public final class Translator: @unchecked Sendable {
    public static let source = Locale.Language(identifier: "en")
    public static let target = Locale.Language(identifier: "ja")

    private let session: TranslationSession

    public init(session: TranslationSession) {
        self.session = session
    }

    /// 翻訳モデルがインストール済みの場合のみ作成できる。未インストールの場合は SwiftUI の `.translationTask` でダウンロードを促す。
    public static func installed() async throws -> Translator {
        let status = await LanguageAvailability().status(from: source, to: target)
        guard status == .installed else { throw TranslatorError.notInstalled(status) }
        return Translator(session: TranslationSession(installedSource: source, target: target))
    }

    public func translate(_ text: String) async throws -> String {
        try await session.translate(text).targetText
    }
}
