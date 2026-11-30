import Foundation

/// 確定した区間を `drop` で捨てないと、長時間の録音でメモリが増え続ける。
final class SampleBuffer: @unchecked Sendable {
    struct Snapshot {
        let samples: [Float]
        /// これまでに捨てたサンプル数。`samples[0]` が録音開始から何サンプル目かを表す。
        let droppedCount: Int
        let isFinished: Bool
    }

    private let lock = NSLock()
    private var samples: [Float] = []
    private var droppedCount = 0
    private var isFinished = false

    func append(_ newSamples: [Float]) {
        lock.withLock { samples.append(contentsOf: newSamples) }
    }

    func finishInput() {
        lock.withLock { isFinished = true }
    }

    func snapshot() -> Snapshot {
        lock.withLock { Snapshot(samples: samples, droppedCount: droppedCount, isFinished: isFinished) }
    }

    func drop(_ count: Int) {
        lock.withLock {
            let count = min(count, samples.count)
            samples.removeFirst(count)
            droppedCount += count
        }
    }
}
