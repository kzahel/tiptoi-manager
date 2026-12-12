#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

public enum DeviceUsbConnector: String, Equatable, Sendable, CaseIterable {
    case lightning, usbC, unknown

    public static func classify(machineIdentifier: String) -> DeviceUsbConnector {
        guard let match = machineIdentifier.wholeMatch(of: /(iPhone|iPad|iPod)([1-9][0-9]*),([1-9][0-9]*)/),
              let major = Int(match.2), let minor = Int(match.3)
        else { return .unknown }

        switch match.1 {
        case "iPhone":
            switch major {
            case ...14: return .lightning
            case 15:
                switch minor {
                case 2, 3: return .lightning
                case 4...: return .usbC
                default: return .unknown
                }
            default: return .usbC
            }
        case "iPad":
            switch major {
            case ...7, 11, 12: return .lightning
            case 8, 13...: return .usbC
            default: return .unknown
            }
        case "iPod":
            return major >= 5 ? .lightning : .unknown
        default:
            return .unknown
        }
    }

    public static var currentMachineIdentifier: String {
        var uts = utsname()
        guard uname(&uts) == 0 else { return "" }
        return withUnsafeBytes(of: uts.machine) { bytes in
            String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        }
    }

    public static var current: DeviceUsbConnector {
        classify(machineIdentifier: currentMachineIdentifier)
    }
}
