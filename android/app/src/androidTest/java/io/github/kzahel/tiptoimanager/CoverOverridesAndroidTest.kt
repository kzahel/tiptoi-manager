package io.github.kzahel.tiptoimanager

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import androidx.core.graphics.createBitmap
import androidx.exifinterface.media.ExifInterface
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import kotlin.math.abs

@RunWith(AndroidJUnit4::class)
class CoverOverridesAndroidTest {
    @Test fun appliesEveryExifOrientationAndStripsExifFromTheSavedPhoto() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val root = File(context.cacheDir, "test-cover-overrides").apply { mkdirs() }
        val source = File(root, "source.jpg")
        val store = CoverOverrides(File(root, "covers"), AndroidCoverPhotoCodec)
        val colors = listOf(Color.RED, Color.GREEN, Color.BLUE, Color.YELLOW)
        val orientations = listOf(
            ExifInterface.ORIENTATION_NORMAL to listOf(0, 1, 2, 3),
            ExifInterface.ORIENTATION_FLIP_HORIZONTAL to listOf(1, 0, 3, 2),
            ExifInterface.ORIENTATION_ROTATE_180 to listOf(3, 2, 1, 0),
            ExifInterface.ORIENTATION_FLIP_VERTICAL to listOf(2, 3, 0, 1),
            ExifInterface.ORIENTATION_TRANSPOSE to listOf(0, 2, 1, 3),
            ExifInterface.ORIENTATION_ROTATE_90 to listOf(2, 0, 3, 1),
            ExifInterface.ORIENTATION_TRANSVERSE to listOf(3, 1, 2, 0),
            ExifInterface.ORIENTATION_ROTATE_270 to listOf(1, 3, 0, 2),
        )
        try {
            val original = createBitmap(120, 80)
            try {
                val canvas = Canvas(original)
                colors.forEachIndexed { i, color ->
                    val x = 60f * (i % 2)
                    val y = 40f * (i / 2)
                    canvas.drawRect(x, y, x + 60, y + 40, Paint().apply { this.color = color })
                }
                source.outputStream().use { original.compress(Bitmap.CompressFormat.JPEG, 100, it) }
            } finally {
                original.recycle()
            }
            orientations.forEach { (orientation, expected) ->
                ExifInterface(source.path).apply {
                    setAttribute(ExifInterface.TAG_ORIENTATION, orientation.toString())
                    setAttribute(ExifInterface.TAG_USER_COMMENT, "Source-only metadata")
                    saveAttributes()
                }
                val saved = source.inputStream().use { store.setOverride("Encoding fixture.gme", it) }
                val decoded = checkNotNull(AndroidCoverPhotoCodec.decode(saved, 720))
                try {
                    val swapsAxes = orientation >= ExifInterface.ORIENTATION_TRANSPOSE
                    assertEquals(if (swapsAxes) 80 else 120, decoded.width)
                    assertEquals(if (swapsAxes) 120 else 80, decoded.height)
                    val observed = expected.indices.map { i ->
                        val pixel = decoded.getPixel(decoded.width * (1 + 2 * (i % 2)) / 4, decoded.height * (1 + 2 * (i / 2)) / 4)
                        colors.indices.minBy { j ->
                            abs(Color.red(pixel) - Color.red(colors[j])) +
                                abs(Color.green(pixel) - Color.green(colors[j])) +
                                abs(Color.blue(pixel) - Color.blue(colors[j]))
                        }
                    }
                    assertEquals("orientation $orientation", expected, observed)
                    val savedExif = ExifInterface(saved.path)
                    assertEquals(
                        ExifInterface.ORIENTATION_UNDEFINED,
                        savedExif.getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_UNDEFINED),
                    )
                    assertEquals(null, savedExif.getAttribute(ExifInterface.TAG_USER_COMMENT))
                } finally {
                    decoded.recycle()
                }
            }
        } finally {
            root.deleteRecursively()
        }
    }
}
