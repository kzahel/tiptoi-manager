import PenLibraryCore
import PhotosUI
import SwiftUI

func titleDetailTransferHeading(action: TransferActionKind?, penName: String, l10n: L10n) -> String {
    switch action {
    case .switchLanguage: return l10n.s("ios_switch_audio_language")
    case .remove: return l10n.f("ios_lib_removing_from_1_s", penName)
    case .restore: return l10n.f("ios_lib_restoring_to_1_s", penName)
    case .download: return l10n.s("ios_lib_downloading")
    case .install, .installLocal, .sync, nil: return l10n.f("lib_installing_on_1_s", penName)
    }
}

func titleDetailLanguageNote(
    catalogLanguage: CatalogLanguage?,
    penLanguage: String?,
    adaptForeignLanguageAudio: Bool,
    l10n: L10n
) -> String? {
    guard let catalogLanguage, GmeLanguage.differsFromPen(catalogLanguage, penLanguage: penLanguage),
          let pen = l10n.penLanguageName(penLanguage)
    else { return nil }
    let key = adaptForeignLanguageAudio ? "ios_lib_language_adapted_1_s_2_s" : "ios_lib_language_warning_1_s_2_s"
    return l10n.f(key, l10n.catalogLanguageName(catalogLanguage), pen)
}

public struct TitleDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.l10n) private var l10n
    @Environment(\.colorScheme) private var colorScheme

    public let route: TitleRoute

    private struct PendingTitleRemoval: Identifiable, Sendable {
        let id = UUID()
        let file: PenVolumeFile?
        let title: String
        let size: Int64
        let penName: String
        let target: PenConfirmationTarget?
        let isDemo: Bool
    }

    private struct PendingLanguageSwitch: Identifiable {
        let id = UUID()
        let option: TitleLanguageSwitch
        let target: PenConfirmationTarget
        let message: String
    }

    @State private var selectedVariant: TitleRoute?
    @State private var selectedEdition: BookInfo?
    @State private var showEditionsSheet = false
    @State private var showCoverPhotoSheet = false
    @State private var showFileDetailsSheet = false
    @State private var showPhoneCopiesSheet = false
    @State private var pendingRemoval: PendingTitleRemoval?
    @State private var pendingSwitch: PendingLanguageSwitch?

    public init(route: TitleRoute) {
        self.route = route
    }

    private func editionsForDisplay(filename: String, audioId: Int?) -> [BookInfo] {
        var seen = Set<BookInfo>()
        return model.displayBooks(filename: filename, audioId: audioId).filter { seen.insert($0).inserted }
    }

    public var body: some View {
        let palette = PenPalette.forScheme(colorScheme)
        let state = model.sessionState
        let livePen = state.viewedPen
        let resolved = model.resolveTitleDetail(for: selectedVariant ?? route)
        let entry = resolved.entry
        let adaptLanguage = model.phoneState.adaptForeignLanguageAudio
        let canonicalFilename = resolved.canonicalFilename
        let resolvedAudioId = resolved.resolvedAudioId
        let editions = editionsForDisplay(filename: canonicalFilename, audioId: resolvedAudioId)
        let selectedBook: BookInfo? = {
            if let selectedEdition, editions.contains(selectedEdition) {
                return selectedEdition
            }
            return model.displayBook(filename: canonicalFilename, audioId: resolvedAudioId) ?? editions.first
        }()
        let coverBook = selectedBook ?? model.displayCoverBook(filename: canonicalFilename, audioId: resolvedAudioId)
        let title = selectedBook?.title ?? model.displayTitle(filename: canonicalFilename, audioId: resolvedAudioId, entry: entry)
        let kind = classifyProductKind(book: selectedBook ?? coverBook, filename: canonicalFilename, audioId: resolvedAudioId, inCatalog: entry != nil)

        let matchedPenFile = resolved.matchedPenFile
        let livePenFile = resolved.livePenFile
        let backup = resolved.backup
        let isDownloaded = resolved.isDownloaded
        let isQueued = resolved.isQueued
        let activeXfer = model.activeTransfer(filename: canonicalFilename, audioId: resolvedAudioId)
        let fileSize = entry?.size ?? matchedPenFile?.size ?? backup?.size ?? 0
        let removable = resolved.removable
        let hasCoverOverride = !state.demoMode && model.library.coverOverrides.hasOverride(for: canonicalFilename)
        let showMultiPen = MultiPenDisclosure.showMultiPenControls(knownPenCount: state.knownProfiles.count)

        let primaryAction = resolvePrimaryTitleAction(
            installedOnPen: matchedPenFile != nil,
            queuedForPen: isQueued,
            isTransferring: activeXfer != nil,
            penConnected: livePen != nil,
            hasOfflineBackup: backup != nil
        )

        let languageNote = titleDetailLanguageNote(
            catalogLanguage: resolved.catalogLanguage,
            penLanguage: livePen?.identity.language,
            adaptForeignLanguageAudio: adaptLanguage,
            l10n: l10n
        )

        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // Hero Cover & Title Header
                HStack(alignment: .top, spacing: 16) {
                    if resolved.languageVariants.count >= 2 {
                        languageCoverCarousel(
                            resolved,
                            current: (title: title, kind: kind, coverBook: coverBook),
                            palette: palette
                        )
                    } else {
                        BookCoverView(
                            filename: canonicalFilename,
                            title: title,
                            productKind: kind,
                            coverBook: coverBook,
                            cornerRadius: 14
                        )
                        .frame(width: 116, height: 148)
                    }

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

                if resolved.languageVariants.count >= 2 {
                    audioLanguagePicker(resolved, palette: palette)
                }

                if let note = languageNote {
                    Label(note, systemImage: adaptLanguage ? "info.circle" : "exclamationmark.triangle")
                        .font(.subheadline)
                        .foregroundStyle(adaptLanguage ? palette.onTertiaryContainer : palette.onSecondaryContainer)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            adaptLanguage ? palette.tertiaryContainer : palette.secondaryContainer,
                            in: RoundedRectangle(cornerRadius: 12)
                        )
                        .accessibilityIdentifier("titleDetail.languageNote")
                }

                if primaryAction != .transferring, let option = resolved.languageSwitch {
                    switchLanguageCard(option, languageNote: languageNote, palette: palette)
                } else if primaryAction != .transferring, resolved.hasLanguageCollision {
                    Label(l10n.s("ios_audio_language_collision"), systemImage: "exclamationmark.triangle")
                        .font(.subheadline)
                        .foregroundStyle(palette.onSecondaryContainer)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(palette.secondaryContainer, in: RoundedRectangle(cornerRadius: 12))
                } else {
                    primaryActionSection(
                        action: primaryAction,
                        title: title,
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
                }

                if showMultiPen, let entry, !resolved.hasLanguageCollision {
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
            .padding(.bottom, model.transferSnapshot.isBusy ? 108 : 20)
        }
        .background(palette.background)
        .navigationTitle(l10n.s("label_book_details"))
        .navigationBarTitleDisplayMode(.inline)
        .task(id: canonicalFilename) {
            model.fetchPublisherDetailsIfNeeded(for: editions)
        }
        .sheet(isPresented: $showEditionsSheet) {
            EditionSwitcherSheet(
                editions: editions,
                selectedBook: selectedBook,
                onSelect: { selectedEdition = $0 }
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
                isDownloaded: isDownloaded,
                canRestoreToPen: !resolved.hasLanguageCollision
            )
        }
        .sheet(item: $pendingRemoval) { pending in
            DestructiveConfirmSheet(
                title: l10n.f("ios_remove_from_pen_title_1_s", pending.penName),
                message: l10n.f("pen_remove_body_1_s_2_s_3_s", pending.title, l10n.formatBytes(pending.size), ""),
                confirmLabel: l10n.s("ios_remove_button"),
                confirmIdentifier: "titleDetail.confirmRemove"
            ) {
                if pending.isDemo {
                    model.showDemoReadOnlyNotice()
                } else if let file = pending.file, let target = pending.target {
                    model.removeFromPen(file: file, target: target)
                }
            }
        }
        .sheet(item: $pendingSwitch) { pending in
            let label = switchLanguageLabel(pending.option.newLanguage)
            DestructiveConfirmSheet(
                title: label,
                message: pending.message,
                confirmLabel: label,
                confirmIdentifier: "titleDetail.confirmLanguageSwitch"
            ) {
                model.switchBookLanguage(pending.option, target: pending.target)
            }
        }
        .onChange(of: route) { _, _ in
            // A new route always lands on its own language; never carry a previewed variant over.
            selectedVariant = nil
            selectedEdition = nil
            clearPendingConfirmations()
        }
        .onChange(of: selectedVariant) { _, _ in clearPendingConfirmations() }
        .onChange(of: model.sessionState.connectionEpoch) { _, _ in invalidatePenConfirmations() }
        .onChange(of: model.sessionState.selectedProfileId) { _, _ in invalidatePenConfirmations() }
        .onChange(of: model.sessionState.demoMode) { _, _ in invalidatePenConfirmations() }
    }

    /// A confirmation belongs to the language variant it was opened for.
    private func clearPendingConfirmations() {
        pendingSwitch = nil
        pendingRemoval = nil
    }

    private func invalidatePenConfirmations() {
        if let target = pendingRemoval?.target, !model.isConfirmationTargetValid(target) {
            pendingRemoval = nil
        }
        if let target = pendingSwitch?.target, !model.isConfirmationTargetValid(target) {
            pendingSwitch = nil
        }
    }

    /// The language variant whose details are shown: the previewed one, else the route's own.
    private func viewedLanguage(_ resolved: TitleDetailResolution) -> CatalogLanguage? {
        resolved.languageVariants.first { $0.entry == resolved.entry }?.language
    }

    private func selectLanguageVariant(_ variant: CatalogLanguageVariants.Variant, resolved: TitleDetailResolution) {
        guard resolved.entry != variant.entry else { return }
        selectedEdition = nil
        selectedVariant = TitleRoute(filename: variant.entry.filename, audioId: variant.entry.id, catalogEntry: variant.entry)
    }

    /// Swipeable covers, one per language of a 1-to-1 book, kept in step with the language chips.
    private func languageCoverCarousel(
        _ resolved: TitleDetailResolution,
        current: (title: String, kind: ProductKind, coverBook: BookInfo?),
        palette: PenPalette
    ) -> some View {
        let variants = resolved.languageVariants
        let viewed = viewedLanguage(resolved) ?? variants[0].language
        let selection = Binding<CatalogLanguage>(
            get: { viewed },
            set: { language in
                guard let variant = variants.first(where: { $0.language == language }) else { return }
                selectLanguageVariant(variant, resolved: resolved)
            }
        )
        return VStack(spacing: 6) {
            TabView(selection: selection) {
                ForEach(variants, id: \.language) { variant in
                    let filename = variant.entry.filename
                    let isViewed = variant.language == viewed
                    let cover = isViewed ? current.coverBook : model.displayCoverBook(filename: filename, audioId: variant.entry.id)
                    let pageTitle = isViewed ? current.title : model.displayTitle(
                        filename: filename, audioId: variant.entry.id, entry: variant.entry
                    )
                    BookCoverView(
                        filename: filename,
                        title: pageTitle,
                        productKind: isViewed ? current.kind : classifyProductKind(
                            book: cover, filename: filename, audioId: variant.entry.id, inCatalog: true
                        ),
                        coverBook: cover,
                        cornerRadius: 14
                    )
                    .tag(variant.language)
                    .accessibilityLabel(l10n.f("ui_dot_1_s_2_s", pageTitle, l10n.catalogLanguageName(variant.language)))
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(width: 116, height: 148)
            .accessibilityIdentifier("titleDetail.coverCarousel")

            HStack(spacing: 5) {
                Text(viewed.rawValue)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(
                        resolved.installedLanguages.contains(viewed) ? palette.onSuccessContainer : palette.onSurfaceVariant
                    )
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        resolved.installedLanguages.contains(viewed) ? palette.successContainer : palette.surfaceContainerHigh,
                        in: Capsule()
                    )
                ForEach(variants, id: \.language) { variant in
                    Circle()
                        .fill(variant.language == viewed ? palette.primary : palette.outlineVariant)
                        .frame(width: 6, height: 6)
                }
            }
            .accessibilityHidden(true)
        }
        .frame(width: 116)
    }

    private func audioLanguagePicker(_ resolved: TitleDetailResolution, palette: PenPalette) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(l10n.s("ios_audio_language"))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.onSurface)
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(resolved.languageVariants, id: \.language) { variant in
                        let selected = resolved.entry == variant.entry
                        let installed = resolved.installedLanguages.contains(variant.language)
                        // On pen: green with a check. Previewed but not on the pen: outlined, never
                        // filled, so it can't be mistaken for the installed language.
                        let foreground = installed ? palette.onSuccessContainer
                            : (selected ? palette.primary : palette.onSurfaceVariant)
                        let background = installed ? palette.successContainer
                            : (selected ? palette.surfaceContainerHigh : palette.surfaceContainerLow)
                        let stroke = selected ? (installed ? palette.success : palette.primary) : Color.clear
                        Button {
                            withAnimation(.easeInOut(duration: 0.25)) {
                                selectLanguageVariant(variant, resolved: resolved)
                            }
                        } label: {
                            HStack(spacing: 4) {
                                if installed {
                                    Image(systemName: "checkmark.circle.fill")
                                } else if selected {
                                    Image(systemName: "eye")
                                }
                                Text(variant.language.rawValue)
                            }
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(foreground)
                            .padding(.horizontal, 10)
                            .frame(minWidth: 44, minHeight: 44)
                            .background(background, in: Capsule())
                            .overlay(Capsule().strokeBorder(stroke, lineWidth: 2))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(l10n.catalogLanguageName(variant.language))
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .accessibilityValue(installed ? l10n.s("ios_audio_language_on_pen") : "")
                        .accessibilityIdentifier("titleDetail.audioLanguage.\(variant.language.rawValue)")
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
    }

    private func switchLanguageLabel(_ language: CatalogLanguage) -> String {
        l10n.f("ios_switch_to_language_1_s", l10n.catalogLanguageName(language))
    }

    private func switchLanguageCard(_ option: TitleLanguageSwitch, languageNote: String?, palette: PenPalette) -> some View {
        let key = "ios_switch_language_body_1_s_2_s_3_s"
        let oldLanguage = l10n.catalogLanguageName(option.oldLanguage)
        let newLanguage = l10n.catalogLanguageName(option.newLanguage)
        let penName = model.displayName(for: model.sessionState.viewedProfile)
        return VStack(alignment: .leading, spacing: 10) {
            Text(l10n.f(key, oldLanguage, penName, newLanguage))
                .font(.subheadline)
                .foregroundStyle(palette.onSurfaceVariant)
            Button {
                guard let target = model.capturePenTarget() else { return }
                let body = l10n.f(key, oldLanguage, target.profileDisplayName, newLanguage)
                let message = [body, languageNote].compactMap { $0 }.joined(separator: "\n\n")
                pendingSwitch = PendingLanguageSwitch(option: option, target: target, message: message)
            } label: {
                Label(switchLanguageLabel(option.newLanguage), systemImage: "arrow.left.arrow.right")
                    .fontWeight(.semibold)
                    .foregroundStyle(palette.onPrimary)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(palette.primary)
            .controlSize(.large)
            .accessibilityIdentifier("titleDetail.switchLanguageButton")
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.surfaceContainerLow, in: RoundedRectangle(cornerRadius: 14))
    }

    // MARK: - Primary Action Section

    @ViewBuilder
    private func primaryActionSection(
        action: PrimaryTitleAction,
        title: String,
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
                            Text(titleDetailTransferHeading(action: item.actionKind, penName: penName, l10n: l10n))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.onPrimaryContainer)
                            if let pos = activeTransfer.queuePosition {
                                Text(pos == 1 ? l10n.s("lib_waiting_next") : l10n.f("lib_waiting_position_1_d", pos))
                                    .font(.caption)
                                    .foregroundStyle(palette.onPrimaryContainer.opacity(0.85))
                            } else {
                                Text(l10n.transferStage(item))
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
                        if model.sessionState.demoMode {
                            pendingRemoval = PendingTitleRemoval(
                                file: nil,
                                title: title,
                                size: fileSize,
                                penName: penName,
                                target: nil,
                                isDemo: true
                            )
                        } else if let livePenFile, let target = model.capturePenTarget() {
                            pendingRemoval = PendingTitleRemoval(
                                file: livePenFile,
                                title: title,
                                size: livePenFile.size,
                                penName: target.profileDisplayName,
                                target: target,
                                isDemo: false
                            )
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(livePenFile == nil && !model.sessionState.demoMode)
                    .accessibilityIdentifier("titleDetail.removeButton")
                }

            case .restoreOffline:
                if let backup {
                    Button {
                        if let target = model.capturePenTarget() {
                            model.restoreBackup(backup, target: target)
                        } else {
                            model.restoreBackup(backup)
                        }
                    } label: {
                        Label(l10n.s("lib_restore_offline"), systemImage: "arrow.counterclockwise.circle.fill")
                            .fontWeight(.semibold)
                            .foregroundStyle(palette.onPrimary)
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
                            .foregroundStyle(palette.onPrimary)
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
                            .foregroundStyle(model.sessionState.viewedProfile != nil ? palette.onPrimary : palette.onSurfaceVariant)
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
    let selectedBook: BookInfo?
    let onSelect: (BookInfo) -> Void

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(l10n.s("lib_editions_body"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Section {
                    ForEach(editions, id: \.self) { book in
                        Button {
                            onSelect(book)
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
                                if book == selectedBook {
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
        let choosePhotoLabel = l10n.s("lib_choose_photo")
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Text(l10n.s("lib_cover_photo_body"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                PhotosPicker(selection: $pickerItem, matching: .images) {
                    Label(choosePhotoLabel, systemImage: "photo.on.rectangle")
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
                    do {
                        if let data = try await newValue.loadTransferable(type: Data.self) {
                            model.setCoverOverride(filename: filename, data: data)
                            dismiss()
                        } else {
                            model.showBanner(l10n.s("app_cover_failed"), isError: true)
                        }
                    } catch {
                        model.showBanner(l10n.f("app_cover_failed_1_s", error.localizedDescription), isError: true)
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
                    ForEach(editions, id: \.self) { book in
                        let details = model.metadataStore.page(for: book)
                        let pending = model.metadataStore.pageKey(for: book).map {
                            model.libraryState.pendingPublisherPages.contains($0)
                        } ?? false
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
                            if !model.sessionState.demoMode, let publisherUrl = book.publisherUrl,
                               let url = URL(string: publisherUrl) {
                                Link(l10n.s("ui_publisher_page"), destination: url)
                            }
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
    let canRestoreToPen: Bool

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
                        if canRestoreToPen, model.sessionState.writablePen != nil {
                            Button(l10n.s("lib_restore_offline")) {
                                if let target = model.capturePenTarget() {
                                    model.restoreBackup(backup, target: target)
                                } else {
                                    model.restoreBackup(backup)
                                }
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
                        title: l10n.s("ui_delete_phone_backups"),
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
