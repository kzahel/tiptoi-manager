import PenLibraryCore
import SwiftUI

public struct IdentifiableBox<Value: Sendable>: Identifiable, Sendable {
    public let id: String
    public let value: Value

    public init(id: String, value: Value) {
        self.id = id
        self.value = value
    }
}

// MARK: - Pen Avatar

public struct PenAvatarView: View {
    public let size: CGFloat

    public init(size: CGFloat = 52) {
        self.size = size
    }

    public var body: some View {
        Image("FarmUsbScene")
            .resizable()
            .scaledToFill()
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
            .accessibilityHidden(true)
    }
}

// MARK: - Status Badge

public struct StatusBadge: View {
    public enum Tone {
        case primary, success, secondary, tertiary, error, neutral
    }

    @Environment(\.colorScheme) private var colorScheme
    public let text: String
    public let systemImage: String?
    public let tone: Tone

    public init(_ text: String, systemImage: String? = nil, tone: Tone = .neutral) {
        self.text = text
        self.systemImage = systemImage
        self.tone = tone
    }

    public var body: some View {
        let palette = PenPalette.forScheme(colorScheme)
        let (bg, fg): (Color, Color) = {
            switch tone {
            case .primary: return (palette.primaryContainer, palette.onPrimaryContainer)
            case .success: return (palette.successContainer, palette.onSuccessContainer)
            case .secondary: return (palette.secondaryContainer, palette.onSecondaryContainer)
            case .tertiary: return (palette.tertiaryContainer, palette.onTertiaryContainer)
            case .error: return (palette.errorContainer, palette.onErrorContainer)
            case .neutral: return (palette.surfaceContainerHigh, palette.onSurfaceVariant)
            }
        }()
        HStack(spacing: 4) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.caption2.weight(.semibold))
            }
            Text(text)
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .foregroundStyle(fg)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(bg, in: Capsule())
    }
}

// MARK: - Demo & Status Banners

public struct DemoBannerView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.l10n) private var l10n
    @Environment(\.colorScheme) private var colorScheme

    public var body: some View {
        let palette = PenPalette.forScheme(colorScheme)
        HStack(spacing: 10) {
            Image(systemName: "sparkles")
                .foregroundStyle(palette.onSecondaryContainer)
            Text(l10n.s("ui_demo_banner"))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.onSecondaryContainer)
            Spacer(minLength: 8)
            Button {
                model.setDemoMode(false)
            } label: {
                Text(l10n.s("ui_exit_demo"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.onSecondary)
            }
            .buttonStyle(.borderedProminent)
            .tint(palette.secondary)
            .controlSize(.small)
            .accessibilityIdentifier("demo.exitButton")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(palette.secondaryContainer)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("demo.banner")
    }
}

public struct StatusBannerView: View {
    @Environment(\.colorScheme) private var colorScheme
    public let message: String
    public let isError: Bool
    public let onDismiss: () -> Void

    public var body: some View {
        let palette = PenPalette.forScheme(colorScheme)
        HStack(spacing: 10) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(isError ? palette.onErrorContainer : palette.onPrimaryContainer)
            Text(message)
                .font(.footnote.weight(.medium))
                .foregroundStyle(isError ? palette.onErrorContainer : palette.onPrimaryContainer)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(isError ? palette.onErrorContainer : palette.onPrimaryContainer)
            }
            .accessibilityIdentifier("banner.dismiss")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            (isError ? palette.errorContainer : palette.primaryContainer),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
        .padding(.horizontal, 14)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("status.banner")
    }
}

// MARK: - Floating Transfer Pill & Queue Sheet

struct TransferToolbarButton: View {
    @Environment(AppModel.self) private var model
    @Environment(\.l10n) private var l10n
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let palette = PenPalette.forScheme(colorScheme)
        let failed = !model.transferSnapshot.isBusy && model.transferSnapshot.recent.first?.state == .failed
        Button {
            model.showTransferSheet = true
        } label: {
            Image(systemName: failed ? "exclamationmark.triangle" : "arrow.up.arrow.down.circle")
        }
        .tint(failed ? palette.error : palette.primary)
        .accessibilityLabel(l10n.s("label_transfers"))
        .accessibilityIdentifier("toolbar.transfers")
    }
}

public struct FloatingTransferPill: View {
    @Environment(AppModel.self) private var model
    @Environment(\.l10n) private var l10n
    @Environment(\.colorScheme) private var colorScheme

    public var body: some View {
        let snap = model.transferSnapshot
        let palette = PenPalette.forScheme(colorScheme)
        if snap.isBusy {
            Button {
                model.showTransferSheet = true
            } label: {
                HStack(spacing: 10) {
                    ProgressView()
                        .tint(palette.onPrimary)
                        .controlSize(.small)
                    VStack(alignment: .leading, spacing: 2) {
                        Text((snap.active ?? snap.queued.first).map { l10n.transferTitle($0) } ?? l10n.s("label_transfers"))
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(palette.onPrimary)
                            .lineLimit(1)
                        HStack(spacing: 6) {
                            if let active = snap.active {
                                Text(l10n.transferStage(active))
                                    .font(.caption2)
                                    .foregroundStyle(palette.onPrimary.opacity(0.9))
                                    .lineLimit(1)
                                if let pct = active.percent {
                                    Text("\(pct)%")
                                        .font(.caption2.monospacedDigit().weight(.semibold))
                                        .foregroundStyle(palette.onPrimary)
                                }
                            }
                            if !snap.queued.isEmpty {
                                Text(l10n.f("ios_transfers_waiting_count_1_d", snap.queued.count))
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(palette.onPrimary.opacity(0.95))
                            }
                        }
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.up")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(palette.onPrimary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(palette.primary, in: Capsule())
                .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
            .accessibilityIdentifier("transfer.floatingPill")
        }
    }
}

public struct TransferQueueSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.l10n) private var l10n
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss

    public var body: some View {
        let snap = model.transferSnapshot
        let palette = PenPalette.forScheme(colorScheme)
        NavigationStack {
            List {
                if let active = snap.active {
                    Section(l10n.s("ios_transfers_active")) {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(l10n.transferTitle(active))
                                        .font(.headline)
                                    Text(l10n.transferStage(active))
                                        .font(.caption)
                                        .foregroundStyle(palette.onSurfaceVariant)
                                }
                                Spacer()
                                Button(l10n.s("ios_cancel_transfer"), role: .destructive) {
                                    model.cancelTransfer(id: active.id)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .accessibilityIdentifier("transfer.cancelActive")
                            }
                            if let pct = active.percent {
                                ProgressView(value: Double(pct), total: 100)
                                    .tint(palette.primary)
                            } else {
                                ProgressView()
                                    .tint(palette.primary)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }

                if !snap.queued.isEmpty {
                    Section(l10n.s("ios_transfers_waiting")) {
                        ForEach(snap.queued, id: \.id) { item in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(l10n.transferTitle(item))
                                        .font(.subheadline.weight(.medium))
                                    Text(l10n.transferAction(item))
                                        .font(.caption)
                                        .foregroundStyle(palette.onSurfaceVariant)
                                }
                                Spacer()
                                Button(l10n.s("ios_cancel_transfer"), role: .destructive) {
                                    model.cancelTransfer(id: item.id)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .accessibilityIdentifier("transfer.cancel.\(item.id)")
                            }
                        }
                    }
                }

                Section(l10n.s("ios_transfers_recent")) {
                    if snap.recent.isEmpty {
                        Text(l10n.s("ios_transfers_empty"))
                            .foregroundStyle(palette.onSurfaceVariant)
                    } else {
                        ForEach(snap.recent, id: \.id) { item in
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: iconForState(item.state))
                                    .foregroundStyle(colorForState(item.state, palette: palette))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(l10n.transferTitle(item))
                                        .font(.subheadline.weight(.medium))
                                    Text(l10n.transferRecentSubtitle(item))
                                        .font(.caption)
                                        .foregroundStyle(palette.onSurfaceVariant)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle(l10n.s("label_transfers"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(l10n.s("ios_done")) { dismiss() }
                        .accessibilityIdentifier("transfer.sheet.done")
                }
            }
        }
    }

    private func iconForState(_ state: TransferState) -> String {
        switch state {
        case .completed: return "checkmark.circle.fill"
        case .canceled: return "xmark.circle.fill"
        case .failed: return "exclamationmark.triangle.fill"
        case .queued, .running: return "clock.fill"
        }
    }

    private func colorForState(_ state: TransferState, palette: PenPalette) -> Color {
        switch state {
        case .completed: return palette.success
        case .canceled: return palette.onSurfaceVariant
        case .failed: return palette.error
        case .queued, .running: return palette.primary
        }
    }
}

// MARK: - Rename Pen Sheet

public struct RenamePenSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.l10n) private var l10n
    @Environment(\.dismiss) private var dismiss

    public let profile: PenProfile
    @State private var nameText: String
    @State private var errorText: String?

    public init(profile: PenProfile, currentDisplayName: String) {
        self.profile = profile
        self._nameText = State(initialValue: currentDisplayName)
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(l10n.s("ios_rename_placeholder"), text: $nameText)
                        .textInputAutocapitalization(.words)
                        .accessibilityIdentifier("pen.rename.field")
                    if let errorText {
                        Text(errorText)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle(l10n.s("pen_rename"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(l10n.s("ios_cancel_transfer")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(l10n.s("ios_save")) {
                        if let err = model.renamePen(profileId: profile.id, newName: nameText) {
                            errorText = err
                        } else {
                            dismiss()
                        }
                    }
                    .disabled(nameText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("pen.rename.save")
                }
            }
        }
        .presentationDetents([.height(240)])
    }
}

// MARK: - Pen Switcher Sheet

public struct PenSwitcherSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.l10n) private var l10n
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss

    public var body: some View {
        let palette = PenPalette.forScheme(colorScheme)
        NavigationStack {
            List {
                ForEach(model.sessionState.knownProfiles, id: \.id) { profile in
                    let isSelected = profile.id == model.sessionState.selectedProfileId
                    let isConnected = model.sessionState.displayConnection?.identity.key == profile.identity.key
                    let summary = summarizePenStorage(
                        freeBytes: isConnected ? (model.sessionState.displayConnection?.free ?? profile.free) : profile.free,
                        audioBytes: profile.bytes,
                        totalBytes: isConnected ? (model.sessionState.displayConnection?.total ?? profile.totalBytes) : profile.totalBytes
                    )
                    Button {
                        model.selectProfile(id: profile.id)
                        dismiss()
                    } label: {
                        HStack(spacing: 12) {
                            PenAvatarView(size: 40)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(model.displayName(for: profile))
                                    .font(.headline)
                                    .foregroundStyle(palette.onSurface)
                                HStack(spacing: 6) {
                                    Text(isConnected ? l10n.s("pen_connected") : l10n.f("pen_last_seen_1_s", l10n.formatDate(profile.lastSeen)))
                                        .font(.caption)
                                        .foregroundStyle(isConnected ? palette.success : palette.onSurfaceVariant)
                                    if let pct = summary.percentFree {
                                        Text("· " + l10n.f("pen_percent_free_1_d", pct))
                                            .font(.caption)
                                            .foregroundStyle(palette.onSurfaceVariant)
                                    }
                                }
                            }
                            Spacer()
                            if isSelected {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(palette.primary)
                            }
                        }
                    }
                    .accessibilityIdentifier("penSwitcher.row.\(profile.id)")
                }
            }
            .navigationTitle(l10n.s("pen_switch_pen"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(l10n.s("ios_done")) { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - Destructive Confirm Sheet

public struct DestructiveConfirmSheet: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss

    public let title: String
    public let message: String
    public let confirmLabel: String
    public let confirmIdentifier: String
    public let onConfirm: () -> Void

    public init(
        title: String,
        message: String,
        confirmLabel: String,
        confirmIdentifier: String = "confirm.destructive",
        onConfirm: @escaping () -> Void
    ) {
        self.title = title
        self.message = message
        self.confirmLabel = confirmLabel
        self.confirmIdentifier = confirmIdentifier
        self.onConfirm = onConfirm
    }

    public var body: some View {
        let palette = PenPalette.forScheme(colorScheme)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.title2)
                        .foregroundStyle(palette.error)
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(palette.onSurface)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(palette.onSurfaceVariant)
                    .fixedSize(horizontal: false, vertical: true)
                VStack(spacing: 10) {
                    Button(role: .destructive) {
                        dismiss()
                        onConfirm()
                    } label: {
                        Text(confirmLabel)
                            .frame(maxWidth: .infinity)
                            .fontWeight(.semibold)
                            .foregroundStyle(palette.onError)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(palette.error)
                    .controlSize(.large)
                    .accessibilityIdentifier(confirmIdentifier)

                    Button {
                        dismiss()
                    } label: {
                        Text(l10n.s("ios_cancel_transfer"))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .accessibilityIdentifier("confirm.cancel")
                }
            }
            .padding(20)
        }
        .scrollBounceBehavior(.basedOnSize)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}
