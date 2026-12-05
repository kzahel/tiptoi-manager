package io.github.kzahel.tiptoimanager.ui

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.selection.toggleable
import androidx.compose.material3.Button
import androidx.compose.material3.Checkbox
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import io.github.kzahel.tiptoimanager.CatalogLanguage

/**
 * Catalog feeds to browse, independent of the app UI language. Opened from the Library header
 * pill and reused by the More tab. Each toggle reports the full new set immediately; the last
 * selected language cannot be unchecked. Languages without a live publisher feed are honest
 * preview rows (selectable, labeled pending), never silently empty.
 */
@Composable
fun CatalogLanguagesSheet(
    selected: Set<CatalogLanguage>,
    onChange: (Set<CatalogLanguage>) -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = MaterialTheme.colorScheme
    PenModalSheet(
        onDismiss = onDismiss,
        title = LibraryCopy.CATALOG_LANGUAGES,
        modifier = Modifier.testTag(LibraryTags.LANGUAGES_SHEET),
    ) {
        Text(LibraryCopy.CATALOG_LANGUAGES_BODY, style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant)
        Column {
            CatalogLanguage.entries.forEach { lang ->
                val checked = lang in selected
                val last = checked && selected.size == 1
                Row(
                    Modifier
                        .fillMaxWidth()
                        .heightIn(min = 56.dp)
                        .toggleable(value = checked, enabled = !last, role = Role.Checkbox) { on ->
                            onChange(if (on) selected + lang else selected - lang)
                        }
                        .testTag(LibraryTags.language(lang)),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Checkbox(checked = checked, onCheckedChange = null, enabled = !last)
                    Column(Modifier.weight(1f).padding(start = 12.dp, top = 6.dp, bottom = 6.dp)) {
                        Text(LibraryCopy.languageRow(lang), style = MaterialTheme.typography.bodyLarge)
                        Text(
                            if (lang.liveSupported) LibraryCopy.FEED_LIVE else LibraryCopy.FEED_PENDING,
                            style = MaterialTheme.typography.bodySmall,
                            color = if (lang.liveSupported) LocalPenStatusColors.current.success else colors.onSurfaceVariant,
                        )
                    }
                }
            }
        }
        if (selected.size == 1) {
            Text(LibraryCopy.LAST_LANGUAGE, style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant)
        }
        val pending = selected.filterNot { it.liveSupported }.sortedBy { it.ordinal }
        if (pending.isNotEmpty()) {
            Surface(shape = MaterialTheme.shapes.medium, color = colors.surfaceContainerHighest, modifier = Modifier.fillMaxWidth()) {
                Text(
                    if (selected.none { it.liveSupported }) LibraryCopy.LIVE_HIDDEN_NOTICE else LibraryCopy.pendingNotice(pending),
                    style = MaterialTheme.typography.bodySmall,
                    modifier = Modifier.padding(12.dp),
                )
            }
        }
        Button(
            onClick = onDismiss,
            modifier = Modifier.fillMaxWidth().heightIn(min = MinTouchTarget).testTag(LibraryTags.LANGUAGES_DONE),
        ) { Text(LibraryCopy.DONE) }
    }
}

/** Header pill label, for example `DE ▾` or `DE + FR ▾`. */
internal fun catalogPillText(selected: Set<CatalogLanguage>): String =
    LibraryCopy.catalogLanguagesPill(selected.ifEmpty { CatalogLanguage.DEFAULT }) + " ▾"
