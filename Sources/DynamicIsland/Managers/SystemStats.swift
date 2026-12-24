import Foundation
import Combine

/// İşlemci ve bellek kullanımı. Yalnızca sistem kartı ekrandayken örneklenir.
@MainActor
final class SystemStats: ObservableObject {
    @Published private(set) var cpuUsage: Double = 0        // 0...1
    @Published private(set) var memoryUsage: Double = 0     // 0...1
    @Published private(set) var memoryUsedGB: Double = 0

    let memoryTotalGB = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824

    private var last: (idle: UInt64, total: UInt64) = (0, 0)
    private var timer: Timer?

    deinit { timer?.invalidate() }

    func setActive(_ active: Bool) {
        guard active != (timer != nil) else { return }
        timer?.invalidate()
        timer = nil
        guard active else { return }
        // İşlemci oranı iki okumanın farkıdır; ilk değer bir sonraki turda gelir.
        last = Self.cpuTicks()
        sampleMemory()
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.sample() }
        }
        timer.tolerance = 0.4
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func sample() {
        let now = Self.cpuTicks()
        let idle = Double(now.idle >= last.idle ? now.idle - last.idle : 0)
        let total = Double(now.total >= last.total ? now.total - last.total : 0)
        if total > 0 { cpuUsage = min(max(1 - idle / total, 0), 1) }
        last = now
        sampleMemory()
    }

    private func sampleMemory() {
        guard let used = Self.usedMemoryBytes() else { return }
        memoryUsedGB = Double(used) / 1_073_741_824
        memoryUsage = min(memoryUsedGB / max(memoryTotalGB, 0.1), 1)
    }

    // MARK: - Low-level readers

    nonisolated private static func cpuTicks() -> (idle: UInt64, total: UInt64) {
        var info = host_cpu_load_info_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size
        )
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return (0, 0) }
        let user = UInt64(info.cpu_ticks.0)
        let system = UInt64(info.cpu_ticks.1)
        let idle = UInt64(info.cpu_ticks.2)
        let nice = UInt64(info.cpu_ticks.3)
        return (idle, user + system + idle + nice)
    }

    nonisolated private static func usedMemoryBytes() -> UInt64? {
        var stats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size
        )
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        var pageSize: vm_size_t = 0
        host_page_size(mach_host_self(), &pageSize)
        let used = UInt64(stats.active_count)
            &+ UInt64(stats.wire_count)
            &+ UInt64(stats.compressor_page_count)
        return used &* UInt64(pageSize)
    }
}
