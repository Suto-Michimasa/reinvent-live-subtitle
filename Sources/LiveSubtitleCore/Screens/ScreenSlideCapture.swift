#if os(macOS)
import AppKit

/// 画面の範囲を選んでスライドとして撮る。
enum ScreenSlideCapture {
    /// スライドの文字が読める範囲で、容量を抑える。iPhone のカメラと揃える。
    private static let jpegQuality = 0.7

    struct CaptureFailed: Error {}

    /// 範囲を選ばずに Esc で抜けたときは nil を返す。
    static func selectRegion() async -> Result<Data, CaptureFailed>? {
        let url = FileManager.default.temporaryDirectory.appending(path: "slide-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: url) }
        let process = Process()
        process.executableURL = URL(filePath: "/usr/sbin/screencapture")
        // -i は範囲かウィンドウを選ばせる。-x はセッション中にシャッター音を鳴らさないため。
        process.arguments = ["-i", "-x", url.path]
        let didRun: Bool = await withCheckedContinuation { continuation in
            process.terminationHandler = { _ in continuation.resume(returning: true) }
            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                continuation.resume(returning: false)
            }
        }
        guard didRun else { return .failure(CaptureFailed()) }
        guard let png = try? Data(contentsOf: url) else { return nil }
        guard let jpeg = NSBitmapImageRep(data: png)?.representation(using: .jpeg, properties: [.compressionFactor: jpegQuality]) else {
            return .failure(CaptureFailed())
        }
        return .success(jpeg)
    }
}
#endif
