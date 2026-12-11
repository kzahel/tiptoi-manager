import PenLibraryCore
import PhotosUI
import SwiftUI

public struct TitleDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.l10n) private var l10n
    @Environment(\.colorScheme) private var colorScheme

    public let route: TitleRoute

    @State private var selectedEditionArticle: String?
    @State private var showEditionsSheet = false
    @State private var showCoverPhotoSheet = false
    @State private var showFileDetailsSheet = false
    @State private var showPhoneCopiesSheet = false
    @State private var showRemoveConfirmSheet = false

    public init(route: TitleRoute) {
        self.route = route
    }

    public var body: some View {
        let palette = PenPalette.forScheme(colorScheme)
        let state = model.sessionState
        let profile = state.viewedProfile
        let livePen = state.viewedPen
        let entry = model.library.catalogEntry(filename: route.filename, id: route.audioId)
        let canonicalFilename = entry?.filename ?? route.filename
        let resolvedAudioId = route.audioId ?? entry?.id
        let editions = model.displayBooks(filename: canonicalFilename, audioId: resolvedAudioId)
        let selectedBook: BookInfo? = {
            if let article = selectedEditionArticle,
               let picked = editions.first(where: { $0.article == article }) {
                return picked
            }
            return model.displayBook(filename: canonicalFilename, audioId: resolvedAudioId) ?? editions.first
        }()
        let coverBook = selectedBook ?? model.displayCoverBook(filename: canonicalFilename, audioId: resolvedAudioId)
        let title = selectedBook?.title ?? model.displayTitle(filename: canonicalFilename, audioId: resolvedAudioId, entry: entry)
        let kind = classifyProductKind(book: selectedBook ?? coverBook, filename: canonicalFilename, audioId: resolvedAudioId, inCatalog: entry != nil)

        let penFiles = livePen?.files.map { $0.toSavedPenFile() } ?? profile?.files ?? []
        let matchedPenFile = penFiles.first { file in
            if let entry {
                return file.id == entry.id && entry.matchesFile(name: file.name, audioId: file.id)
            }
            return file.name.lowercased() == route.filename.lowercased() && (resolvedAudioId == nil || file.id == resolvedAudioId)
        }
        let livePenFile = livePen?.files.first { file in
            guard let matchedPenFile else { return false }
            return file.name == matchedPenFile.name && file.id == matchedPenFile.id
        }
        let backup = model.phone.backup(filename: canonicalFilename, entry: entry, profile: profile, demoMode: state.demoMode)
        let isDownloaded = entry.map { model.phone.isCached($0, demoMode: state.demoMode) } ?? false
        let isQueued: Bool = {
            guard let profile, let entry, matchedPenFile == nil else { return false }
            return model.session.targets(for: profile).contains { sameSelection($0, entry) }
        }()
        let activeXfer = model.activeTransfer(filename: canonicalFilename, audioId: resolvedAudioId)
        let fileSize = entry?.size ?? matchedPenFile?.size ?? backup?.size ?? 0
        let removable = BookActions.removable(filename: canonicalFilename, id: resolvedAudioId)
        let hasCoverOverride = !state.demoMode && model.library.coverOverrides.hasOverride(for: canonicalFilename)
        let showMultiPen = MultiPenDisclosure.showMultiPenControls(knownPenCount: state.knownProfiles.count)

        let primaryAction = resolvePrimaryTitleAction(
            installedOnPen: matchedPenFile != nil,
            queuedForPen: isQueued,
            isTransferring: activeXfer != nil,
            penConnected: livePen != nil,
            hasOfflineBackup: backup != nil
        )

        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // Hero Cover & Title Header
                HStack(alignment: .top, spacing: 16) {
                    BookCoverView(
                        filename: canonicalFilename,
                        title: title,
                        productKind: kind,
                        coverBook: coverBook,
                        cornerRadius: 14
                    )
                    .frame(width: 116, height: 148)

                    VStack(alignment: .leading, spacing: 6) {
                        Text(title)
                            .font(.title3.weight(.bold))
                            .foregroundStyle(palette.onSurface)
                            .accessibilityIdentifier("titleDetail.title")

                        if let series = selectedBook?.series, !series.isEmpty {
                            Text(series)
                                .font(.subheadline)
                                .foregroundStyle(palette.primary)
                        }

                        HStack(spacing: 6) {
                            StatusBadge(l10n.productKindLabel(kind), tone: .neutral)
                            if let from = selectedBook?.ageFrom {
                                let ageText = selectedBook?.ageTo.map { "\(from)–\($0)" } ?? "\(from)+"
                                StatusBadge(ageText, tone: .tertiary)
                            }
                        }

                        if fileSize > 0 {
                            Text(l10n.formatBytes(fileSize))
                                .font(.caption)
                                .foregroundStyle(palette.onSurfaceVariant)
                        }

                        if editions.count > 1 {
                            Button {
                                showEditionsSheet = true
                            } label: {
                                Label(l10n.plural("lib_editions", editions.count), systemImage: "chevron.down")
                                    .font(.caption.weight(.semibold))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .accessibilityIdentifier("titleDetail.editionsButton")
                        }

                        if !state.demoMode {
                            Button {
                                showCoverPhotoSheet = true
                            } label: {
                                Label(
                                    hasCoverOverride ? l10n.s("lib_change_local_photo") : l10n.s("lib_add_local_photo"),
                                    systemImage: "photo"
                                )
                                .font(.caption.weight(.medium))
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(palette.primary)
                            .padding(.top, 2)
                            .accessibilityIdentifier("titleDetail.coverPhotoButton")
                        }
                    }
                }

                // Primary Action Card (inline progress, install, queue, restore, or remove)
                primaryActionSection(
                    action: primaryAction,
                    activeTransfer: activeXfer,
                    entry: entry,
                    livePen: livePen,
                    livePenFile: livePenFile,
                    backup: backup,
                    isDownloaded: isDownloaded,
                    removable: removable,
                    fileSize: fileSize,
                    palette: palette
                )

                // Progressive Multi-Pen checkboxes (ONLY with 2+ known pens and catalog entry)
                if showMultiPen, let entry {
                    multiPenSection(entry: entry, state: state, palette: palette)
                }

                // Description
                if let book = selectedBook, !book.description.isEmpty || !book.shortDescription.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(l10n.s("lib_about"))
                            .font(.headline)
                            .foregroundStyle(palette.onSurface)
                        Text(book.description.isEmpty ? book.shortDescription : book.description)
                            .font(.subheadline)
                            .foregroundStyle(palette.onSurfaceVariant)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(palette.surfaceContainerLow, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                } else if editions.count > 1 {
                    Text(l10n.s("lib_edition_not_chosen"))
                        .font(.footnote)
                        .foregroundStyle(palette.onSurfaceVariant)
                }

                // Secondary detail sheets: File details & Phone copies
                HStack(spacing: 10) {
                    Button {
                        showFileDetailsSheet = true
                    } label: {
                        Label(l10n.s("ios_file_details"), systemImage: "doc.text.magnifyingglass")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("titleDetail.fileDetailsButton")

                    Button {
                        showPhoneCopiesSheet = true
                    } label: {
                        Label(l10n.s("ios_phone_copies"), systemImage: "iphone")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("titleDetail.phoneCopiesButton")
                }
            }
            .padding(16)
            .padding(.bottom, model.transferSnapshot.isBusy ? 72 : 20)
        }
        .background(palette.background)
        .navigationTitle(l10n.s("label_book_details"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            model.fetchPublisherDetailsIfNeeded(for: editions)
        }
        .sheet(isPresented: $showEditionsSheet) {
            EditionSwitcherSheet(
                editions: editions,
                selectedArticle: selectedBook?.article,
                onSelect: { selectedEditionArticle = $0 }
            )
        }
        .sheet(isPresented: $showCoverPhotoSheet) {
            CoverPhotoSheet(
                filename: canonicalFilename,
                hasOverride: hasCoverOverride
            )
        }
        .sheet(isPresented: $showFileDetailsSheet) {
            FileDetailsSheet(
                filename: canonicalFilename,
                audioId: resolvedAudioId,
                entry: entry,
                productKind: kind,
                editions: editions,
                penFile: matchedPenFile,
                backup: backup
            )
        }
        .sheet(isPresented: $showPhoneCopiesSheet) {
            PhoneCopiesSheet(
                filename: canonicalFilename,
                title: title,
                entry: entry,
                backup: backup,
                isDownloaded: isDownloaded
            )
        }
        .sheet(isPresented: $showRemoveConfirmSheet) {
            let penName = model.displayName(for: profile)
            DestructiveConfirmSheet(
                title: l10n.f("ios_remove_from_pen_title_1_s", penName),
                message: l10n.f("pen_remove_body_1_s_2_s_3_s", title, l10n.formatBytes(fileSize), ""),
                confirmLabel: l10n.s("ios_remove_button"),
                confirmIdentifier: "titleDetail.confirmRemove"
            ) {
                if let livePenFile {
                    model.removeFromPen(file: livePenFile)
                } else if state.demoMode {
                    model.showDemoReadOnlyNotice()
                }
            }
        }
    }

    // MARK: - Primary Action Section

    @ViewBuilder
    private func primaryActionSection(
        action: PrimaryTitleAction,
        activeTransfer: (item: TransferItem, queuePosition: Int?)?,
        entry: CatalogEntry?,
        livePen: PenVolumeSnapshot?,
        livePenFile: PenVolumeFile?,
        backup: RemovalBackup?,
        isDownloaded: Bool,
        removable: Bool,
        fileSize: Int64,
        palette: PenPalette
    ) -> some View {
        let penName = model.displayName(for: model.sessionState.viewedProfile)

        VStack(alignment: .leading, spacing: 10) {
            switch action {
            case .transferring:
                if let activeTransfer {
                    let item = activeTransfer.item
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(l10n.f("lib_installing_on_1_s", penName))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.onPrimaryContainer)
                            if let pos = activeTransfer.queuePosition {
                                Text(pos == 1 ? l10n.s("lib_waiting_next") : l10n.f("lib_waiting_position_1_d", pos))
                                    .font(.caption)
                                    .foregroundStyle(palette.onPrimaryContainer.opacity(0.85))
                            } else {
                                Text(item.stage)
                                    .font(.caption)
                                    .foregroundStyle(palette.onPrimaryContainer.opacity(0.85))
                            }
                        }
                        Spacer()
                        Button(l10n.s("ios_cancel_transfer"), role: .destructive) {
                            model.cancelTransfer(id: item.id)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .accessibilityIdentifier("titleDetail.cancelTransfer")
                    }
                    if let pct = item.percent {
                        ProgressView(value: Double(pct), total: 100)
                            .tint(palette.primary)
                    } else {
                        ProgressView()
                            .tint(palette.primary)
                    }
                }

            case .installed:
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(palette.success)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(l10n.f("lib_installed_on_1_s", penName))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.onSurface)
                        Text(livePen != nil ? l10n.s("lib_installed_detail") : l10n.f("lib_installed_offline_1_s", penName))
                            .font(.caption)
                            .foregroundStyle(palette.onSurfaceVariant)
                    }
                    Spacer()
                }
                if !removable {
                    Text(l10n.s("lib_shared_support"))
                        .font(.caption)
                        .foregroundStyle(palette.onSurfaceVariant)
                } else {
                    Button(l10n.s("lib_remove_ellipsis"), role: .destructive) {
                        showRemoveConfirmSheet = true
                    }
                    .buttonStyle(.bordered)
                    .disabled(livePenFile == nil && !model.sessionState.demoMode)
                    .accessibilityIdentifier("titleDetail.removeButton")
                }

            case .restoreOffline:
                if let backup {
                    Button {
                        model.restoreBackup(backup)
                    } label: {
                        Label(l10n.s("lib_restore_offline"), systemImage: "arrow.counterclockwise.circle.fill")
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(palette.primary)
                    .controlSize(.large)
                    .accessibilityIdentifier("titleDetail.restoreOfflineButton")

                    Text(l10n.s("lib_restore_offline_body"))
                        .font(.caption)
                        .foregroundStyle(palette.onSurfaceVariant)
                }

            case .installNow:
                if let entry {
                    let fits = hasInstallSpace(free: livePen?.free, size: entry.size)
                    Button {
                        model.putOnPen(entry: entry)
                    } label: {
                        Label(l10n.f("lib_put_on_pen_1_s", l10n.formatBytes(entry.size)), systemImage: "arrow.down.to.line")
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(palette.primary)
                    .controlSize(.large)
                    .accessibilityIdentifier("titleDetail.putOnPenButton")

                    if isDownloaded {
                        Text(l10n.s("lib_retention_cached"))
                            .font(.caption)
                            .foregroundStyle(palette.onSurfaceVariant)
                    } else if model.phoneState.audioRetention == .transferOnly {
                        Text(l10n.s("lib_retention_transfer_only"))
                            .font(.caption)
                            .foregroundStyle(palette.onSurfaceVariant)
                    } else {
                        Text(l10n.s("lib_retention_keep"))
                            .font(.caption)
                            .foregroundStyle(palette.onSurfaceVariant)
                    }

                    if !fits {
                        Text(l10n.f("lib_not_enough_space_on_1_s", penName))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.error)
                    }
                } else {
                    Text(l10n.s("lib_not_in_catalog"))
                        .font(.footnote)
                        .foregroundStyle(palette.onSurfaceVariant)
                }

            case .queueForPen:
                if let entry {
                    Text(l10n.s("lib_unplugged_title"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.onSurface)
                    Text(model.sessionState.viewedProfile != nil ? l10n.f("lib_unplugged_body_1_s", penName) : l10n.s("lib_no_pen_body"))
                        .font(.caption)
                        .foregroundStyle(palette.onSurfaceVariant)
                    Button {
                        model.toggleQueueForViewedPen(entry: entry, forceSelect: true)
                    } label: {
                        Label(l10n.s("lib_queue_for_next_connect"), systemImage: "clock.badge.plus")
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(palette.primary)
                    .controlSize(.large)
                    .disabled(model.sessionState.viewedProfile == nil)
                    .accessibilityIdentifier("titleDetail.queueButton")
                } else {
                    Text(l10n.s("lib_not_in_catalog"))
                        .font(.footnote)
                        .foregroundStyle(palette.onSurfaceVariant)
                }

            case .queuedForPen:
                if let entry {
                    Text(l10n.f("lib_queued_for_1_s", penName))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.onSecondaryContainer)
                    Text(l10n.f("lib_queued_body_1_s", penName))
                        .font(.caption)
                        .foregroundStyle(palette.onSecondaryContainer)
                    Button(l10n.s("lib_remove_from_queue")) {
                        model.toggleQueueForViewedPen(entry: entry, forceSelect: false)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("titleDetail.unqueueButton")
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            action == .transferring
                ? palette.primaryContainer
                : (action == .queuedForPen ? palette.secondaryContainer : palette.surfaceContainerLow),
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
    }

    // MARK: - Progressive Multi-Pen Checkboxes

    private func multiPenSection(entry: CatalogEntry, state: PenSessionState, palette: PenPalette) -> some View {
        let options = MultiPenDisclosure.penSelectionOptions(
            entry: entry,
            profiles: state.knownProfiles,
            family: state.familySelection
        )
        let allSelected = MultiPenDisclosure.isSelectedForAllPens(options)

        return VStack(alignment: .leading, spacing: 8) {
            Text(l10n.s("lib_which_pens"))
                .font(.headline)
                .foregroundStyle(palette.onSurface)
            Text(l10n.s("lib_which_pens_body"))
                .font(.caption)
                .foregroundStyle(palette.onSurfaceVariant)

            Toggle(isOn: Binding(
                get: { allSelected },
                set: { model.setAllPensSelection(entry: entry, selected: $0) }
            )) {
                Text(l10n.s("lib_all_pens"))
                    .font(.subheadline.weight(.semibold))
            }
            .tint(palette.primary)
            .accessibilityIdentifier("titleDetail.multiPen.all")

            Divider()

            ForEach(options, id: \.profileId) { opt in
                let display = state.knownProfiles.first(where: { $0.id == opt.profileId }).map { model.displayName(for: $0) } ?? opt.name
                Toggle(isOn: Binding(
                    get: { opt.installed || opt.selected },
                    set: { model.setPenSelection(entry: entry, profileId: opt.profileId, selected: $0) }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(display)
                            .font(.subheadline)
                        Text(opt.installed ? l10n.s("lib_badge_on_pen") : (opt.selected ? l10n.s("lib_badge_queued") : l10n.s("lib_pen_not_selected")))
                            .font(.caption2)
                            .foregroundStyle(palette.onSurfaceVariant)
                    }
                }
                .disabled(opt.installed)
                .tint(palette.primary)
                .accessibilityIdentifier("titleDetail.multiPen.\(opt.profileId)")
            }
        }
        .padding(14)
        .background(palette.surfaceContainerLow, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

// MARK: - Edition Switcher Sheet

private struct EditionSwitcherSheet: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.dismiss) private var dismiss

    let editions: [BookInfo]
    let selectedArticle: String?
    let onSelect: (String) -> Void

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(l10n.s("lib_editions_body"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Section {
                    ForEach(editions, id: \.article) { book in
                        Button {
                            onSelect(book.article)
                            dismiss()
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(book.title)
                                        .font(.subheadline.weight(.medium))
                                    Text("#\(book.article)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if book.article == selectedArticle {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(.tint)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle(l10n.s("lib_editions_title"))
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

// MARK: - Cover Photo Override Sheet (PhotosPicker — zero photo library permission required)

private struct CoverPhotoSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.l10n) private var l10n
    @Environment(\.dismiss) private var dismiss

    let filename: String
    let hasOverride: Bool

    @State private var pickerItem: PhotosPickerItem?

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Text(l10n.s("lib_cover_photo_body"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                PhotosPicker(selection: $pickerItem, matching: .images) {
                    Label(l10n.s("lib_choose_photo"), systemImage: "photo.on.rectangle")
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .accessibilityIdentifier("coverPhoto.choose")

                if hasOverride {
                    Button(role: .destructive) {
                        model.removeCoverOverride(filename: filename)
                        dismiss()
                    } label: {
                        Label(l10n.s("lib_remove_photo"), systemImage: "trash")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .accessibilityIdentifier("coverPhoto.remove")
                }

                Spacer()
            }
            .padding(20)
            .navigationTitle(l10n.s("lib_cover_photo_title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(l10n.s("ios_close")) { dismiss() }
                }
            }
            .onChange(of: pickerItem) { _, newValue in
                guard let newValue else { return }
                Task {
                    if let data = try? await newValue.loadTransferable(type: Data.self) {
                        model.setCoverOverride(filename: filename, data: data)
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.height(300)])
    }
}

// MARK: - File Details Sheet

private struct FileDetailsSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.l10n) private var l10n
    @Environment(\.dismiss) private var dismiss

    let filename: String
    let audioId: Int?
    let entry: CatalogEntry?
    let productKind: ProductKind
    let editions: [BookInfo]
    let penFile: SavedPenFile?
    let backup: RemovalBackup?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    detailRow(l10n.s("lib_filename"), filename)
                    detailRow(l10n.s("lib_audio_id"), audioId.map(String.init) ?? l10n.s("lib_not_available"))
                    detailRow(l10n.s("lib_catalog_version"), entry?.version ?? l10n.s("lib_not_in_catalog_short"))
                    detailRow(l10n.s("lib_product_type"), l10n.productKindLabel(productKind))
                    if let mod = penFile?.modifiedAt {
                        detailRow(l10n.s("lib_file_modified"), l10n.formatDateTime(mod))
                    }
                    if let backup {
                        detailRow(l10n.s("lib_backup_saved"), l10n.formatDateTime(backup.savedAt))
                        detailRow(l10n.s("ios_file_sha256"), String(backup.sha256.prefix(16)) + "…")
                    }
                }

                if !editions.isEmpty {
                    ForEach(editions, id: \.article) { book in
                        let details = model.metadataStore.page(article: book.article)
                        let pending = model.libraryState.pendingPublisherPages.contains(book.article)
                        Section(book.title) {
                            detailRow(l10n.s("lib_publisher_article"), book.article)
                            detailRow(
                                l10n.s("lib_isbn_verified"),
                                details?.isbn ?? (pending ? l10n.s("lib_loading") : l10n.s("lib_not_available"))
                            )
                            detailRow(
                                l10n.s("lib_pages"),
                                details?.pages.map { l10n.plural("ui_pages", $0) } ?? (pending ? l10n.s("lib_loading") : l10n.s("lib_not_available"))
                            )
                        }
                    }
                }

                Section {
                    Text(l10n.s("pen_honest_dates"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle(l10n.s("ios_file_details"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(l10n.s("ios_done")) { dismiss() }
                }
            }
        }
        .onAppear {
            model.fetchPublisherDetailsIfNeeded(for: editions)
        }
    }

    private func detailRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
                .foregroundStyle(.secondary)
            Spacer(minLength: 12)
            Text(value)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
        .font(.subheadline)
    }
}

// MARK: - Phone Copies Sheet

private struct PhoneCopiesSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.l10n) private var l10n
    @Environment(\.dismiss) private var dismiss

    let filename: String
    let title: String
    let entry: CatalogEntry?
    let backup: RemovalBackup?
    let isDownloaded: Bool

    @State private var confirmDeleteDownload = false
    @State private var confirmDeleteBackups = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(l10n.s("lib_phone_copies_body"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                if isDownloaded, let entry {
                    Section(l10n.s("lib_download_copy")) {
                        Text(l10n.f("lib_saved_size_1_s", l10n.formatBytes(entry.size)))
                            .font(.subheadline)
                        Button(l10n.s("ios_delete_button"), role: .destructive) {
                            confirmDeleteDownload = true
                        }
                    }
                }

                if let backup {
                    Section(l10n.s("lib_backup_copy")) {
                        Text(l10n.f("lib_backup_saved_1_s_2_s", l10n.formatDate(backup.savedAt), l10n.formatBytes(backup.size)))
                            .font(.subheadline)
                        if model.sessionState.writablePen != nil {
                            Button(l10n.s("lib_restore_offline")) {
                                model.restoreBackup(backup)
                                dismiss()
                            }
                        }
                        Button(l10n.s("more_delete_backup"), role: .destructive) {
                            confirmDeleteBackups = true
                        }
                    }
                }

                if !isDownloaded && backup == nil {
                    Section {
                        Text(l10n.s("lib_no_phone_copies"))
                            .foregroundStyle(.secondary)
                    }
                }

                if let entry, !isDownloaded {
                    Section {
                        if model.phoneState.audioRetention == .keep {
                            Button(l10n.s("lib_save_phone_copy")) {
                                model.downloadToPhone(entry: entry)
                                dismiss()
                            }
                        } else {
                            Text(l10n.s("lib_transfer_only_note"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle(l10n.s("ios_phone_copies"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(l10n.s("ios_done")) { dismiss() }
                }
            }
            .sheet(isPresented: $confirmDeleteDownload) {
                if let entry {
                    DestructiveConfirmSheet(
                        title: l10n.s("ios_clear_downloads_confirm_title"),
                        message: l10n.f("ui_1_s_2_s_on_this_phone_the_pen_and_pen_backups_are_unchanged", title, l10n.formatBytes(entry.size)),
                        confirmLabel: l10n.s("ios_delete_button")
                    ) {
                        model.deletePhoneDownload(entry: entry)
                        dismiss()
                    }
                }
            }
            .sheet(isPresented: $confirmDeleteBackups) {
                if let backup {
                    DestructiveConfirmSheet(
                        title: l10n.s("ios_delete_backup_confirm_title"),
                        message: l10n.f("lib_delete_backups_body_1_s", title),
                        confirmLabel: l10n.s("ios_delete_button")
                    ) {
                        model.deleteTitleBackups(confirmed: backup, entry: entry)
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
