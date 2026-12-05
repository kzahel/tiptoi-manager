package io.github.kzahel.tiptoimanager.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.dp
import io.github.kzahel.tiptoimanager.R

/**
 * Setup steps, the local-only privacy explanation, version, and the bundled `NOTICE.txt` plus
 * license texts. [loadLicenses] reads the APK assets when the viewer opens.
 */
@Composable
fun HelpAboutScreen(
    versionName: String,
    onBack: () -> Unit,
    onConnect: () -> Unit,
    onOpenLibrary: () -> Unit,
    onOpenUrl: (String) -> Unit,
    loadLicenses: () -> String,
    modifier: Modifier = Modifier,
    contentPadding: PaddingValues = PaddingValues(),
) {
    var showLicenses by rememberSaveable { mutableStateOf(false) }
    val colors = MaterialTheme.colorScheme
    Column(modifier.fillMaxSize().testTag(AppTags.HELP_ABOUT)) {
        PenScreenHeader(title = stringResource(R.string.label_help_about), onBack = onBack)
        Column(
            Modifier
                .fillMaxSize()
                .verticalScroll(rememberScrollState())
                .padding(start = 16.dp, end = 16.dp, top = 4.dp, bottom = 16.dp + contentPadding.calculateBottomPadding()),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            Text(stringResource(R.string.ui_getting_started), style = MaterialTheme.typography.titleLarge, modifier = Modifier.semantics { heading() })
            StepRow(PenIcons.Usb, stringResource(R.string.ui_1_connect_your_pen), stringResource(R.string.ui_use_a_usb_data_cable_or_adapter), onConnect)
            StepRow(PenIcons.Books, stringResource(R.string.ui_2_find_a_book), stringResource(R.string.ui_browse_or_search_the_catalog), onOpenLibrary)
            StepRow(PenIcons.Transfer, stringResource(R.string.ui_3_download_install), stringResource(R.string.ui_keep_the_pen_connected_until_done), null)

            Surface(shape = MaterialTheme.shapes.large, color = colors.primaryContainer, contentColor = colors.onPrimaryContainer, modifier = Modifier.fillMaxWidth()) {
                Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(HelpCopy.PRIVACY_TITLE, style = MaterialTheme.typography.titleMedium, modifier = Modifier.semantics { heading() })
                    Text(HelpCopy.PRIVACY_BODY, style = MaterialTheme.typography.bodyMedium)
                    Text(stringResource(R.string.ui_independent_open_source_usb_manager_no_account_your_library_stays_on), style = MaterialTheme.typography.bodyMedium)
                }
            }
            Text(stringResource(R.string.ui_independent), style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant)
            Text(stringResource(R.string.ui_choose_keep_downloads_for_offline_reuse_or_transfer_only_to_discard), style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant)
            OutlinedButton(onClick = { onOpenUrl(PRIVACY_URL) }, modifier = Modifier.fillMaxWidth().heightIn(min = MinTouchTarget)) {
                Text(stringResource(R.string.ui_privacy))
            }
            OutlinedButton(onClick = { onOpenUrl(SOURCE_URL) }, modifier = Modifier.fillMaxWidth().heightIn(min = MinTouchTarget)) {
                Text(stringResource(R.string.ui_source_support))
            }
            OutlinedButton(
                onClick = { showLicenses = true },
                modifier = Modifier.fillMaxWidth().heightIn(min = MinTouchTarget).testTag(AppTags.LICENSES),
            ) { Text(stringResource(R.string.ui_open_source_licenses)) }
            Text(
                stringResource(R.string.ui_version_1_s, versionName),
                style = MaterialTheme.typography.bodySmall,
                color = colors.onSurfaceVariant,
                modifier = Modifier.testTag(AppTags.VERSION),
            )
        }
    }
    if (showLicenses) {
        val text = remember { runCatching(loadLicenses).getOrElse { it.message.orEmpty() } }
        PenModalSheet(onDismiss = { showLicenses = false }, title = HelpCopy.LICENSES_TITLE, modifier = Modifier.testTag(AppTags.LICENSES_SHEET)) {
            SelectionContainer {
                Text(text, style = MaterialTheme.typography.bodySmall.copy(fontFamily = FontFamily.Monospace))
            }
        }
    }
}

@Composable
private fun StepRow(icon: ImageVector, title: String, subtitle: String, onClick: (() -> Unit)?) {
    val content = @Composable {
        Row(Modifier.padding(12.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(16.dp)) {
            Icon(icon, contentDescription = null, tint = MaterialTheme.colorScheme.primary, modifier = Modifier.size(24.dp))
            Column(Modifier.weight(1f)) {
                Text(title, style = MaterialTheme.typography.titleSmall)
                Text(subtitle, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            if (onClick != null) Icon(PenIcons.Chevron, contentDescription = null, modifier = Modifier.size(18.dp))
        }
    }
    val modifier = Modifier.fillMaxWidth().heightIn(min = MinTouchTarget)
    if (onClick != null) {
        Surface(onClick = onClick, shape = MaterialTheme.shapes.medium, color = MaterialTheme.colorScheme.surfaceContainer, modifier = modifier) { content() }
    } else {
        Surface(shape = MaterialTheme.shapes.medium, color = MaterialTheme.colorScheme.surfaceContainer, modifier = modifier) { content() }
    }
}

private const val PRIVACY_URL = "https://kzahel.github.io/tiptoi-manager/privacy/"
private const val SOURCE_URL = "https://github.com/kzahel/tiptoi-manager"
