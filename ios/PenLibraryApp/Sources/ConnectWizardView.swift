import PenLibraryCore
import SwiftUI

/// Guided 3-step iOS USB connection wizard:
/// 1. Plug in (powered Lightning-to-USB-3 Camera Adapter or USB-C adapter)
/// 2. Open in Files (annotated diagram pointing to `tiptoi` under Locations -> Open)
/// 3. Ready (automatic transition on verified pen scan)
public struct ConnectWizardView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.l10n) private var l10n
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase

    @State private var showCableHelp: Bool = false
    @State private var stepTwoExpanded: Bool = false
    private let powerMonitor = DevicePowerMonitor.shared

    public init() {}

    public var body: some View {
        let palette = PenPalette.forScheme(colorScheme)
        let activeStep = effectiveStep
        let connector = effectiveConnector
        let showsLightningPowerGuidance = connector == .lightning && scenePhase == .active
            && model.selectedTab == .pen && !model.showFolderPicker
        #if DEBUG
        let shouldMonitorPower = showsLightningPowerGuidance && model.debugBatteryStateOverride == nil
        #else
        let shouldMonitorPower = showsLightningPowerGuidance
        #endif

        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                stepIndicator(activeStep: activeStep, palette: palette)

                if let err = model.connectErrorMessage {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(palette.onErrorContainer)
                        Text(err)
                            .font(.subheadline)
                            .foregroundStyle(palette.onErrorContainer)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(palette.errorContainer, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .accessibilityIdentifier("connect.errorBanner")
                }

                // Step 1: Plug in
                VStack(alignment: .leading, spacing: 10) {
                    Label(l10n.s("connect_plug_title"), systemImage: "cable.connector")
                        .font(.headline)
                        .foregroundStyle(palette.onSurface)
                    Text(l10n.s(plugBodyKey(for: connector)))
                        .font(.subheadline)
                        .foregroundStyle(palette.onSurfaceVariant)
                        .fixedSize(horizontal: false, vertical: true)

                    if showsLightningPowerGuidance {
                        lightningPowerStatus(palette: palette)
                    }

                    DisclosureGroup(l10n.s("connect_cable_help"), isExpanded: $showCableHelp) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(l10n.s(cableBodyKey(for: connector)))
                                .font(.footnote)
                                .foregroundStyle(palette.onSurfaceVariant)
                            Text(l10n.s("pen_cable_power_note"))
                                .font(.footnote)
                                .foregroundStyle(palette.onSurfaceVariant)
                        }
                        .padding(.top, 6)
                    }
                    .font(.subheadline.weight(.medium))
                    .tint(palette.primary)
                    .accessibilityIdentifier("connect.cableHelp")
                }
                .padding(16)
                .background(palette.surfaceContainerLow, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                // Step 2: Open in Files
                VStack(alignment: .leading, spacing: 12) {
                    Label(l10n.s("ios_connect_allow_title"), systemImage: "folder.badge.plus")
                        .font(.headline)
                        .foregroundStyle(palette.onSurface)
                    Text(l10n.s("ios_connect_allow_one_liner"))
                        .font(.subheadline)
                        .foregroundStyle(palette.onSurfaceVariant)
                        .fixedSize(horizontal: false, vertical: true)

                    FilesPickerDiagram(palette: palette, l10n: l10n)
                        .accessibilityLabel(l10n.s("ios_connect_diagram_description"))

                    Button {
                        stepTwoExpanded = true
                        model.showFolderPicker = true
                    } label: {
                        HStack {
                            if model.isScanningPen {
                                ProgressView()
                                    .tint(palette.onPrimary)
                            } else {
                                Image(systemName: "folder")
                            }
                            Text(model.isScanningPen ? l10n.s("connect_reading") : l10n.s("ios_connect_picker_button"))
                                .fontWeight(.semibold)
                        }
                        .foregroundStyle(palette.onPrimary)
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(palette.primary)
                    .controlSize(.large)
                    .disabled(model.isScanningPen)
                    .accessibilityIdentifier("connect.openFilesPickerButton")

                    Text(l10n.s("ios_connect_remembered"))
                        .font(.caption)
                        .foregroundStyle(palette.onSurfaceVariant)
                }
                .padding(16)
                .background(palette.surfaceContainerLow, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                if model.sessionState.knownProfiles.isEmpty && !model.sessionState.demoMode {
                    Button {
                        model.setDemoMode(true)
                    } label: {
                        Label(l10n.s("ui_demo"), systemImage: "sparkles")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .tint(palette.primary)
                    .controlSize(.large)
                    .accessibilityIdentifier("connect.exploreDemoButton")
                }
            }
            .padding(16)
            .padding(.bottom, tabBarClearance)
        }
        .background(palette.background)
        .navigationTitle(l10n.s("ui_connect_setup"))
        .navigationBarTitleDisplayMode(.inline)
        .task(id: shouldMonitorPower) {
            if shouldMonitorPower {
                await powerMonitor.observe()
            }
        }
    }

    private var effectiveConnector: DeviceUsbConnector {
        #if DEBUG
        model.debugUsbConnectorOverride.connector
        #else
        .current
        #endif
    }

    private func plugBodyKey(for connector: DeviceUsbConnector) -> String {
        switch connector {
        case .lightning: return "ios_connect_plug_body_lightning"
        case .usbC: return "ios_connect_plug_body_usbc"
        case .unknown: return "ios_connect_plug_body"
        }
    }

    private func cableBodyKey(for connector: DeviceUsbConnector) -> String {
        switch connector {
        case .lightning: return "ios_connect_cable_body_lightning"
        case .usbC: return "ios_connect_cable_body_usbc"
        case .unknown: return "ios_connect_cable_body"
        }
    }

    @ViewBuilder
    private func lightningPowerStatus(palette: PenPalette) -> some View {
        #if DEBUG
        let powerState = model.debugBatteryStateOverride ?? powerMonitor.powerState
        #else
        let powerState = powerMonitor.powerState
        #endif
        switch powerState {
        case .unknown:
            EmptyView()
        case .unplugged:
            powerCallout(
                "ios_connect_lightning_power_needed", icon: "bolt.slash.fill",
                foreground: palette.onSecondaryContainer, background: palette.secondaryContainer
            )
        case .connected:
            powerCallout(
                "ios_connect_lightning_power_detected", icon: "bolt.fill",
                foreground: palette.onSurface, background: palette.surfaceContainerHigh
            )
        }
    }

    private func powerCallout(_ key: String, icon: String, foreground: Color, background: Color) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon)
                .accessibilityHidden(true)
            Text(l10n.s(key))
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.footnote)
        .foregroundStyle(foreground)
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(background, in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("connect.lightningPowerStatus")
    }

    private var tabBarClearance: CGFloat {
        if #available(iOS 26.0, *) {
            return 96
        }
        return 24
    }

    private var effectiveStep: ConnectStep {
        if model.sessionState.viewedPen != nil { return .ready }
        if stepTwoExpanded || model.connectNeedsRetry || model.isScanningPen { return .allowAccess }
        return .plugIn
    }

    private func stepIndicator(activeStep: ConnectStep, palette: PenPalette) -> some View {
        HStack(spacing: 8) {
            stepChip(number: 1, label: l10n.s("pen_step_plug_in"), active: activeStep.number >= 1, palette: palette)
            stepChip(number: 2, label: l10n.s("ios_connect_step_open"), active: activeStep.number >= 2, palette: palette)
            stepChip(number: 3, label: l10n.s("pen_step_ready"), active: activeStep.number >= 3, palette: palette)
        }
        .accessibilityIdentifier("connect.stepIndicator")
    }

    private func stepChip(number: Int, label: String, active: Bool, palette: PenPalette) -> some View {
        HStack(spacing: 4) {
            Text("\(number)")
                .font(.caption2.weight(.bold))
                .frame(width: 18, height: 18)
                .background(active ? palette.primary : palette.outlineVariant, in: Circle())
                .foregroundStyle(active ? palette.onPrimary : palette.onSurfaceVariant)
            Text(label)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(active ? palette.onSurface : palette.onSurfaceVariant)
                .lineLimit(1)
                .minimumScaleFactor(0.78)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .background(active ? palette.primaryContainer.opacity(0.6) : palette.surfaceContainer, in: Capsule())
    }
}

/// Original SwiftUI illustration of the iOS Files picker showing `tiptoi` under Locations and the highlighted `Open` button.
private struct FilesPickerDiagram: View {
    let palette: PenPalette
    let l10n: L10n

    var body: some View {
        VStack(spacing: 0) {
            // Mock Files top toolbar
            HStack {
                Text(l10n.s("ios_connect_diagram_locations"))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(palette.onSurfaceVariant)
                Spacer()
                HStack(spacing: 4) {
                    Text(l10n.s("ios_connect_diagram_callout"))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(palette.secondary)
                    Image(systemName: "arrow.right")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(palette.secondary)
                    Text(l10n.s("ios_connect_diagram_open"))
                        .font(.caption.weight(.bold))
                        .foregroundStyle(palette.onPrimary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(palette.primary, in: Capsule())
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(palette.surfaceContainerHigh)

            Divider()

            // Highlighted tiptoi volume row + dimmed child folders
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Image(systemName: "externaldrive.fill.badge.checkmark")
                        .foregroundStyle(palette.primary)
                    Text("tiptoi")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.onSurface)
                    Spacer()
                    Image(systemName: "checkmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(palette.primary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(palette.primaryContainer.opacity(0.55), in: RoundedRectangle(cornerRadius: 8))

                HStack(spacing: 8) {
                    Image(systemName: "folder")
                    Text("system")
                    Spacer()
                    Text("*.gme")
                }
                .font(.caption)
                .foregroundStyle(palette.onSurfaceVariant.opacity(0.55))
                .padding(.horizontal, 10)
            }
            .padding(10)
            .background(palette.surfaceContainerLowest)
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(palette.outlineVariant, lineWidth: 1)
        )
    }
}
