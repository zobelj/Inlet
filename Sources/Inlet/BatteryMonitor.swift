import Foundation
import IOKit.ps

@MainActor
final class BatteryMonitor: ObservableObject {
    @Published private(set) var hasBattery = false
    @Published private(set) var level = 100
    @Published private(set) var isCharging = false
    @Published private(set) var onAC = true

    /// Called when the Mac is plugged in or unplugged: (onAC, level).
    var onPowerSourceChange: ((Bool, Int) -> Void)?

    private var source: CFRunLoopSource?

    func start() {
        refresh(notify: false)
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let src = IOPSNotificationCreateRunLoopSource({ ctx in
            guard let ctx else { return }
            let monitor = Unmanaged<BatteryMonitor>.fromOpaque(ctx).takeUnretainedValue()
            MainActor.assumeIsolated { monitor.refresh(notify: true) }
        }, context)?.takeRetainedValue() else { return }
        source = src
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .defaultMode)
    }

    private func refresh(notify: Bool) {
        let info = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        let list = IOPSCopyPowerSourcesList(info).takeRetainedValue() as [CFTypeRef]
        for ps in list {
            guard let desc = IOPSGetPowerSourceDescription(info, ps)?.takeUnretainedValue() as? [String: Any],
                  desc[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else { continue }
            let wasOnAC = onAC
            hasBattery = true
            let current = desc[kIOPSCurrentCapacityKey] as? Int ?? 0
            let max = desc[kIOPSMaxCapacityKey] as? Int ?? 100
            level = max > 0 ? Int((Double(current) / Double(max) * 100).rounded()) : current
            isCharging = desc[kIOPSIsChargingKey] as? Bool ?? false
            onAC = desc[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
            if notify && wasOnAC != onAC { onPowerSourceChange?(onAC, level) }
            return
        }
        hasBattery = false
    }
}
