package io.github.kzahel.tiptoimanager.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import io.github.kzahel.tiptoimanager.PenSort
import io.github.kzahel.tiptoimanager.PenStorageSummary
import io.github.kzahel.tiptoimanager.ProductKind
import io.github.kzahel.tiptoimanager.R
import java.text.DateFormat
import java.util.Date

/** Stable semantics tags for the Pen screens' Compose UI tests. */
object PenScreenTags {
    const val PEN_LANGUAGE = "pen-language"
    const val STORAGE_PEN_LANGUAGE = "storage-pen-language"
    const val CONNECT_WIZARD = "connect-wizard"
    const val WIZARD_CONTINUE = "wizard-continue"
    const val WIZARD_OPEN_PICKER = "wizard-open-picker"
    const val WIZARD_CHOOSE_MANUALLY = "wizard-choose-manually"
    const val WIZARD_FINISH = "wizard-finish"
    const val WIZARD_ERROR = "wizard-error"
    const val CABLE_HELP = "wizard-cable-help"
    const val CABLE_HELP_BODY = "wizard-cable-help-body"
    const val SAF_DIAGRAM = "saf-diagram"
    const val SAF_CALLOUT = "saf-callout"
    const val SAF_ALLOW = "saf-allow"
    fun wizardStep(number: Int) = "wizard-step-$number"

    const val PEN_HOME = "pen-home"
    const val PEN_TITLE = "pen-home-title"
    const val CONNECTION_GUIDE = "pen-connection-guide"
    const val PEN_SWITCHER_PILL = "pen-switcher-pill"
    const val PEN_SWITCHER_SHEET = "pen-switcher-sheet"
    fun penOption(profileId: String) = "pen-option-$profileId"
    const val FIRST_RUN = "pen-first-run"
    const val CONNECT_CTA = "pen-connect-cta"
    const val PEN_HERO = "pen-hero"
    const val RENAME_BUTTON = "pen-rename"
    const val STORAGE_BAR = "pen-storage-bar"
    const val TAP_CARD = "tap-card"
    const val TAP_AUTO_INSTALL = "tap-auto-install"
    const val TAP_INSTALL = "tap-install"
    const val TAP_CANCEL = "tap-cancel"
    const val TAP_REVIEW_CARD = "tap-review-card"
    const val WAITING_CARD = "waiting-card"
    const val WAITING_INSTALL = "waiting-install"
    const val WAITING_REVIEW = "waiting-review"
    const val WAITING_OFFLINE = "waiting-offline"
    const val INSTALLED_SEARCH = "installed-search"
    fun sort(sort: PenSort) = "sort-${sort.name.lowercase()}"
    fun titleRow(filename: String) = "title-row-$filename"

    const val PEN_STORAGE = "pen-storage"
    const val STORAGE_SUMMARY = "storage-summary"
    const val HONEST_DATES = "storage-honest-dates"
    const val REMOVE_DISABLED = "storage-remove-disabled"
    fun removeButton(filename: String) = "remove-$filename"
    fun protectedLabel(filename: String) = "protected-$filename"
}

internal val MinTouchTarget = 48.dp

@Composable
internal fun sizeText(bytes: Long): String =
    if (bytes >= 1_000_000_000) stringResource(R.string.ui_gb, bytes / 1e9) else stringResource(R.string.ui_mb, bytes / 1e6)

/** Medium date in the UI locale, or the localized "Date unavailable" for missing/zero dates. */
@Composable
internal fun dateText(millis: Long?): String {
    val locale = LocalConfiguration.current.locales[0]
    return millis?.takeIf { it > 0 }?.let { DateFormat.getDateInstance(DateFormat.MEDIUM, locale).format(Date(it)) }
        ?: stringResource(R.string.ui_date_unavailable)
}

internal fun ProductKind.label(): String = when (this) {
    ProductKind.BOOK -> PenCopy.KIND_BOOK
    ProductKind.GAME -> PenCopy.KIND_GAME
    ProductKind.AUDIO -> PenCopy.KIND_AUDIO
    ProductKind.CUSTOM -> PenCopy.KIND_CUSTOM
    ProductKind.TITLE -> PenCopy.KIND_TITLE
}

@Composable
internal fun KindTag(kind: ProductKind, modifier: Modifier = Modifier) {
    val colors = MaterialTheme.colorScheme
    val (container, content) = when (kind) {
        ProductKind.GAME -> colors.secondaryContainer to colors.onSecondaryContainer
        ProductKind.CUSTOM -> colors.tertiaryContainer to colors.onTertiaryContainer
        else -> colors.primaryContainer to colors.onPrimaryContainer
    }
    Surface(shape = RoundedCornerShape(6.dp), color = container, contentColor = content, modifier = modifier) {
        Text(kind.label(), style = MaterialTheme.typography.labelSmall, modifier = Modifier.padding(horizontal = 6.dp, vertical = 2.dp))
    }
}

/** Used-space bar. Falls back to nothing when the total capacity is unknown. */
@Composable
internal fun StorageMeter(summary: PenStorageSummary, modifier: Modifier = Modifier, height: Dp = 8.dp) {
    val percentFree = summary.percentFree ?: return
    val colors = MaterialTheme.colorScheme
    LinearProgressIndicator(
        progress = { (100 - percentFree) / 100f },
        modifier = modifier.fillMaxWidth().height(height),
        color = if (percentFree < 10) colors.error else colors.primary,
        trackColor = colors.outlineVariant,
        strokeCap = StrokeCap.Round,
        gapSize = 0.dp,
        drawStopIndicator = {},
    )
}

/** Screen title row with an optional Back button and trailing actions. */
@Composable
internal fun PenScreenHeader(
    title: String,
    modifier: Modifier = Modifier,
    onBack: (() -> Unit)? = null,
    subtitle: String? = null,
    titleContent: (@Composable () -> Unit)? = null,
    actions: @Composable RowScope.() -> Unit = {},
) {
    Row(
        modifier.fillMaxWidth().heightIn(min = 64.dp).padding(start = if (onBack == null) 16.dp else 4.dp, end = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (onBack != null) {
            IconButton(onClick = onBack) { Icon(PenIcons.Back, contentDescription = stringResource(R.string.ui_back)) }
        }
        Column(Modifier.weight(1f)) {
            if (titleContent != null) {
                titleContent()
            } else {
                Text(
                    title, style = MaterialTheme.typography.headlineSmall, maxLines = 2, overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.semantics { heading() }.testTag(PenScreenTags.PEN_TITLE),
                )
            }
            if (subtitle != null) {
                Text(subtitle, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
        actions()
    }
}

@Composable
internal fun SortChips(options: List<Pair<PenSort, String>>, selected: PenSort, onSelect: (PenSort) -> Unit, modifier: Modifier = Modifier) {
    Row(
        modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        options.forEach { (sort, label) ->
            FilterChip(
                selected = sort == selected,
                onClick = { onSelect(sort) },
                label = { Text(label) },
                leadingIcon = if (sort == selected) {
                    { Icon(PenIcons.Check, contentDescription = null, modifier = Modifier.size(18.dp)) }
                } else null,
                modifier = Modifier.heightIn(min = MinTouchTarget).testTag(PenScreenTags.sort(sort)),
            )
        }
    }
}

internal fun List<PenTitle>.sortedFor(sort: PenSort): List<PenTitle> =
    sort.order(this, { it.title }, { it.sizeBytes }, { it.modifiedAt?.takeIf { date -> date > 0 } })

internal val PenSort.isDateSort: Boolean get() = this == PenSort.OLDEST || this == PenSort.NEWEST

/**
 * Cover, title, kind tag, size and (for date sorts) the honest file date. [trailing] holds row
 * actions such as Remove; the rest of the row opens the title.
 */
@Composable
internal fun PenTitleRow(
    title: PenTitle,
    showDate: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    emphasizeSize: Boolean = false,
    trailing: (@Composable RowScope.() -> Unit)? = null,
) {
    val colors = MaterialTheme.colorScheme
    Row(
        modifier.fillMaxWidth().heightIn(min = 72.dp).padding(horizontal = 16.dp, vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Row(
            Modifier
                .weight(1f)
                .clip(MaterialTheme.shapes.medium)
                .clickable(onClick = onClick)
                .testTag(PenScreenTags.titleRow(title.filename)),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            BookCover(title.title, title.kind, title.coverSeed, title.cover, Modifier.width(48.dp))
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(title.title, style = MaterialTheme.typography.titleSmall, maxLines = 2, overflow = TextOverflow.Ellipsis)
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    KindTag(title.kind)
                    Text(
                        sizeText(title.sizeBytes),
                        style = if (emphasizeSize) MaterialTheme.typography.labelLarge else MaterialTheme.typography.bodySmall,
                        color = colors.onSurfaceVariant,
                    )
                }
                if (showDate) {
                    Text(
                        PenCopy.fileDate(dateText(title.modifiedAt)),
                        style = MaterialTheme.typography.bodySmall,
                        color = colors.onSurfaceVariant,
                    )
                }
            }
        }
        trailing?.invoke(this)
    }
}
