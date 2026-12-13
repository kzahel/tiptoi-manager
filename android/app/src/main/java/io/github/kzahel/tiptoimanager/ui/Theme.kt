package io.github.kzahel.tiptoimanager.ui

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.ColorScheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Shapes
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import io.github.kzahel.tiptoimanager.ThemePreference

// Pen Library palette from mocks/styles.css (.phone-shell light and [data-theme="dark"]).
// Roles absent from the mock are tonal neighbors of the same teal/green-gray family.
internal val PenLightColors: ColorScheme = lightColorScheme(
    primary = Color(0xFF006B5E),
    onPrimary = Color(0xFFFFFFFF),
    primaryContainer = Color(0xFFC5F0E5),
    onPrimaryContainer = Color(0xFF00201B),
    inversePrimary = Color(0xFF5CDAC7),
    secondary = Color(0xFFAE4E13),
    onSecondary = Color(0xFFFFFFFF),
    secondaryContainer = Color(0xFFFFDFCE),
    onSecondaryContainer = Color(0xFF381400),
    tertiary = Color(0xFF3F6375),
    onTertiary = Color(0xFFFFFFFF),
    tertiaryContainer = Color(0xFFC2E8FD),
    onTertiaryContainer = Color(0xFF001F2A),
    background = Color(0xFFF6F8F5),
    onBackground = Color(0xFF142620),
    surface = Color(0xFFF6F8F5),
    onSurface = Color(0xFF142620),
    surfaceVariant = Color(0xFFDCE6E0),
    onSurfaceVariant = Color(0xFF50655E),
    surfaceTint = Color(0xFF006B5E),
    inverseSurface = Color(0xFF29332F),
    inverseOnSurface = Color(0xFFECF2EE),
    error = Color(0xFFBA1A1A),
    onError = Color(0xFFFFFFFF),
    errorContainer = Color(0xFFFFDAD6),
    onErrorContainer = Color(0xFF410002),
    outline = Color(0xFF70837C),
    outlineVariant = Color(0xFFCAD7D0),
    scrim = Color(0xFF000000),
    surfaceBright = Color(0xFFF6F8F5),
    surfaceDim = Color(0xFFD6DCD8),
    surfaceContainerLowest = Color(0xFFFFFFFF),
    surfaceContainerLow = Color(0xFFF0F5F1),
    surfaceContainer = Color(0xFFEBF1EC),
    surfaceContainerHigh = Color(0xFFE5ECE7),
    surfaceContainerHighest = Color(0xFFE0EAE3),
)

internal val PenDarkColors: ColorScheme = darkColorScheme(
    primary = Color(0xFF5CDAC7),
    onPrimary = Color(0xFF003730),
    primaryContainer = Color(0xFF005046),
    onPrimaryContainer = Color(0xFFA8F5E6),
    inversePrimary = Color(0xFF006B5E),
    secondary = Color(0xFFFFB68E),
    onSecondary = Color(0xFF552100),
    secondaryContainer = Color(0xFF662E08),
    onSecondaryContainer = Color(0xFFFFDFCE),
    tertiary = Color(0xFFA6CCE0),
    onTertiary = Color(0xFF093544),
    tertiaryContainer = Color(0xFF264B5C),
    onTertiaryContainer = Color(0xFFC2E8FD),
    background = Color(0xFF0E1513),
    onBackground = Color(0xFFE2ECE8),
    surface = Color(0xFF0E1513),
    onSurface = Color(0xFFE2ECE8),
    surfaceVariant = Color(0xFF2A3A35),
    onSurfaceVariant = Color(0xFF9DB2AA),
    surfaceTint = Color(0xFF5CDAC7),
    inverseSurface = Color(0xFFE2ECE8),
    inverseOnSurface = Color(0xFF29332F),
    error = Color(0xFFFFB4AB),
    onError = Color(0xFF690005),
    errorContainer = Color(0xFF690005),
    onErrorContainer = Color(0xFFFFDAD6),
    outline = Color(0xFF70857E),
    outlineVariant = Color(0xFF364741),
    scrim = Color(0xFF000000),
    surfaceBright = Color(0xFF333E3A),
    surfaceDim = Color(0xFF0E1513),
    surfaceContainerLowest = Color(0xFF09100E),
    surfaceContainerLow = Color(0xFF141C19),
    surfaceContainer = Color(0xFF18221F),
    surfaceContainerHigh = Color(0xFF212E2A),
    surfaceContainerHighest = Color(0xFF2A3A35),
)

/** Status colors Material 3 has no role for (verified installs, connected pens). */
@Immutable
data class PenStatusColors(
    val success: Color,
    val successContainer: Color,
    val onSuccessContainer: Color,
    /** Amber advisory surfaces (not errors), such as a pen-language mismatch. */
    val warningContainer: Color = Color(0xFFFFE08A),
    val onWarningContainer: Color = Color(0xFF261A00),
)

internal val PenLightStatus = PenStatusColors(Color(0xFF146C43), Color(0xFFD3F3E1), Color(0xFF00210F), Color(0xFFFFE08A), Color(0xFF261A00))
internal val PenDarkStatus = PenStatusColors(Color(0xFF79DDA6), Color(0xFF0C4D2D), Color(0xFFD3F3E1), Color(0xFF5C4300), Color(0xFFFFE08A))

val LocalPenStatusColors = staticCompositionLocalOf { PenLightStatus }

/**
 * Material 3 baseline sizes are `sp`, so they follow Android font scaling. Only weights are
 * adjusted; screens must let text wrap rather than fix heights around it.
 */
internal val PenTypography: Typography = Typography().run {
    copy(
        headlineSmall = headlineSmall.copy(fontWeight = FontWeight.SemiBold),
        titleLarge = titleLarge.copy(fontWeight = FontWeight.SemiBold),
        titleMedium = titleMedium.copy(fontWeight = FontWeight.SemiBold),
        titleSmall = titleSmall.copy(fontWeight = FontWeight.SemiBold),
        labelLarge = labelLarge.copy(fontWeight = FontWeight.SemiBold),
    )
}

internal val PenShapes = Shapes(
    extraSmall = RoundedCornerShape(6.dp),
    small = RoundedCornerShape(10.dp),
    medium = RoundedCornerShape(14.dp),
    large = RoundedCornerShape(20.dp),
    extraLarge = RoundedCornerShape(28.dp),
)

@Composable
fun ThemePreference.isDark(): Boolean = when (this) {
    ThemePreference.SYSTEM -> isSystemInDarkTheme()
    ThemePreference.LIGHT -> false
    ThemePreference.DARK -> true
}

@Composable
fun PenLibraryTheme(themePreference: ThemePreference, content: @Composable () -> Unit) {
    val dark = themePreference.isDark()
    CompositionLocalProvider(LocalPenStatusColors provides if (dark) PenDarkStatus else PenLightStatus) {
        MaterialTheme(
            colorScheme = if (dark) PenDarkColors else PenLightColors,
            typography = PenTypography,
            shapes = PenShapes,
            content = content,
        )
    }
}
