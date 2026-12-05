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
    val ChevronDown: ImageVector by lazy { lineIcon("ChevronDown") { poly(6f, 9f, 12f, 15f, 18f, 9f) } }
    val Back: ImageVector by lazy { lineIcon("Back") { line(20f, 12f, 4f, 12f); poly(10f, 6f, 4f, 12f, 10f, 18f) } }
    val Usb: ImageVector by lazy {
        lineIcon("Usb") {
            poly(8f, 3f, 16f, 3f, 16f, 9f, 8f, 9f, 8f, 3f)
            poly(6f, 9f, 18f, 9f, 18f, 15f, 15f, 18f, 9f, 18f, 6f, 15f, 6f, 9f)
            line(12f, 18f, 12f, 22f)
            line(10.5f, 5.5f, 10.5f, 6.5f); line(13.5f, 5.5f, 13.5f, 6.5f)
        }
    }
    val Search: ImageVector by lazy {
        lineIcon("Search") { poly(10f, 4f, 15f, 6f, 16f, 11f, 13f, 15f, 8f, 15f, 4f, 11f, 5f, 6f, 10f, 4f); line(14.5f, 14.5f, 20f, 20f) }
    }
    val Folder: ImageVector by lazy {
        lineIcon("Folder") { poly(3f, 6f, 9f, 6f, 11f, 8f, 21f, 8f, 21f, 19f, 3f, 19f, 3f, 6f) }
    }
    val File: ImageVector by lazy {
        lineIcon("File") { poly(6f, 3f, 14f, 3f, 19f, 8f, 19f, 21f, 6f, 21f, 6f, 3f); poly(14f, 3f, 14f, 8f, 19f, 8f) }
    }
    val Storage: ImageVector by lazy {
        lineIcon("Storage") { poly(4f, 6f, 20f, 6f, 20f, 18f, 4f, 18f, 4f, 6f); line(4f, 12f, 20f, 12f); line(7f, 9f, 8f, 9f); line(7f, 15f, 8f, 15f) }
    }

    val Plus: ImageVector by lazy { lineIcon("Plus", width = 2.2f) { line(12f, 5f, 12f, 19f); line(5f, 12f, 19f, 12f) } }
    val Grid: ImageVector by lazy {
        lineIcon("Grid") {
            poly(4f, 4f, 10f, 4f, 10f, 10f, 4f, 10f, 4f, 4f); poly(14f, 4f, 20f, 4f, 20f, 10f, 14f, 10f, 14f, 4f)
            poly(4f, 14f, 10f, 14f, 10f, 20f, 4f, 20f, 4f, 14f); poly(14f, 14f, 20f, 14f, 20f, 20f, 14f, 20f, 14f, 14f)
        }
    }
    val ListView: ImageVector by lazy {
        lineIcon("List") {
            poly(3f, 5f, 7f, 5f, 7f, 9f, 3f, 9f, 3f, 5f); line(10f, 7f, 21f, 7f)
            poly(3f, 15f, 7f, 15f, 7f, 19f, 3f, 19f, 3f, 15f); line(10f, 17f, 21f, 17f)
        }
    }
    val Refresh: ImageVector by lazy {
        lineIcon("Refresh") { poly(20f, 11f, 18f, 7f, 14f, 4.5f, 9f, 5f, 5f, 8.5f, 4f, 13f); poly(20f, 5f, 20f, 11f, 14f, 11f); poly(4f, 13f, 6f, 17f, 10f, 19.5f, 15f, 19f, 19f, 15.5f) }
    }
    val Camera: ImageVector by lazy {
        lineIcon("Camera") {
            poly(3f, 8f, 7f, 8f, 9f, 5f, 15f, 5f, 17f, 8f, 21f, 8f, 21f, 19f, 3f, 19f, 3f, 8f)
            poly(12f, 10f, 15f, 11.5f, 15f, 14.5f, 12f, 16f, 9f, 14.5f, 9f, 11.5f, 12f, 10f)
        }
    }
    val Info: ImageVector by lazy {
        lineIcon("Info") {
            poly(12f, 3f, 18.4f, 5.6f, 21f, 12f, 18.4f, 18.4f, 12f, 21f, 5.6f, 18.4f, 3f, 12f, 5.6f, 5.6f, 12f, 3f)
            line(12f, 11f, 12f, 16f); line(12f, 8f, 12f, 8.1f)
        }
    }
    val Phone: ImageVector by lazy {
        lineIcon("Phone") { poly(7f, 2.5f, 17f, 2.5f, 17f, 21.5f, 7f, 21.5f, 7f, 2.5f); line(11f, 18.5f, 13f, 18.5f) }
    }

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
