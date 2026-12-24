import Combine
import Foundation
import IOKit.ps

/// Pil ve şarj durumu. Sistem değişikliği kendisi haber verir; yoklama yapılmaz.
@MainActor
final class PowerMonitor: ObservableObject {
    struct State: Equatable {
        var level: Int
        var isPluggedIn: Bool
        var isCharging: Bool
    }

    enum Event: Equatable {
        case connected(level: Int)
        case low(level: Int)
    }

    nonisolated static let lowLevels = [20, 10, 5]

    /// Pilsiz Mac'lerde nil.
    @Published private(set) var state: State?
    let events = PassthroughSubject<Event, Never>()

    private var source: CFRunLoopSource?

    init() {
        state = Self.read()
        let context = Unmanaged.passUnretained(self).toOpaque()
        source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let monitor = Unmanaged<PowerMonitor>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { monitor.update(PowerMonitor.read()) }
        }, context)?.takeRetainedValue()
        if let source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes) }
    }

    deinit { if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) } }

    private func update(_ new: State?) {
        let old = state
        guard new != old else { return }
        state = new
        guard let old, let new, let event = Self.event(from: old, to: new) else { return }
        events.send(event)
    }

    /// Fiş takılınca bir kez; pil bir eşiğin altına inerken eşik başına bir kez.
    nonisolated static func event(from old: State, to new: State) -> Event? {
        if new.isPluggedIn, !old.isPluggedIn { return .connected(level: new.level) }
        if !new.isPluggedIn, lowLevels.contains(where: { old.level > $0 && new.level <= $0 }) { return .low(level: new.level) }
        return nil
    }

    nonisolated private static func read() -> State? {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in list {
            guard let info = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any],
                  let capacity = info[kIOPSCurrentCapacityKey] as? Int,
                  let maximum = info[kIOPSMaxCapacityKey] as? Int, maximum > 0 else { continue }
            return State(
                level: Int((Double(capacity) / Double(maximum) * 100).rounded()),
                isPluggedIn: info[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue,
                isCharging: info[kIOPSIsChargingKey] as? Bool ?? false
            )
        }
        return nil
    }
}
