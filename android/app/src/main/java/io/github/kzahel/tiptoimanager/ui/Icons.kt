package io.github.kzahel.tiptoimanager.ui

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.PathBuilder
import androidx.compose.ui.graphics.vector.path
import androidx.compose.ui.unit.dp

/** Original 24-unit line icons matching `UiIcon.kt`; tint them with `Icon`. No icon pack. */
object PenIcons {
    val Pen: ImageVector by lazy {
        lineIcon("Pen") {
            poly(5f, 15f, 15f, 5f, 19f, 9f, 9f, 19f, 4f, 20f, 5f, 15f)
            line(13f, 7f, 17f, 11f)
        }
    }
    val Books: ImageVector by lazy {
        lineIcon("Books") {
            poly(3f, 5f, 8f, 5f, 8f, 20f, 3f, 20f, 3f, 5f)
            poly(10f, 3f, 15f, 3f, 15f, 20f, 10f, 20f, 10f, 3f)
            poly(18f, 5f, 22f, 19f, 18f, 20f)
        }
    }
    val More: ImageVector by lazy {
        lineIcon("More", width = 2.4f) { line(5f, 12f, 5f, 12.1f); line(12f, 12f, 12f, 12.1f); line(19f, 12f, 19f, 12.1f) }
    }
    val Transfer: ImageVector by lazy {
        lineIcon("Transfer") { poly(3f, 7f, 18f, 7f, 14f, 3f); poly(21f, 17f, 6f, 17f, 10f, 21f) }
    }
    val Check: ImageVector by lazy { lineIcon("Check") { poly(4f, 12f, 10f, 18f, 21f, 6f) } }
    val Close: ImageVector by lazy { lineIcon("Close") { line(6f, 6f, 18f, 18f); line(18f, 6f, 6f, 18f) } }
    val Warning: ImageVector by lazy {
        lineIcon("Warning") { poly(12f, 3f, 22f, 20f, 2f, 20f, 12f, 3f); line(12f, 9f, 12f, 14f); line(12f, 17f, 12f, 17.1f) }
    }
    val Chevron: ImageVector by lazy { lineIcon("Chevron") { poly(9f, 6f, 15f, 12f, 9f, 18f) } }

    private fun lineIcon(name: String, width: Float = 1.8f, block: PathBuilder.() -> Unit): ImageVector =
        ImageVector.Builder(name, 24.dp, 24.dp, 24f, 24f).path(
            fill = null,
            stroke = SolidColor(Color.Black),
            strokeLineWidth = width,
            strokeLineCap = StrokeCap.Round,
            strokeLineJoin = StrokeJoin.Round,
            pathBuilder = block,
        ).build()

    private fun PathBuilder.line(x: Float, y: Float, xx: Float, yy: Float) { moveTo(x, y); lineTo(xx, yy) }
    private fun PathBuilder.poly(vararg points: Float) {
        moveTo(points[0], points[1])
        for (i in 2 until points.size step 2) lineTo(points[i], points[i + 1])
    }
}
