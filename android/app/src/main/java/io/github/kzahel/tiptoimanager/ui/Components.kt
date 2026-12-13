package io.github.kzahel.tiptoimanager.ui

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Badge
import androidx.compose.material3.BadgedBox
import androidx.compose.material3.BottomSheetDefaults
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SheetState
import androidx.compose.material3.SheetValue
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import io.github.kzahel.tiptoimanager.ProductKind
import io.github.kzahel.tiptoimanager.R
import io.github.kzahel.tiptoimanager.TransferItem
import io.github.kzahel.tiptoimanager.TransferQueueSnapshot
import io.github.kzahel.tiptoimanager.TransferState
import io.github.kzahel.tiptoimanager.taskText
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch

/** Stable semantics tags for Compose UI tests. */
object PenTags {
    const val NAV_BAR = "pen-nav-bar"
    const val PEN_BADGE = "pen-nav-badge"
    const val TRANSFER_PILL = "transfer-pill"
    const val TRANSFER_SHEET = "transfer-sheet"
    const val TRANSFER_CANCEL = "transfer-cancel"
    const val CONFIRM_BUTTON = "sheet-confirm"
    const val CANCEL_BUTTON = "sheet-cancel"
    const val TEXT_INPUT = "sheet-text-input"
    fun tab(tab: TopTab) = "pen-tab-${tab.name.lowercase()}"
}

private val MinTouch = 48.dp

// ---------------------------------------------------------------------------------------------
// Bottom sheets (the M3 shell uses these instead of platform dialogs)
// ---------------------------------------------------------------------------------------------

/**
 * Shared Material 3 bottom sheet with a drag handle, 28dp top corners, a scrollable body, and
 * the default safe-drawing insets (system bars and IME).
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun PenModalSheet(
    onDismiss: () -> Unit,
    modifier: Modifier = Modifier,
    title: String? = null,
    content: @Composable ColumnScope.() -> Unit,
) = PenModalSheet(onDismiss, rememberModalBottomSheetState(skipPartiallyExpanded = true), modifier, title, content)

/** [PenModalSheet] with a caller-owned [sheetState], for sheets that animate away before a callback. */
@ExperimentalMaterial3Api
@Composable
fun PenModalSheet(
    onDismiss: () -> Unit,
    sheetState: SheetState,
    modifier: Modifier = Modifier,
    title: String? = null,
    content: @Composable ColumnScope.() -> Unit,
) {
    androidx.compose.material3.ModalBottomSheet(
        onDismissRequest = onDismiss,
        modifier = modifier,
        sheetState = sheetState,
        shape = RoundedCornerShape(topStart = 28.dp, topEnd = 28.dp),
        containerColor = MaterialTheme.colorScheme.surfaceContainerLow,
        dragHandle = { BottomSheetDefaults.DragHandle() },
    ) {
        Column(
            Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(start = 24.dp, end = 24.dp, bottom = 24.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            if (title != null) {
                Text(title, style = MaterialTheme.typography.titleLarge, modifier = Modifier.semantics { heading() })
            }
            content()
        }
    }
}

/** The first button, IME, or system dismissal wins. Callers remove the sheet in the callback. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun rememberCloseSheet(sheetState: SheetState): (animate: Boolean, action: () -> Unit) -> Unit {
    val scope = rememberCoroutineScope()
    return remember(sheetState, scope) {
        var closing = false
        { animate, action ->
            // Material reports a system dismissal after the sheet finishes hiding.
            if (!closing && (!animate || sheetState.targetValue != SheetValue.Hidden)) {
                closing = true
                if (animate) {
                    scope.launch {
                        try {
                            sheetState.hide()
                        } finally {
                            // Another sheet motion can interrupt the animation. A disposed
                            // composition cancels the scope and discards the pending action.
                            if (isActive) action()
                        }
                    }
                } else {
                    action()
                }
            }
        }
    }
}

/**
 * Confirmation sheet: a filled confirm button over an outlined cancel button, both full width
 * and at least 48dp tall so long translations wrap instead of clipping. [destructive] switches
 * to the error palette and shows a warning mark.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ActionConfirmSheet(
    title: String,
    body: String,
    confirmLabel: String,
    onConfirm: () -> Unit,
    onDismiss: () -> Unit,
    modifier: Modifier = Modifier,
    destructive: Boolean = false,
    cancelLabel: String = stringResource(R.string.ui_cancel),
) {
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    val close = rememberCloseSheet(sheetState)
    val colors = MaterialTheme.colorScheme
    PenModalSheet(onDismiss = { close(false, onDismiss) }, sheetState = sheetState, modifier = modifier) {
        if (destructive) {
            Box(
                Modifier.size(48.dp).background(colors.errorContainer, CircleShape),
                contentAlignment = Alignment.Center,
            ) { Icon(PenIcons.Warning, contentDescription = null, tint = colors.onErrorContainer) }
        }
        Text(title, style = MaterialTheme.typography.titleLarge, modifier = Modifier.semantics { heading() })
        Text(body, style = MaterialTheme.typography.bodyLarge, color = colors.onSurfaceVariant)
        Spacer(Modifier.height(4.dp))
        Button(
            onClick = { close(true, onConfirm) },
            modifier = Modifier.fillMaxWidth().heightIn(min = MinTouch).testTag(PenTags.CONFIRM_BUTTON),
            colors = if (destructive) {
                ButtonDefaults.buttonColors(containerColor = colors.error, contentColor = colors.onError)
            } else {
                ButtonDefaults.buttonColors()
            },
        ) { Text(confirmLabel) }
        OutlinedButton(
            onClick = { close(true, onDismiss) },
            modifier = Modifier.fillMaxWidth().heightIn(min = MinTouch).testTag(PenTags.CANCEL_BUTTON),
        ) { Text(cancelLabel) }
    }
}

/**
 * Single-field edit sheet (pen rename). Typing stays local to Compose until Save; [validate]
 * returns an error message or `null`. Blank input disables Save without an error.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun TextInputSheet(
    title: String,
    label: String,
    initialValue: String,
    onSave: (String) -> Unit,
    onDismiss: () -> Unit,
    modifier: Modifier = Modifier,
    maxLength: Int = 40,
    validate: (String) -> String? = { null },
    saveLabel: String = stringResource(R.string.ui_save),
    cancelLabel: String = stringResource(R.string.ui_cancel),
) {
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    val close = rememberCloseSheet(sheetState)
    var text by rememberSaveable(stateSaver = TextFieldValue.Saver) {
        mutableStateOf(TextFieldValue(initialValue, TextRange(initialValue.length)))
    }
    val trimmed = text.text.trim()
    val error = if (trimmed.isEmpty()) null else validate(trimmed)
    val canSave = trimmed.isNotEmpty() && trimmed.length <= maxLength && error == null
    val focus = remember { FocusRequester() }
    val save = { if (canSave) close(true) { onSave(trimmed) } }
    PenModalSheet(onDismiss = { close(false, onDismiss) }, sheetState = sheetState, modifier = modifier, title = title) {
        OutlinedTextField(
            value = text,
            onValueChange = { if (it.text.length <= maxLength) text = it },
            label = { Text(label) },
            singleLine = true,
            isError = error != null,
            supportingText = { Text(error ?: "${text.text.length} / $maxLength") },
            keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Words, imeAction = ImeAction.Done),
            keyboardActions = KeyboardActions(onDone = { save() }),
            modifier = Modifier.fillMaxWidth().focusRequester(focus).testTag(PenTags.TEXT_INPUT),
        )
        LaunchedEffect(focus) { focus.requestFocus() }
        Button(
            onClick = save,
            enabled = canSave,
            modifier = Modifier.fillMaxWidth().heightIn(min = MinTouch).testTag(PenTags.CONFIRM_BUTTON),
        ) { Text(saveLabel) }
        OutlinedButton(
            onClick = { close(true, onDismiss) },
            modifier = Modifier.fillMaxWidth().heightIn(min = MinTouch).testTag(PenTags.CANCEL_BUTTON),
        ) { Text(cancelLabel) }
    }
}

// ---------------------------------------------------------------------------------------------
// Pen avatar & fallback cover art
// ---------------------------------------------------------------------------------------------

/**
 * The Farm USB launcher artwork (scene + USB badge layers) cropped to the adaptive-icon safe
 * zone in a rounded tile. [connected] adds a status dot: `true` connected, `false` offline.
 */
@Composable
fun PenAvatar(
    modifier: Modifier = Modifier,
    connected: Boolean? = null,
    size: Dp = 56.dp,
    contentDescription: String? = null,
) {
    val colors = MaterialTheme.colorScheme
    Box(
        modifier
            .size(size)
            .then(if (contentDescription != null) Modifier.clearAndSetSemantics { this.contentDescription = contentDescription } else Modifier),
    ) {
        Box(
            Modifier
                .fillMaxSize()
                .clip(RoundedCornerShape(size * 0.28f))
                .background(colors.primaryContainer),
        ) {
            // Adaptive icon layers are 108dp with a 72dp visible zone: scale by 1.5 to match.
            val layer = Modifier.fillMaxSize().graphicsLayer(scaleX = 1.5f, scaleY = 1.5f)
            Image(painterResource(R.drawable.ic_farm_usb_scene), null, layer, contentScale = ContentScale.Crop)
            Image(painterResource(R.drawable.ic_farm_usb_badge), null, layer, contentScale = ContentScale.Crop)
        }
        if (connected != null) {
            val dot = if (connected) LocalPenStatusColors.current.success else colors.outline
            Box(
                Modifier
                    .align(Alignment.TopEnd)
                    .size(size * 0.24f)
                    .border(2.dp, colors.surface, CircleShape)
                    .padding(2.dp)
                    .background(dot, CircleShape),
            )
        }
    }
}

private data class CoverPalette(val top: Color, val bottom: Color, val accent: Color, val ink: Color)

// Original, theme-independent print colors. No publisher artwork is ever reproduced.
private val coverPalettes = listOf(
    CoverPalette(Color(0xFF0F766E), Color(0xFF115E59), Color(0xFF5EEAD4), Color.White),
    CoverPalette(Color(0xFFEA580C), Color(0xFFC2410C), Color(0xFFFED7AA), Color.White),
    CoverPalette(Color(0xFF4F46E5), Color(0xFF3730A3), Color(0xFFC7D2FE), Color.White),
    CoverPalette(Color(0xFFBE185D), Color(0xFF9D174D), Color(0xFFFBCFE8), Color.White),
    CoverPalette(Color(0xFF15803D), Color(0xFF166534), Color(0xFFBBF7D0), Color.White),
    CoverPalette(Color(0xFFFBBF24), Color(0xFFF59E0B), Color(0xFF92400E), Color(0xFF3B2005)),
    CoverPalette(Color(0xFF0369A1), Color(0xFF075985), Color(0xFFBAE6FD), Color.White),
    CoverPalette(Color(0xFF7C3AED), Color(0xFF6D28D9), Color(0xFFDDD6FE), Color.White),
)

/**
 * Deterministic geometric + typographic card for unmatched or custom `.gme` files. The same
 * [seed] (for example the audio ID or a filename hash) always yields the same colors and
 * pattern; [kind] picks the corner glyph. Defaults to a 3:4 cover unless sized by the caller.
 */
@Composable
fun FallbackCoverArt(title: String, kind: ProductKind, seed: Int, modifier: Modifier = Modifier) {
    val palette = coverPalettes[Math.floorMod(seed, coverPalettes.size)]
    val pattern = Math.floorMod(seed / coverPalettes.size, 4)
    val monogram = title.trim().firstOrNull { it.isLetterOrDigit() }?.uppercaseChar()?.toString() ?: "♪"
    val description = stringResource(R.string.ui_cover_of_1_s, title)
    BoxWithConstraints(
        modifier
            .aspectRatio(3f / 4f)
            .clip(MaterialTheme.shapes.medium)
            .drawBehind { drawCoverPattern(palette, pattern) }
            .clearAndSetSemantics { contentDescription = description },
    ) {
        // Thumbnails (list rows, hero cards) show only the monogram; the title sits beside them.
        val compact = maxWidth < 96.dp
        Text(
            monogram,
            color = palette.ink.copy(alpha = 0.9f),
            style = if (compact) MaterialTheme.typography.headlineMedium else MaterialTheme.typography.displayMedium,
            fontWeight = FontWeight.Black,
            modifier = Modifier.align(Alignment.Center).padding(bottom = if (compact) 0.dp else 24.dp),
        )
        if (!compact) {
            Box(
                Modifier.align(Alignment.TopStart).padding(8.dp).size(28.dp).background(palette.ink.copy(alpha = 0.18f), CircleShape),
                contentAlignment = Alignment.Center,
            ) { Icon(kindGlyph(kind), contentDescription = null, tint = palette.ink, modifier = Modifier.size(18.dp)) }
            Text(
                title,
                color = palette.ink,
                style = MaterialTheme.typography.labelLarge,
                maxLines = 3,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier
                    .align(Alignment.BottomStart)
                    .fillMaxWidth()
                    .background(Color.Black.copy(alpha = if (palette.ink == Color.White) 0.22f else 0.06f))
                    .padding(horizontal = 10.dp, vertical = 8.dp),
            )
        }
    }
}

private fun kindGlyph(kind: ProductKind): ImageVector = when (kind) {
    ProductKind.BOOK -> PenIcons.Books
    ProductKind.GAME -> PenIcons.More
    ProductKind.AUDIO -> PenIcons.Transfer
    ProductKind.CUSTOM -> PenIcons.Pen
    ProductKind.TITLE -> PenIcons.File
}

private fun DrawScope.drawCoverPattern(palette: CoverPalette, pattern: Int) {
    drawRect(Brush.verticalGradient(listOf(palette.top, palette.bottom)))
    val accent = palette.accent.copy(alpha = 0.35f)
    val w = size.width
    val h = size.height
    when (pattern) {
        0 -> { // Concentric rings, off-center.
            for (i in 1..4) drawCircle(accent, radius = w * 0.18f * i, center = Offset(w * 0.85f, h * 0.18f), style = Stroke(w * 0.035f))
        }
        1 -> { // Diagonal stripes.
            rotate(-30f) {
                var x = -w
                while (x < w * 2) { drawRect(accent, Offset(x, -h), Size(w * 0.08f, h * 3)); x += w * 0.22f }
            }
        }
        2 -> { // Rolling hills.
            for (i in 0..2) {
                val top = h * (0.45f + i * 0.12f)
                val path = Path().apply {
                    moveTo(0f, top)
                    cubicTo(w * 0.3f, top - h * 0.12f, w * 0.6f, top + h * 0.1f, w, top - h * 0.04f)
                    lineTo(w, h); lineTo(0f, h); close()
                }
                drawPath(path, palette.accent.copy(alpha = 0.18f + i * 0.08f))
            }
        }
        else -> { // Dot grid.
            val step = w / 6f
            var y = step / 2
            while (y < h) {
                var x = step / 2
                while (x < w) { drawCircle(accent, radius = step * 0.16f, center = Offset(x, y)); x += step }
                y += step
            }
        }
    }
}

// ---------------------------------------------------------------------------------------------
// Non-blocking transfer queue UI
// ---------------------------------------------------------------------------------------------

private fun transferAction(item: TransferItem): String = taskText(item.action)

private fun percentText(item: TransferItem): String? = item.percent?.let { "$it%" }

@Composable
internal fun TransferProgress(item: TransferItem, modifier: Modifier = Modifier) {
    val percent = item.percent
    if (percent != null) {
        LinearProgressIndicator(progress = { percent / 100f }, modifier = modifier.fillMaxWidth())
    } else {
        LinearProgressIndicator(modifier = modifier.fillMaxWidth())
    }
}

/**
 * Compact elevated bar shown while a transfer runs or waits. It never blocks the screen below;
 * tapping it opens [TransferQueueSheet]. Hidden when the queue is idle.
 */
@Composable
fun FloatingTransferPill(snapshot: TransferQueueSnapshot, onClick: () -> Unit, modifier: Modifier = Modifier) {
    // Keep the last busy snapshot so the exit animation still shows its content.
    var lastBusy by remember { mutableStateOf<TransferQueueSnapshot?>(null) }
    SideEffect { if (snapshot.isBusy) lastBusy = snapshot }
    AnimatedVisibility(
        visible = snapshot.isBusy,
        modifier = modifier,
        enter = fadeIn() + expandVertically(expandFrom = Alignment.Bottom),
        exit = fadeOut() + shrinkVertically(shrinkTowards = Alignment.Bottom),
    ) {
        val shown = if (snapshot.isBusy) snapshot else lastBusy ?: return@AnimatedVisibility
        val item = shown.active ?: shown.queued.firstOrNull() ?: return@AnimatedVisibility
        val waiting = shown.queued.size - if (shown.active == null) 1 else 0
        val colors = MaterialTheme.colorScheme
        Surface(
            onClick = onClick,
            enabled = snapshot.isBusy,
            shape = RoundedCornerShape(20.dp),
            color = colors.surfaceContainerHigh,
            tonalElevation = 3.dp,
            shadowElevation = 6.dp,
            modifier = Modifier.fillMaxWidth().heightIn(min = 56.dp).testTag(PenTags.TRANSFER_PILL),
        ) {
            Row(
                Modifier.padding(horizontal = 12.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Box(
                    Modifier.size(36.dp).background(colors.primaryContainer, CircleShape),
                    contentAlignment = Alignment.Center,
                ) { Icon(PenIcons.Transfer, contentDescription = null, tint = colors.onPrimaryContainer, modifier = Modifier.size(20.dp)) }
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text(item.title, style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    val detail = listOfNotNull(
                        transferAction(item),
                        item.stage.takeIf { it.isNotBlank() && shown.active != null },
                        percentText(item),
                    ).joinToString(" · ")
                    Text(detail, style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    if (shown.active != null) TransferProgress(item)
                }
                if (waiting > 0) {
                    val label = pluralStringResource(R.plurals.ui_queued_transfers, waiting, waiting)
                    Badge(
                        containerColor = colors.secondaryContainer,
                        contentColor = colors.onSecondaryContainer,
                        modifier = Modifier.clearAndSetSemantics { contentDescription = label },
                    ) { Text("+$waiting", modifier = Modifier.padding(horizontal = 2.dp)) }
                }
            }
        }
    }
}

/**
 * Queue details: the active item with progress and a cooperative Cancel, the waiting items in
 * order, and the latest outcome. [onCancelActive] receives the ID shown when Cancel was tapped.
 */
@Composable
fun TransferQueueSheet(snapshot: TransferQueueSnapshot, onCancelActive: (Long) -> Unit, onDismiss: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    PenModalSheet(
        onDismiss = onDismiss,
        title = stringResource(R.string.label_transfers),
        modifier = Modifier.testTag(PenTags.TRANSFER_SHEET),
    ) {
        val active = snapshot.active
        if (active == null && snapshot.queued.isEmpty()) {
            Text(stringResource(R.string.ui_no_active_transfers), style = MaterialTheme.typography.bodyLarge, color = colors.onSurfaceVariant)
        }
        if (active != null) {
            Surface(shape = MaterialTheme.shapes.large, color = colors.surfaceContainerHighest, modifier = Modifier.fillMaxWidth()) {
                Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(active.title, style = MaterialTheme.typography.titleMedium)
                    Text(
                        listOfNotNull(transferAction(active), active.target).joinToString(" · "),
                        style = MaterialTheme.typography.bodyMedium,
                        color = colors.onSurfaceVariant,
                    )
                    TransferProgress(active)
                    val stage = listOfNotNull(active.stage.takeIf { it.isNotBlank() }, percentText(active)).joinToString(" · ")
                    if (stage.isNotEmpty()) Text(stage, style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant)
                    OutlinedButton(
                        onClick = { onCancelActive(active.id) },
                        colors = ButtonDefaults.outlinedButtonColors(contentColor = colors.error),
                        modifier = Modifier.align(Alignment.End).heightIn(min = MinTouch).testTag(PenTags.TRANSFER_CANCEL),
                    ) { Text(stringResource(R.string.ui_cancel)) }
                }
            }
        }
        if (snapshot.queued.isNotEmpty()) {
            Text(
                pluralStringResource(R.plurals.ui_queued_transfers, snapshot.queued.size, snapshot.queued.size),
                style = MaterialTheme.typography.titleSmall,
                modifier = Modifier.semantics { heading() },
            )
            Column {
                snapshot.queued.forEachIndexed { index, item ->
                    if (index > 0) HorizontalDivider(color = colors.outlineVariant)
                    Row(Modifier.fillMaxWidth().heightIn(min = MinTouch).padding(vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                        Text("${index + 1}", style = MaterialTheme.typography.labelLarge, color = colors.primary, modifier = Modifier.padding(end = 12.dp))
                        Column(Modifier.weight(1f)) {
                            Text(item.title, style = MaterialTheme.typography.bodyLarge, maxLines = 2, overflow = TextOverflow.Ellipsis)
                            Text(transferAction(item), style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant)
                        }
                    }
                }
            }
        }
        snapshot.recent.firstOrNull()?.let { TransferOutcome(it) }
    }
}

@Composable
private fun TransferOutcome(item: TransferItem) {
    val colors = MaterialTheme.colorScheme
    val status = LocalPenStatusColors.current
    val (container, content, icon) = when (item.state) {
        TransferState.COMPLETED -> Triple(status.successContainer, status.onSuccessContainer, PenIcons.Check)
        TransferState.FAILED -> Triple(colors.errorContainer, colors.onErrorContainer, PenIcons.Warning)
        else -> Triple(colors.surfaceContainerHighest, colors.onSurfaceVariant, PenIcons.Close)
    }
    val headline = when (item.state) {
        TransferState.COMPLETED -> stringResource(R.string.ui_task_complete, transferAction(item))
        TransferState.FAILED -> stringResource(R.string.ui_task_failed, transferAction(item))
        else -> stringResource(R.string.ui_transfer_canceled)
    }
    Surface(shape = MaterialTheme.shapes.medium, color = container, contentColor = content, modifier = Modifier.fillMaxWidth()) {
        Row(Modifier.padding(12.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Icon(icon, contentDescription = null, modifier = Modifier.size(20.dp))
            Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(headline, style = MaterialTheme.typography.titleSmall)
                Text(item.title, style = MaterialTheme.typography.bodyMedium)
                // A cancellation can carry what it left behind (for example a kept phone backup).
                val detail = if (item.state == TransferState.FAILED) item.error else item.error ?: item.stage.takeIf { it.isNotBlank() }
                if (detail != null) Text(detail, style = MaterialTheme.typography.bodySmall)
            }
        }
    }
}

// ---------------------------------------------------------------------------------------------
// 3-tab navigation shell
// ---------------------------------------------------------------------------------------------

private fun TopTab.icon(): ImageVector = when (this) {
    TopTab.PEN -> PenIcons.Pen
    TopTab.LIBRARY -> PenIcons.Books
    TopTab.MORE -> PenIcons.More
}

/**
 * App frame: content above a Material 3 [NavigationBar] (Pen, Library, More) with the
 * [FloatingTransferPill] docked between them, so content padding already excludes both.
 * [tabLabel] is supplied by the caller until the Slice 6 string expansion adds tab resources.
 */
@Composable
fun PenScaffold(
    activeTab: TopTab,
    pendingBadgeCount: Int,
    transferSnapshot: TransferQueueSnapshot,
    onSelectTab: (TopTab) -> Unit,
    onOpenTransfers: () -> Unit,
    tabLabel: (TopTab) -> String,
    modifier: Modifier = Modifier,
    topBar: @Composable () -> Unit = {},
    content: @Composable (PaddingValues) -> Unit,
) {
    Scaffold(
        modifier = modifier,
        topBar = topBar,
        containerColor = MaterialTheme.colorScheme.surface,
        bottomBar = {
            Column {
                FloatingTransferPill(
                    snapshot = transferSnapshot,
                    onClick = onOpenTransfers,
                    modifier = Modifier.padding(horizontal = 12.dp, vertical = 8.dp),
                )
                NavigationBar(modifier = Modifier.testTag(PenTags.NAV_BAR)) {
                    TopTab.entries.forEach { tab ->
                        val label = tabLabel(tab)
                        NavigationBarItem(
                            selected = tab == activeTab,
                            onClick = { onSelectTab(tab) },
                            icon = {
                                BadgedBox(badge = {
                                    if (tab == TopTab.PEN && pendingBadgeCount > 0) {
                                        Badge(Modifier.testTag(PenTags.PEN_BADGE)) {
                                            Text(if (pendingBadgeCount > 99) "99+" else pendingBadgeCount.toString())
                                        }
                                    }
                                }) { Icon(tab.icon(), contentDescription = null) }
                            },
                            label = { Text(label, maxLines = 1, overflow = TextOverflow.Ellipsis) },
                            modifier = Modifier.testTag(PenTags.tab(tab)),
                        )
                    }
                }
            }
        },
        content = content,
    )
}
