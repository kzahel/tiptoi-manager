import PenLibraryCore
import SwiftUI
import UniformTypeIdentifiers

public struct MoreView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.l10n) private var l10n
    @Environment(\.colorScheme) private var colorScheme

    @State private var confirmForgetProfile: IdentifiableBox<PenProfile>?

    public init() {}

    public var body: some View {
        let palette = PenPalette.forScheme(colorScheme)
        let state = model.sessionState
        let profile = state.viewedProfile
        let busy = model.transferSnapshot.isBusy

        Form {
            // Automatic loading (per viewed pen)
            Section {
                if let profile {
                    Text(l10n.f("more_auto_for_1_s", model.displayName(for: profile)))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.onSurfaceVariant)

                    Toggle(l10n.s("more_auto_tapped"), isOn: Binding(
                        get: { profile.autoInstallTapped },
                        set: { model.setAutoInstallTapped(profileId: profile.id, enabled: $0) }
                    ))
                    .tint(palette.primary)
                    .disabled(busy)
                    .accessibilityIdentifier("more.autoTappedToggle")

                    Toggle(l10n.s("more_auto_queued"), isOn: Binding(
                        get: { profile.autoInstallQueued },
                        set: { model.setAutoInstallQueued(profileId: profile.id, enabled: $0) }
                    ))
                    .tint(palette.primary)
                    .disabled(busy)
                    .accessibilityIdentifier("more.autoQueuedToggle")

                    Text(l10n.s("more_auto_explainer"))
                        .font(.caption)
                        .foregroundStyle(palette.onSurfaceVariant)
                } else {
                    Text(l10n.s("more_auto_no_pen"))
                        .font(.subheadline)
                        .foregroundStyle(palette.onSurfaceVariant)
                }
            } header: {
                Text(l10n.s("more_section_auto"))
            }

            // Catalog & Language & Appearance
            Section {
                Button {
                    model.showCatalogLanguagesSheet = true
                } label: {
                    HStack {
                        Text(l10n.s("lib_catalog_languages"))
                            .foregroundStyle(palette.onSurface)
                        Spacer()
                        Text(
                            CatalogLanguage.allCases
                                .filter { model.catalogLanguages.contains($0) }
                                .map { l10n.catalogLanguageName($0) }
                                .joined(separator: ", ")
                        )
                        .foregroundStyle(palette.onSurfaceVariant)
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(palette.onSurfaceVariant)
                    }
                }
                .accessibilityIdentifier("more.catalogLanguagesRow")

                Button {
                    model.showAppLanguageSheet = true
                } label: {
                    HStack {
                        Text(l10n.s("ios_more_app_language"))
                            .foregroundStyle(palette.onSurface)
                        Spacer()
                        Text(model.appLanguage.displayName(using: l10n))
                            .foregroundStyle(palette.onSurfaceVariant)
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(palette.onSurfaceVariant)
                    }
                }
                .accessibilityIdentifier("more.appLanguageRow")

                Toggle(isOn: Binding(
                    get: { model.phoneState.adaptForeignLanguageAudio },
                    set: { model.setAdaptForeignLanguageAudio($0) }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(l10n.s("ios_more_adapt_language"))
                        Text(l10n.s("ios_more_adapt_language_note"))
                            .font(.caption)
                            .foregroundStyle(palette.onSurfaceVariant)
                    }
                }
                .tint(palette.primary)
                .disabled(state.demoMode)
                .accessibilityIdentifier("more.adaptForeignLanguageAudio")

                VStack(alignment: .leading, spacing: 8) {
                    Text(l10n.s("more_appearance"))
                        .font(.subheadline)
                    Picker(l10n.s("more_appearance"), selection: Binding(
                        get: { model.themePreference },
                        set: { model.setThemePreference($0) }
                    )) {
                        Text(l10n.s("more_theme_system")).tag(ThemePreference.system)
                        Text(l10n.s("more_theme_light")).tag(ThemePreference.light)
                        Text(l10n.s("more_theme_dark")).tag(ThemePreference.dark)
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("more.themePicker")
                }
                .padding(.vertical, 4)
            } header: {
                Text(l10n.s("more_section_catalog"))
            }

            // Phone storage & backups
            Section {
                NavigationLink(value: MoreRoute.phoneStorage) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(l10n.s("ios_more_manage_storage"))
                            .foregroundStyle(palette.onSurface)
                        Text(l10n.f(
                            "more_usage_1_s_2_s",
                            l10n.formatBytes(model.phoneState.audioUsage.downloads),
                            l10n.formatBytes(model.phoneState.audioUsage.backups)
                        ))
                        .font(.caption)
                        .foregroundStyle(palette.onSurfaceVariant)
                    }
                }
                .accessibilityIdentifier("more.phoneStorageRow")
            } header: {
                Text(l10n.s("more_section_storage"))
            }

            // Tools & support
            Section {
                Button {
                    model.beginLocalGmeImport()
                } label: {
                    HStack {
                        Label(l10n.s("more_custom_gme"), systemImage: "doc.badge.plus")
                        Spacer()
                        if model.isInspectingLocalGme {
                            ProgressView()
                                .controlSize(.small)
                        }
                    }
                }
                .disabled(busy || model.isInspectingLocalGme || model.isSavingLocalGmeOffline)
                .accessibilityIdentifier("more.customGmeButton")

                if let profile, !state.demoMode {
                    let isConnected = state.pen?.identity.key == profile.identity.key
                    VStack(alignment: .leading, spacing: 4) {
                        Button(role: .destructive) {
                            confirmForgetProfile = IdentifiableBox(id: profile.id, value: profile)
                        } label: {
                            Label(l10n.s("more_forget_pen"), systemImage: "trash")
                        }
                        .disabled(isConnected || busy)
                        .accessibilityIdentifier("more.forgetPenButton")

                        Text(isConnected ? l10n.s("more_forget_needs_disconnect") : l10n.s("more_forget_note"))
                            .font(.caption)
                            .foregroundStyle(palette.onSurfaceVariant)
                    }
                }

                Toggle(isOn: Binding(
                    get: { state.demoMode },
                    set: { _ = model.setDemoMode($0) }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(l10n.s("more_demo_mode"))
                        Text(l10n.s("more_demo_note"))
                            .font(.caption)
                            .foregroundStyle(palette.onSurfaceVariant)
                    }
                }
                .disabled(!state.demoMode && model.hasActiveRealOperations)
                .tint(palette.primary)
                .accessibilityIdentifier("more.demoToggle")

                NavigationLink(value: MoreRoute.helpAbout) {
                    Label(l10n.s("label_help_about"), systemImage: "questionmark.circle")
                }
                .accessibilityIdentifier("more.helpAboutRow")
            } header: {
                Text(l10n.s("more_section_tools"))
            }

            #if DEBUG
            Section("Debug") {
                NavigationLink(value: MoreRoute.debugDiagnostics) {
                    Label("Diagnostics & Synthetic Pen", systemImage: "wrench.and.screwdriver")
                }
                .accessibilityIdentifier("more.debugDiagnosticsRow")
            }
            #endif
        }
        .scrollContentBackground(.hidden)
        .background(palette.background)
        .navigationTitle(l10n.s("app_tab_more"))
        .toolbar {
            if model.transferSnapshot.isBusy || !model.transferSnapshot.recent.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    TransferToolbarButton()
                }
            }
        }
        .sheet(isPresented: Binding(
            get: { model.showAppLanguageSheet },
            set: { model.showAppLanguageSheet = $0 }
        )) {
            AppLanguageSheet()
        }
        .sheet(item: $confirmForgetProfile) { box in
            let profile = box.value
            DestructiveConfirmSheet(
                title: l10n.f("ios_forget_pen_confirm_title_1_s", model.displayName(for: profile)),
                message: l10n.s("more_forget_note"),
                confirmLabel: l10n.s("more_forget_pen"),
                confirmIdentifier: "more.confirmForgetPen"
            ) {
                model.forgetPen(profileId: profile.id)
            }
        }
        .fileImporter(
            isPresented: Binding(
                get: { model.showLocalGmeImporter },
                set: { model.showLocalGmeImporter = $0 }
            ),
            allowedContentTypes: [.data],
            allowsMultipleSelection: false,
            onCompletion: { result in
                model.handleLocalGmePickerResult(result)
            },
            onCancellation: {
                model.cancelLocalGmePicker()
            }
        )
        .sheet(item: Binding(
            get: { model.inspectedLocalGme },
            set: { if $0 == nil { model.dismissInspectedLocalGme() } }
        )) { inspected in
            LocalGmeImportSheet(inspected: inspected)
        }
    }
}

// MARK: - App Language Sheet (Live switch without restart)

private struct AppLanguageSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.l10n) private var l10n
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(l10n.s("more_language_sheet_body"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Section {
                    ForEach(AppLanguage.allCases) { lang in
                        Button {
                            model.appLanguage = lang
                            dismiss()
                        } label: {
                            HStack {
                                Text(lang.displayName(using: l10n))
                                    .foregroundStyle(.primary)
                                Spacer()
                                if model.appLanguage == lang {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(.tint)
                                }
                            }
                        }
                        .accessibilityIdentifier("appLanguage.option.\(lang.rawValue)")
                    }
                }
            }
            .navigationTitle(l10n.s("ios_more_app_language"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(l10n.s("ios_done")) { dismiss() }
                }
            }
        }
        .presentationDetents([.fraction(0.72), .large])
    }
}

// MARK: - Custom .gme Import Sheet

private struct LocalGmeImportSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.l10n) private var l10n
    @Environment(\.colorScheme) private var colorScheme

    let inspected: InspectedLocalGme

    var body: some View {
        let palette = PenPalette.forScheme(colorScheme)
        let verdict = model.verdictForLocalGme(inspected)

        NavigationStack {
            List {
                Section {
                    row(l10n.s("more_local_destination"), inspected.filename)
                    if let gme = inspected.gme {
                        row(l10n.s("lib_audio_id"), "\(gme.id)")
                        row(l10n.s("more_local_size"), l10n.formatBytes(gme.size))
                        row(l10n.s("ios_file_sha256"), String(gme.sha256.prefix(16)) + "…")
                    }
                }

                Section {
                    switch verdict {
                    case .readyToInstall:
                        Label(l10n.s("more_local_not_overwrite_ok"), systemImage: "checkmark.shield.fill")
                            .foregroundStyle(palette.success)
                        Text(l10n.s("more_local_verify_note"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    case .penOfflineCanSaveCopy:
                        Text(l10n.s("more_custom_gme_needs_pen"))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    case .demoReadOnly:
                        Text(l10n.s("ui_demo_readonly"))
                            .foregroundStyle(palette.secondary)
                    case .invalidFile(let msg):
                        Text(msg)
                            .foregroundStyle(palette.error)
                    case .badFilename:
                        Text(l10n.s("more_local_bad_name"))
                            .foregroundStyle(palette.error)
                    case .unsupportedProductId:
                        Text(l10n.s("error_unsupported_custom_product_id"))
                            .foregroundStyle(palette.error)
                    case .duplicateProductId(let id, let existing):
                        Text(l10n.f("error_custom_product_in_use", id, existing))
                            .foregroundStyle(palette.error)
                    case .filenameAlreadyOnPen:
                        Text(l10n.s("more_local_exists"))
                            .foregroundStyle(palette.error)
                    case .insufficientSpace:
                        Text(l10n.s("more_local_no_space"))
                            .foregroundStyle(palette.error)
                    case .penChanged:
                        Text(l10n.s("error_the_selected_pen_changed_review_the_destination_again"))
                            .foregroundStyle(palette.error)
                    }

                    if let saveError = model.localGmeOfflineError {
                        Text(saveError)
                            .font(.footnote)
                            .foregroundStyle(palette.error)
                            .accessibilityIdentifier("localGme.offlineError")
                    }
                }

                Section {
                    if model.isSavingLocalGmeOffline {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text(l10n.s("msg_saving_phone_backup"))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .center)
                    } else if model.localGmeOfflineError != nil {
                        Button {
                            model.dismissInspectedLocalGme()
                            model.beginLocalGmeImport()
                        } label: {
                            Text(l10n.s("ios_local_gme_choose"))
                                .fontWeight(.semibold)
                                .foregroundStyle(palette.onPrimary)
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(palette.primary)
                        .accessibilityIdentifier("localGme.retryPickButton")
                    } else if verdict == .readyToInstall {
                        Button {
                            _ = model.installInspectedLocalGme(inspected)
                        } label: {
                            Text(l10n.s("ui_install_gme"))
                                .fontWeight(.semibold)
                                .foregroundStyle(palette.onPrimary)
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(palette.primary)
                        .accessibilityIdentifier("localGme.installButton")
                    } else if verdict == .penOfflineCanSaveCopy {
                        Button {
                            model.saveInspectedLocalGmeOffline(inspected)
                        } label: {
                            Text(l10n.s("ios_local_gme_import_offline"))
                                .fontWeight(.semibold)
                                .foregroundStyle(palette.onPrimary)
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(palette.primary)
                        .accessibilityIdentifier("localGme.saveOfflineButton")
                    }
                }
            }
            .navigationTitle(l10n.s("more_local_title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(l10n.s("ios_cancel_transfer")) {
                        model.dismissInspectedLocalGme()
                    }
                    .disabled(model.isSavingLocalGmeOffline)
                }
            }
        }
        .interactiveDismissDisabled(model.isSavingLocalGmeOffline)
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(value).multilineTextAlignment(.trailing)
        }
        .font(.subheadline)
    }
}

#if DEBUG
public struct DebugDiagnosticsView: View {
    @Environment(AppModel.self) private var model
    @State private var stagingScanResult: (scan: StagingScan, count: Int?)?

    private struct StagingScan: Equatable {
        let connectionId: String
        let connectionEpoch: UInt64
        let isBusy: Bool
    }

    public init() {}

    public var body: some View {
        @Bindable var bindable = model
        let volumeFS = model.sessionState.pen.flatMap {
            model.posixVolume.volumeFilesystemSummary(treeId: $0.treeId)
        }
        let diag = model.posixVolume.readBackDiagnostics
        let stats = model.usageStats.snapshot
        let scan = StagingScan(
            connectionId: model.sessionState.connectionId,
            connectionEpoch: model.sessionState.connectionEpoch,
            isBusy: model.transferSnapshot.isBusy || model.isScanningPen || model.hasActiveRealOperations
        )
        let orphanedStagingFileCount = stagingScanResult.flatMap { $0.scan == scan ? $0.count : nil }
        List {
            Section("Connection Wizard") {
                Picker("USB connector", selection: $bindable.debugUsbConnectorOverride) {
                    Text("Automatic").tag(DebugUsbConnectorOverride.automatic)
                    Text("Lightning").tag(DebugUsbConnectorOverride.lightning)
                    Text("USB-C").tag(DebugUsbConnectorOverride.usbC)
                    Text("Unknown").tag(DebugUsbConnectorOverride.unknown)
                }
            }

            Section("Synthetic POSIX Pen (All Safety Invariants Active)") {
                Button("Mount Synthetic Pen") {
                    Task { await model.mountSyntheticDebugPen() }
                }
                .accessibilityIdentifier("debug.mountSyntheticPen")

                Button("Unmount Synthetic Pen", role: .destructive) {
                    model.unmountSyntheticDebugPen()
                }
                .accessibilityIdentifier("debug.unmountSyntheticPen")
            }

            .disabled(model.isScanningPen || model.isCleaningOrphanedStagingFiles)

            Section("POSIX Write, F_NOCACHE & Rename Diagnostics") {
                LabeledContent("Volume FS", value: volumeFS ?? "unavailable")
                LabeledContent("Write refreshed inode", value: diag.lastWriteUpdatedInode.map(String.init) ?? "n/a")
                LabeledContent("F_NOCACHE attempts", value: "\(diag.noCacheAttempts)")
                LabeledContent("F_NOCACHE successes", value: "\(diag.noCacheSuccesses)")
                LabeledContent("Last used F_NOCACHE", value: diag.lastReadUsedNoCache.map(String.init) ?? "n/a")
                LabeledContent("Last F_NOCACHE errno", value: diag.lastNoCacheErrno.map(String.init) ?? "none")
                LabeledContent("Last POSIX error", value: diag.lastError ?? "none")
                LabeledContent("Exclusive finalization used", value: diag.renameUsedExclusivePrimitive.map(String.init) ?? "n/a")
                LabeledContent("linkat fallback used", value: diag.lastRenameUsedLinkAt.map(String.init) ?? "n/a")
                LabeledContent("Coordinated fallback used", value: diag.lastRenameFallbackUsedCoordinator.map(String.init) ?? "n/a")
            }

            Section("Orphaned staging files") {
                LabeledContent("Matching files", value: orphanedStagingFileCount.map(String.init) ?? "unavailable")
                Button("Clean orphaned .tiptoi-manager-*.part files", role: .destructive) {
                    model.cleanDebugOrphanedStagingFiles(
                        connectionId: scan.connectionId,
                        connectionEpoch: scan.connectionEpoch
                    )
                }
                .disabled(scan.isBusy || (orphanedStagingFileCount ?? 0) == 0)
            }

            Section("Recent Transfers") {
                if model.transferSnapshot.recent.isEmpty {
                    Text("No recent transfers in this session")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(model.transferSnapshot.recent.prefix(5)), id: \.id) { item in
                        VStack(alignment: .leading, spacing: 3) {
                            Text("\(item.action) · \(item.filename) · \(item.state.rawValue)")
                                .font(.caption.weight(.semibold))
                            Text("Stage: \(item.stage)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            if let err = item.error {
                                Text("Error: \(err)")
                                    .font(.caption2)
                                    .foregroundStyle(.red)
                                    .textSelection(.enabled)
                            }
                        }
                    }
                }
            }

            Section("Local On-Device Stats") {
                LabeledContent("Launches", value: "\(stats.launchCount)")
                LabeledContent("Pen connections", value: "\(stats.penConnectionCount)")
                LabeledContent("Installs OK", value: "\(stats.installSuccessCount)")
                LabeledContent("Removals OK", value: "\(stats.removeSuccessCount)")
                LabeledContent("Saved bookmarks", value: "\(model.bookmarks.all.count)")
            }
        }
        .task(id: scan) {
            stagingScanResult = nil
            guard !scan.isBusy else { return }
            let count = await model.debugOrphanedStagingFileCount()
            guard !Task.isCancelled else { return }
            stagingScanResult = (scan, count)
        }
        .navigationTitle("Debug Diagnostics")
        .navigationBarTitleDisplayMode(.inline)
    }
}
#endif
