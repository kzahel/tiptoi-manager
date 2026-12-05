package io.github.kzahel.tiptoimanager.ui

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import io.github.kzahel.tiptoimanager.ConnectStep
import io.github.kzahel.tiptoimanager.R

/** Why the access step is being retried. */
enum class ConnectProblem { CANCELED, NOT_A_PEN }

/**
 * Guided connection: 1. Plug in, 2. Allow access, 3. Ready. Stateless: the caller derives [step]
 * (see `resolveConnectStep`) from USB observation and the picker result, and launches Android's
 * folder picker from [onOpenPicker]. Picker cancellation or a non-pen folder returns here with
 * [problem] set; the mounted volume is never assumed to be the pen.
 */
@Composable
fun ConnectWizardScreen(
    step: ConnectStep,
    onContinue: () -> Unit,
    onOpenPicker: () -> Unit,
    onChooseManually: () -> Unit,
    onFinish: () -> Unit,
    modifier: Modifier = Modifier,
    onBack: (() -> Unit)? = null,
    problem: ConnectProblem? = null,
    problemDetail: String? = null,
    reading: Boolean = false,
    penName: String? = null,
    readySummary: String? = null,
    contentPadding: PaddingValues = PaddingValues(),
) {
    Column(
        modifier
            .fillMaxSize()
            .padding(contentPadding)
            .verticalScroll(rememberScrollState())
            .testTag(PenScreenTags.CONNECT_WIZARD),
    ) {
        PenScreenHeader(title = stringResource(R.string.ui_connect_setup), onBack = onBack)
        Column(
            Modifier.padding(start = 16.dp, end = 16.dp, bottom = 24.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            WizardStepper(step)
            when (step) {
                ConnectStep.PLUG_IN -> PlugInStep(onContinue, onChooseManually)
                ConnectStep.ALLOW_ACCESS -> AllowAccessStep(problem, problemDetail, reading, onOpenPicker, onChooseManually)
                ConnectStep.READY -> ReadyStep(penName, readySummary, onFinish)
            }
        }
    }
}

@Composable
private fun WizardStepper(current: ConnectStep) {
    val colors = MaterialTheme.colorScheme
    val stepCaption = stringResource(R.string.connect_step, current.number)
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.Top) {
            ConnectStep.entries.forEach { step ->
                val done = step.ordinal < current.ordinal
                val active = step == current
                val label = when (step) {
                    ConnectStep.PLUG_IN -> PenCopy.STEP_PLUG_IN
                    ConnectStep.ALLOW_ACCESS -> PenCopy.STEP_ALLOW
                    ConnectStep.READY -> PenCopy.STEP_READY
                }
                Column(
                    Modifier
                        .weight(1f)
                        .semantics(mergeDescendants = true) { selected = active }
                        .testTag(PenScreenTags.wizardStep(step.number)),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    Box(
                        Modifier
                            .size(32.dp)
                            .background(if (done || active) colors.primary else colors.surfaceContainerHighest, CircleShape),
                        contentAlignment = Alignment.Center,
                    ) {
                        if (done) {
                            Icon(PenIcons.Check, contentDescription = null, tint = colors.onPrimary, modifier = Modifier.size(18.dp))
                        } else {
                            Text(
                                "${step.number}",
                                style = MaterialTheme.typography.labelLarge,
                                color = if (active) colors.onPrimary else colors.onSurfaceVariant,
                            )
                        }
                    }
                    Text(
                        label,
                        style = MaterialTheme.typography.labelMedium,
                        fontWeight = if (active) FontWeight.Bold else FontWeight.Normal,
                        color = if (active) colors.onSurface else colors.onSurfaceVariant,
                        textAlign = TextAlign.Center,
                    )
                }
            }
        }
        Text(stepCaption, style = MaterialTheme.typography.labelLarge, color = colors.primary)
    }
}

@Composable
private fun StepCard(
    modifier: Modifier = Modifier,
    hero: Boolean = false,
    content: @Composable ColumnScope.() -> Unit,
) {
    val colors = MaterialTheme.colorScheme
    Surface(
        shape = MaterialTheme.shapes.large,
        color = if (hero) colors.primaryContainer else colors.surfaceContainerLow,
        contentColor = if (hero) colors.onPrimaryContainer else colors.onSurface,
        modifier = modifier.fillMaxWidth(),
    ) {
        Column(Modifier.padding(20.dp), verticalArrangement = Arrangement.spacedBy(12.dp), content = content)
    }
}

@Composable
private fun PlugInStep(onContinue: () -> Unit, onChooseManually: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    StepCard {
        PenAvatar(Modifier.align(Alignment.CenterHorizontally), size = 72.dp)
        Text(
            stringResource(R.string.connect_plug_title),
            style = MaterialTheme.typography.titleLarge,
            modifier = Modifier.semantics { heading() },
        )
        Text(stringResource(R.string.connect_plug_body), style = MaterialTheme.typography.bodyLarge, color = colors.onSurfaceVariant)
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
            Text(stringResource(R.string.connect_waiting), style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant)
        }
        Button(
            onClick = onContinue,
            modifier = Modifier.fillMaxWidth().heightIn(min = MinTouchTarget).testTag(PenScreenTags.WIZARD_CONTINUE),
        ) { Text(PenCopy.PEN_IS_PLUGGED_IN) }
        TextButton(
            onClick = onChooseManually,
            modifier = Modifier.fillMaxWidth().heightIn(min = MinTouchTarget).testTag(PenScreenTags.WIZARD_CHOOSE_MANUALLY),
        ) { Text(stringResource(R.string.connect_choose_manually)) }
    }
    CableHelp()
}

/** Expandable tip. Power and data are different: never blame every detection failure on the cable. */
@Composable
private fun CableHelp() {
    var expanded by rememberSaveable { mutableStateOf(false) }
    val colors = MaterialTheme.colorScheme
    val expandedText = stringResource(if (expanded) R.string.ui_done else R.string.ui_read_more)
    Surface(
        onClick = { expanded = !expanded },
        shape = MaterialTheme.shapes.large,
        color = colors.surfaceContainerHigh,
        modifier = Modifier
            .fillMaxWidth()
            .semantics { stateDescription = expandedText }
            .testTag(PenScreenTags.CABLE_HELP),
    ) {
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(Modifier.heightIn(min = 24.dp), verticalAlignment = Alignment.CenterVertically) {
                Icon(PenIcons.Usb, contentDescription = null, tint = colors.primary)
                Spacer(Modifier.width(12.dp))
                Text(stringResource(R.string.connect_cable_help), style = MaterialTheme.typography.titleSmall, modifier = Modifier.weight(1f))
                Icon(
                    PenIcons.ChevronDown, contentDescription = null, tint = colors.onSurfaceVariant,
                    modifier = Modifier.rotate(if (expanded) 180f else 0f),
                )
            }
            AnimatedVisibility(
                visible = expanded,
                enter = fadeIn() + expandVertically(),
                exit = fadeOut() + shrinkVertically(),
            ) {
                Column(Modifier.testTag(PenScreenTags.CABLE_HELP_BODY), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(stringResource(R.string.connect_cable_body), style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant)
                    Text(PenCopy.CABLE_POWER_NOTE, style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant)
                }
            }
        }
    }
}

@Composable
private fun AllowAccessStep(
    problem: ConnectProblem?,
    problemDetail: String?,
    reading: Boolean,
    onOpenPicker: () -> Unit,
    onChooseManually: () -> Unit,
) {
    val colors = MaterialTheme.colorScheme
    if (problem != null) ConnectProblemBanner(problem, problemDetail)
    StepCard {
        Text(
            stringResource(R.string.connect_allow_title),
            style = MaterialTheme.typography.titleLarge,
            modifier = Modifier.semantics { heading() },
        )
        Text(allowOneLiner(), style = MaterialTheme.typography.bodyLarge)
        SafPickerDiagram()
        if (reading) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                CircularProgressIndicator(Modifier.size(24.dp), strokeWidth = 2.5.dp)
                Column {
                    Text(stringResource(R.string.connect_reading), style = MaterialTheme.typography.titleSmall)
                    Text(stringResource(R.string.connect_reading_body), style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant)
                }
            }
        } else {
            Button(
                onClick = onOpenPicker,
                modifier = Modifier.fillMaxWidth().heightIn(min = MinTouchTarget).testTag(PenScreenTags.WIZARD_OPEN_PICKER),
            ) { Text(stringResource(R.string.connect_allow_access)) }
            TextButton(
                onClick = onChooseManually,
                modifier = Modifier.fillMaxWidth().heightIn(min = MinTouchTarget).testTag(PenScreenTags.WIZARD_CHOOSE_MANUALLY),
            ) { Text(stringResource(R.string.connect_choose_manually)) }
        }
    }
}

/** Bolds the button names inside the one-sentence instruction. */
private fun allowOneLiner() = buildAnnotatedString {
    val text = PenCopy.ALLOW_ONE_LINER
    val emphasis = PenCopy.ALLOW_BUTTON_NAMES
    val start = text.indexOf(emphasis)
    if (start < 0) { append(text); return@buildAnnotatedString }
    append(text.substring(0, start))
    withStyle(SpanStyle(fontWeight = FontWeight.Bold)) { append(emphasis) }
    append(text.substring(start + emphasis.length))
}

@Composable
private fun ConnectProblemBanner(problem: ConnectProblem, detail: String?) {
    val colors = MaterialTheme.colorScheme
    Surface(
        shape = MaterialTheme.shapes.medium,
        color = colors.errorContainer,
        contentColor = colors.onErrorContainer,
        modifier = Modifier.fillMaxWidth().testTag(PenScreenTags.WIZARD_ERROR),
    ) {
        Row(Modifier.padding(16.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Icon(PenIcons.Warning, contentDescription = null)
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                when (problem) {
                    ConnectProblem.CANCELED -> Text(stringResource(R.string.connect_canceled), style = MaterialTheme.typography.bodyMedium)
                    ConnectProblem.NOT_A_PEN -> {
                        Text(stringResource(R.string.connect_try_folder), style = MaterialTheme.typography.titleSmall)
                        Text(detail ?: PenCopy.NOT_A_PEN, style = MaterialTheme.typography.bodyMedium)
                    }
                }
            }
        }
    }
}

/**
 * Simplified, original drawing of Android's folder picker on the pen's root: the folder list is
 * dimmed ("don't open anything") and a high-contrast callout arrow points at the highlighted
 * **Use this folder / Allow** button at the bottom.
 */
@Composable
fun SafPickerDiagram(modifier: Modifier = Modifier) {
    val colors = MaterialTheme.colorScheme
    Surface(
        shape = RoundedCornerShape(18.dp),
        color = colors.surface,
        border = BorderStroke(1.dp, colors.outlineVariant),
        modifier = modifier
            .fillMaxWidth()
            .semantics(mergeDescendants = true) {
                contentDescription = PenCopy.SAF_DIAGRAM_DESCRIPTION
                role = Role.Image
            }
            .testTag(PenScreenTags.SAF_DIAGRAM),
    ) {
        Column {
            Row(
                Modifier.fillMaxWidth().background(colors.surfaceContainerHigh).padding(horizontal = 14.dp, vertical = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Icon(PenIcons.Usb, contentDescription = null, tint = colors.onSurfaceVariant, modifier = Modifier.size(20.dp))
                Text(PenCopy.SAF_DRIVE, style = MaterialTheme.typography.titleSmall, modifier = Modifier.weight(1f))
                Icon(PenIcons.More, contentDescription = null, tint = colors.onSurfaceVariant, modifier = Modifier.size(20.dp).rotate(90f))
            }
            Column(Modifier.alpha(0.5f).padding(vertical = 4.dp)) {
                SafRow(PenIcons.Folder, PenCopy.SAF_FOLDER)
                HorizontalDivider(color = colors.outlineVariant, modifier = Modifier.padding(start = 48.dp))
                SafRow(PenIcons.File, PenCopy.SAF_FILE_1)
                HorizontalDivider(color = colors.outlineVariant, modifier = Modifier.padding(start = 48.dp))
                SafRow(PenIcons.File, PenCopy.SAF_FILE_2)
            }
            Column(
                Modifier.fillMaxWidth().background(colors.surfaceContainerLow).padding(horizontal = 14.dp, vertical = 12.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Surface(
                    shape = RoundedCornerShape(50),
                    color = colors.secondary,
                    contentColor = colors.onSecondary,
                    modifier = Modifier.testTag(PenScreenTags.SAF_CALLOUT),
                ) {
                    Text(
                        PenCopy.SAF_CALLOUT,
                        style = MaterialTheme.typography.labelLarge,
                        modifier = Modifier.padding(horizontal = 14.dp, vertical = 6.dp),
                    )
                }
                CalloutArrow()
                Box(
                    Modifier
                        .border(3.dp, colors.secondary, RoundedCornerShape(50))
                        .padding(4.dp),
                ) {
                    Surface(
                        shape = RoundedCornerShape(50),
                        color = colors.primary,
                        contentColor = colors.onPrimary,
                        modifier = Modifier.testTag(PenScreenTags.SAF_ALLOW),
                    ) {
                        Text(
                            PenCopy.SAF_ALLOW,
                            style = MaterialTheme.typography.labelLarge,
                            fontWeight = FontWeight.Black,
                            textAlign = TextAlign.Center,
                            modifier = Modifier.padding(horizontal = 20.dp, vertical = 10.dp),
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun SafRow(icon: ImageVector, label: String) {
    Row(
        Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        Icon(icon, contentDescription = null, modifier = Modifier.size(20.dp))
        Text(label, style = MaterialTheme.typography.bodyMedium)
    }
}

@Composable
private fun CalloutArrow() {
    val color = MaterialTheme.colorScheme.secondary
    Canvas(Modifier.width(24.dp).height(30.dp)) {
        val stroke = 3.dp.toPx()
        val x = size.width / 2
        drawLine(color, Offset(x, 2f), Offset(x, size.height - stroke), strokeWidth = stroke, cap = StrokeCap.Round)
        val head = Path().apply {
            moveTo(x - size.width * 0.38f, size.height - size.width * 0.45f)
            lineTo(x, size.height - stroke / 2)
            lineTo(x + size.width * 0.38f, size.height - size.width * 0.45f)
        }
        drawPath(head, color, style = Stroke(width = stroke, cap = StrokeCap.Round))
    }
}

@Composable
private fun ReadyStep(penName: String?, readySummary: String?, onFinish: () -> Unit) {
    StepCard(hero = true) {
        PenAvatar(Modifier.align(Alignment.CenterHorizontally), connected = true, size = 72.dp)
        Text(
            stringResource(R.string.connect_ready),
            style = MaterialTheme.typography.titleLarge,
            modifier = Modifier.semantics { heading() },
        )
        Text(
            stringResource(R.string.connect_ready_body, penName ?: stringResource(R.string.ui_selected_pen)),
            style = MaterialTheme.typography.bodyLarge,
        )
        if (readySummary != null) Text(readySummary, style = MaterialTheme.typography.bodyMedium)
        Text(stringResource(R.string.connect_remembered), style = MaterialTheme.typography.bodySmall)
        Button(
            onClick = onFinish,
            modifier = Modifier.fillMaxWidth().heightIn(min = MinTouchTarget).testTag(PenScreenTags.WIZARD_FINISH),
        ) { Text(stringResource(R.string.connect_view_pen)) }
    }
}
