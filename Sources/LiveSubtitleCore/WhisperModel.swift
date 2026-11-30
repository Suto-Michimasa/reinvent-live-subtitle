import Foundation

/// 端末で選べる Whisper のモデル。名前は argmaxinc/whisperkit-coreml のフォルダ名。
public enum WhisperModel: String, CaseIterable, Identifiable, Sendable {
    case largeV3Turbo = "openai_whisper-large-v3-v20240930"
    /// iPhone では largeV3Turbo の処理が実時間に追いつかなかったため、圧縮してリアルタイム向けに最適化した版を標準にする。
    case largeV3TurboCompressed = "openai_whisper-large-v3-v20240930_turbo_632MB"
    case smallEnglish = "openai_whisper-small.en_217MB"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .largeV3Turbo: "標準（1.5GB）"
        case .largeV3TurboCompressed: "軽量（632MB）"
        case .smallEnglish: "最軽量・英語のみ（217MB）"
        }
    }

    public static let userDefaultsKey = "whisperModel"

    #if os(iOS)
    public static let platformDefault = WhisperModel.largeV3TurboCompressed
    #else
    public static let platformDefault = WhisperModel.largeV3Turbo
    #endif

    /// 環境変数 WHISPER_MODEL（比較用）、アプリの設定、端末ごとの標準の順に決める。
    static var selectedName: String {
        ProcessInfo.processInfo.environment["WHISPER_MODEL"]
            ?? UserDefaults.standard.string(forKey: userDefaultsKey)
            ?? platformDefault.rawValue
    }

    /// ダウンロード済みならその場所を返す。モデル名だけ渡すと毎回 Hugging Face に問い合わせ、オフラインの会場で読み込みが止まるため。
    /// iPhone には Mac からこの場所へモデルをコピーしておける（scripts/install-ios.sh）。
    static func downloadedFolder(for name: String) -> URL? {
        let folder = URL.documentsDirectory.appending(path: "huggingface/models/argmaxinc/whisperkit-coreml/\(name)")
        let weights = ["AudioEncoder", "TextDecoder"].map { folder.appending(path: "\($0).mlmodelc/weights/weight.bin").path }
        return weights.allSatisfy(FileManager.default.fileExists(atPath:)) ? folder : nil
    }
}
