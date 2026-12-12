import Observation
import UIKit

enum ExternalPowerState {
    case unknown, unplugged, connected

    init(batteryState: UIDevice.BatteryState) {
        switch batteryState {
        case .unplugged: self = .unplugged
        case .charging, .full: self = .connected
        case .unknown: self = .unknown
        @unknown default: self = .unknown
        }
    }
}

@MainActor
@Observable
final class DevicePowerMonitor {
    static let shared = DevicePowerMonitor()

    private(set) var powerState: ExternalPowerState = .unknown
    @ObservationIgnored private var observerCount = 0
    @ObservationIgnored private var wasBatteryMonitoringEnabled = false

    private init() {}

    // The view owns the task. Cancellation releases its share of the device-wide setting.
    func observe() async {
        guard !Task.isCancelled else { return }

        let device = UIDevice.current
        let notifications = NotificationCenter.default.notifications(
            named: UIDevice.batteryStateDidChangeNotification,
            object: device
        )
        if observerCount == 0 {
            wasBatteryMonitoringEnabled = device.isBatteryMonitoringEnabled
            if !wasBatteryMonitoringEnabled {
                device.isBatteryMonitoringEnabled = true
            }
        }
        observerCount += 1
        defer {
            observerCount -= 1
            if observerCount == 0 {
                if !wasBatteryMonitoringEnabled {
                    device.isBatteryMonitoringEnabled = false
                }
                powerState = .unknown
            }
        }

        powerState = ExternalPowerState(batteryState: device.batteryState)
        for await _ in notifications {
            guard !Task.isCancelled else { break }
            powerState = ExternalPowerState(batteryState: device.batteryState)
        }
    }
}
