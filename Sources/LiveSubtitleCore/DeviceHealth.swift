import Foundation

/// 端末の熱とメモリ。iPhone は熱くなると処理速度が落ち、字幕が遅れる原因になるため、画面と計測ログに出す。
public struct DeviceHealth: Equatable, Sendable {
    public let thermalState: ProcessInfo.ThermalState
    /// このアプリが使っているメモリ（MB）。
    public let memoryMB: Int

    /// iOS が処理速度を落とし始める段階。ここからは要約を止めて字幕を優先する。
    public var isHot: Bool { thermalState == .serious || thermalState == .critical }

    public var thermalLabel: String {
        switch thermalState {
        case .nominal: "平常"
        case .fair: "やや高温"
        case .serious: "高温"
        case .critical: "危険な高温"
        @unknown default: "不明"
        }
    }

    public static func current() -> DeviceHealth {
        DeviceHealth(thermalState: ProcessInfo.processInfo.thermalState, memoryMB: residentMemoryMB())
    }

    private static func residentMemoryMB() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? Int(info.phys_footprint / 1_048_576) : 0
    }
}
