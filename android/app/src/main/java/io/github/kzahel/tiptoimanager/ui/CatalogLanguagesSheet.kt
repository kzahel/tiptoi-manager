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
 * pill and reused by the More tab. Only languages with a live publisher feed can be selected;
 * upcoming languages are shown as disabled "Coming soon" rows so users can never hide the live
 * catalog behind an unusable feed.
 */
@Composable
fun CatalogLanguagesSheet(
    selected: Set<CatalogLanguage>,
    onChange: (Set<CatalogLanguage>) -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = MaterialTheme.colorScheme
    val activeLive = selected.filter { it.liveSupported }.toSet().ifEmpty { CatalogLanguage.DEFAULT }
    PenModalSheet(
        onDismiss = onDismiss,
        title = LibraryCopy.CATALOG_LANGUAGES,
        modifier = Modifier.testTag(LibraryTags.LANGUAGES_SHEET),
    ) {
        Text(LibraryCopy.CATALOG_LANGUAGES_BODY, style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant)
        Column {
            CatalogLanguage.entries.forEach { lang ->
                val selectable = lang.liveSupported
                val checked = selectable && lang in activeLive
                val enabled = selectable && !(checked && activeLive.size == 1)
                Row(
                    Modifier
                        .fillMaxWidth()
                        .heightIn(min = 56.dp)
                        .toggleable(value = checked, enabled = enabled, role = Role.Checkbox) { on ->
                            if (selectable) onChange(if (on) activeLive + lang else activeLive - lang)
                        }
                        .testTag(LibraryTags.language(lang)),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Checkbox(checked = checked, onCheckedChange = null, enabled = enabled)
                    Column(Modifier.weight(1f).padding(start = 12.dp, top = 6.dp, bottom = 6.dp)) {
                        Text(
                            LibraryCopy.languageRow(lang),
                            style = MaterialTheme.typography.bodyLarge,
                            color = if (selectable) colors.onSurface else colors.onSurfaceVariant,
                        )
                        Text(
                            if (selectable) LibraryCopy.FEED_LIVE else LibraryCopy.FEED_PENDING,
                            style = MaterialTheme.typography.bodySmall,
                            color = if (selectable) LocalPenStatusColors.current.success else colors.onSurfaceVariant,
                        )
                    }
                }
            }
        }
        if (activeLive.size == 1 && CatalogLanguage.entries.count { it.liveSupported } > 1) {
            Text(LibraryCopy.LAST_LANGUAGE, style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant)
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
