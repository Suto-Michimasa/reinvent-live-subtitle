import Foundation
import LiveSubtitleCore

// 使い方:
//   swift run transcribe-file <音声ファイル> [--no-translate]
//   swift run transcribe-file <音声ファイル> --stream [--speed N] [--repeat N] [--no-translate]
//     --stream: マイク入力と同じ処理で、実時間のペースで流し込む（遅延と長時間動作の検証用）
let arguments = Array(CommandLine.arguments.dropFirst())
func option(_ name: String) -> String? {
    guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else { return nil }
    return arguments[index + 1]
}
let optionValues = Set(["--speed", "--repeat"].compactMap(option))
guard let path = arguments.first(where: { !$0.hasPrefix("--") && !optionValues.contains($0) }) else {
    FileHandle.standardError.write(Data("usage: transcribe-file <audio-file> [--stream [--speed N] [--repeat N]] [--no-translate]\n".utf8))
    exit(64)
}
let isStreaming = arguments.contains("--stream")
let speed = option("--speed").flatMap(Double.init) ?? 1
let repeatCount = option("--repeat").flatMap(Int.init) ?? 1
let shouldTranslate = !arguments.contains("--no-translate")

var translator: Translator?
if shouldTranslate {
    do {
        translator = try await Translator.installed()
    } catch {
        print("[翻訳なしで続行] \(error)")
    }
}

func residentMemoryMB() -> Double {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
    let result = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
    }
    return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
}

try await Transcriber.prepare()
let transcriber = Transcriber()
let url = URL(fileURLWithPath: path)
let events = isStreaming
    ? transcriber.transcribeSimulated(fileURL: url, speed: speed, repeatCount: repeatCount)
    : transcriber.transcribe(fileURL: url)

let start = Date()
var latencies: [Double] = []
var peakMemory = 0.0
do {
    for try await event in events {
        guard case .final(let english, let endTime) = event else { continue }
        let elapsed = Date().timeIntervalSince(start)
        peakMemory = max(peakMemory, residentMemoryMB())
        var line = String(format: "[%7.1fs] EN: %@", elapsed, english)
        if isStreaming {
            // 実時間に換算した、話し終わりから確定までの遅れ。
            let latency = (elapsed * speed - endTime) / speed
            latencies.append(latency)
            line += String(format: "  (遅延 %.1fs, mem %.0fMB)", latency, residentMemoryMB())
        }
        print(line)
        if let translator {
            print("            JA: \(try await translator.translate(english))")
        }
    }
} catch {
    print("error: \(error)")
    exit(1)
}
print(String(format: "done in %.1fs", Date().timeIntervalSince(start)))
if !latencies.isEmpty {
    let sorted = latencies.sorted()
    print(String(format: "遅延: 中央値 %.1fs / 最大 %.1fs / 件数 %d, ピークメモリ %.0fMB",
                 sorted[sorted.count / 2], sorted.last!, sorted.count, peakMemory))
}
