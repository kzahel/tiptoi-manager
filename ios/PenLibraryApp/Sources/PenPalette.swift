import PenLibraryCore
import SwiftUI

/// Pen Library color tokens matching the approved M2/M3 light & dark palette (`Theme.kt`).
public struct PenPalette: Sendable {
    public let primary: Color
    public let onPrimary: Color
    public let primaryContainer: Color
    public let onPrimaryContainer: Color
    public let secondary: Color
    public let onSecondary: Color
    public let secondaryContainer: Color
    public let onSecondaryContainer: Color
    public let tertiary: Color
    public let tertiaryContainer: Color
    public let onTertiaryContainer: Color
    public let background: Color
    public let surface: Color
    public let surfaceContainerLowest: Color
    public let surfaceContainerLow: Color
    public let surfaceContainer: Color
    public let surfaceContainerHigh: Color
    public let onSurface: Color
    public let onSurfaceVariant: Color
    public let outline: Color
    public let outlineVariant: Color
    public let error: Color
    public let onError: Color
    public let errorContainer: Color
    public let onErrorContainer: Color
    public let success: Color
    public let successContainer: Color
    public let onSuccessContainer: Color

    public static let light = PenPalette(
        primary: Color(hex: 0x006B5E),
        onPrimary: Color(hex: 0xFFFFFF),
        primaryContainer: Color(hex: 0xC5F0E5),
        onPrimaryContainer: Color(hex: 0x00201B),
        secondary: Color(hex: 0xAE4E13),
        onSecondary: Color(hex: 0xFFFFFF),
        secondaryContainer: Color(hex: 0xFFDFCE),
        onSecondaryContainer: Color(hex: 0x381400),
        tertiary: Color(hex: 0x3F6375),
        tertiaryContainer: Color(hex: 0xC2E8FD),
        onTertiaryContainer: Color(hex: 0x001F2A),
        background: Color(hex: 0xF6F8F5),
        surface: Color(hex: 0xF6F8F5),
        surfaceContainerLowest: Color(hex: 0xFFFFFF),
        surfaceContainerLow: Color(hex: 0xF0F5F1),
        surfaceContainer: Color(hex: 0xEBF1EC),
        surfaceContainerHigh: Color(hex: 0xE5ECE7),
        onSurface: Color(hex: 0x142620),
        onSurfaceVariant: Color(hex: 0x50655E),
        outline: Color(hex: 0x70837C),
        outlineVariant: Color(hex: 0xCAD7D0),
        error: Color(hex: 0xBA1A1A),
        onError: Color(hex: 0xFFFFFF),
        errorContainer: Color(hex: 0xFFDAD6),
        onErrorContainer: Color(hex: 0x410002),
        success: Color(hex: 0x146C43),
        successContainer: Color(hex: 0xD3F3E1),
        onSuccessContainer: Color(hex: 0x00210F)
    )

    public static let dark = PenPalette(
        primary: Color(hex: 0x5CDAC7),
        onPrimary: Color(hex: 0x003730),
        primaryContainer: Color(hex: 0x005046),
        onPrimaryContainer: Color(hex: 0xA8F5E6),
        secondary: Color(hex: 0xFFB68E),
        onSecondary: Color(hex: 0x4A1D00),
        secondaryContainer: Color(hex: 0x662E08),
        onSecondaryContainer: Color(hex: 0xFFDFCE),
        tertiary: Color(hex: 0xA6CCE0),
        tertiaryContainer: Color(hex: 0x264B5C),
        onTertiaryContainer: Color(hex: 0xC2E8FD),
        background: Color(hex: 0x0E1513),
        surface: Color(hex: 0x0E1513),
        surfaceContainerLowest: Color(hex: 0x09100E),
        surfaceContainerLow: Color(hex: 0x141C19),
        surfaceContainer: Color(hex: 0x18221F),
        surfaceContainerHigh: Color(hex: 0x212E2A),
        onSurface: Color(hex: 0xE2ECE8),
        onSurfaceVariant: Color(hex: 0x9DB2AA),
        outline: Color(hex: 0x70857E),
        outlineVariant: Color(hex: 0x364741),
        error: Color(hex: 0xFFB4AB),
        onError: Color(hex: 0x690005),
        errorContainer: Color(hex: 0x690005),
        onErrorContainer: Color(hex: 0xFFDAD6),
        success: Color(hex: 0x79DDA6),
        successContainer: Color(hex: 0x0C4D2D),
        onSuccessContainer: Color(hex: 0xD3F3E1)
    )

    public static func forScheme(_ scheme: ColorScheme) -> PenPalette {
        scheme == .dark ? .dark : .light
    }
}

public extension ThemePreference {
    var swiftUIColorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

private extension Color {
    init(hex: UInt32) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b)
    }
}
