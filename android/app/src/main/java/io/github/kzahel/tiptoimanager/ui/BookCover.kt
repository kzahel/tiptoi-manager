package io.github.kzahel.tiptoimanager.ui

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.unit.Constraints
import io.github.kzahel.tiptoimanager.CoverImages
import io.github.kzahel.tiptoimanager.ProductKind
import io.github.kzahel.tiptoimanager.R
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlin.coroutines.resume

/**
 * The app's bounded cover cache (12 MiB memory / 64 MiB disk). `null` (tests, previews) always
 * shows [FallbackCoverArt]; the activity provides `ManagerApp.covers` at the root.
 */
val LocalCoverImages = staticCompositionLocalOf<CoverImages?> { null }

private const val DEFAULT_COVER_PIXELS = 180

/**
 * A 3:4 cover tile. Publisher artwork loads asynchronously through [LocalCoverImages] at the
 * tile's pixel width; bundled demo art renders directly. While loading, offline, rejected, or
 * unmatched, the deterministic [FallbackCoverArt] shows instead. Changing [art] or the tile size
 * cancels the previous request, so a recycled row never shows another title's cover.
 */
@Composable
fun BookCover(
    title: String,
    kind: ProductKind,
    seed: Int,
    art: CoverArt?,
    modifier: Modifier = Modifier,
) {
    val description = stringResource(R.string.ui_cover_of_1_s, title)
    BoxWithConstraints(
        modifier
            .aspectRatio(3f / 4f)
            .clip(MaterialTheme.shapes.medium)
            .clearAndSetSemantics { contentDescription = description },
    ) {
        val pixels = constraints.maxWidth.takeIf { it != Constraints.Infinity && it > 0 } ?: DEFAULT_COVER_PIXELS
        when (art) {
            is CoverArt.Resource -> Image(
                painterResource(art.drawable), contentDescription = null,
                contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize(),
            )
            is CoverArt.Remote -> {
                val bitmap = rememberCoverBitmap(art.url, pixels)
                if (bitmap != null) {
                    Image(
                        bitmap, contentDescription = null, contentScale = ContentScale.Fit,
                        modifier = Modifier.fillMaxSize().background(MaterialTheme.colorScheme.surfaceContainerHighest),
                    )
                } else {
                    FallbackCoverArt(title, kind, seed, Modifier.fillMaxSize())
                }
            }
            null -> FallbackCoverArt(title, kind, seed, Modifier.fillMaxSize())
        }
    }
}

@Composable
private fun rememberCoverBitmap(url: String, pixels: Int): ImageBitmap? {
    val covers = LocalCoverImages.current
    val bitmap by produceState(covers?.cached(url, pixels)?.asImageBitmap(), covers, url, pixels) {
        // produceState keeps the previous key's value; never show it for the new key.
        value = covers?.cached(url, pixels)?.asImageBitmap()
        if (covers == null || value != null) return@produceState
        var cancel: (() -> Unit)? = null
        try {
            // CoverImages is main-thread only: request and unregister both run on the
            // composition's main dispatcher (finally runs there on cancellation too).
            value = suspendCancellableCoroutine { continuation ->
                cancel = covers.request(url, pixels) { result ->
                    if (continuation.isActive) continuation.resume(result?.asImageBitmap())
                }
            }
        } finally {
            cancel?.invoke()
        }
    }
    return bitmap
}
