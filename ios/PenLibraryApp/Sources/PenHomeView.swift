import PenLibraryCore
import SwiftUI

public struct PenHomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.l10n) private var l10n
    @Environment(\.colorScheme) private var colorScheme

    @State private var renamingProfile: IdentifiableBox<PenProfile>?

    public init() {}

    public var body: some View {
        let palette = PenPalette.forScheme(colorScheme)
        let state = model.sessionState

        Group {
            if state.knownProfiles.isEmpty && !state.demoMode {
                welcomeEmptyState(palette: palette)
            } else if let profile = state.viewedProfile {
                penDashboard(profile: profile, state: state, palette: palette)
            } else {
                welcomeEmptyState(palette: palette)
            }
        }
        .background(palette.background)
        .navigationTitle(l10n.s("app_tab_pen"))
        .toolbar {
            if model.transferSnapshot.isBusy || !model.transferSnapshot.recent.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    TransferToolbarButton()
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    model.penPath.append(.connectWizard)
                } label: {
                    Image(systemName: "cable.connector")
                }
                .accessibilityLabel(l10n.s("pen_connection_guide"))
                .accessibilityIdentifier("pen.toolbar.connect")
            }
        }
        .sheet(item: $renamingProfile) { box in
            RenamePenSheet(profile: box.value, currentDisplayName: model.displayName(for: box.value))
        }
    }

    // MARK: - Welcome (No known pen)

    private func welcomeEmptyState(palette: PenPalette) -> some View {
        ScrollView {
            VStack(spacing: 20) {
                PenAvatarView(size: 112)
                    .padding(.top, 24)
                Text(l10n.s("pen_welcome_title"))
                    .font(.title2.weight(.bold))
                    .foregroundStyle(palette.onSurface)
                    .multilineTextAlignment(.center)
                Text(l10n.s("msg_connect_a_pen_to_get_started"))
                    .font(.subheadline)
                    .foregroundStyle(palette.onSurfaceVariant)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)

                VStack(spacing: 12) {
                    Button {
                        model.penPath.append(.connectWizard)
                    } label: {
                        Label(l10n.s("ios_connect_your_pen"), systemImage: "cable.connector")
                            .fontWeight(.semibold)
                            .foregroundStyle(palette.onPrimary)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(palette.primary)
                    .controlSize(.large)
                    .accessibilityIdentifier("pen.welcome.connectButton")

                    Button {
                        model.setDemoMode(true)
                    } label: {
                        Label(l10n.s("ui_demo"), systemImage: "sparkles")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .tint(palette.primary)
                    .controlSize(.large)
                    .accessibilityIdentifier("pen.welcome.demoButton")
                }
                .padding(.top, 8)
            }
            .padding(20)
        }
        .accessibilityIdentifier("pen.welcomeView")
    }

    // MARK: - Pen Dashboard

    private func penDashboard(profile: PenProfile, state: PenSessionState, palette: PenPalette) -> some View {
        let viewedPen = state.viewedPen
        let isConnected = viewedPen != nil
        let penFiles = viewedPen?.files.map { $0.toSavedPenFile() } ?? profile.files
        let freeBytes = viewedPen?.free ?? profile.free
        let totalBytes = viewedPen?.total ?? profile.totalBytes
        let audioBytes = penFiles.reduce(Int64(0)) { $0 + $1.size }
        let storageSummary = summarizePenStorage(freeBytes: freeBytes, audioBytes: audioBytes, totalBytes: totalBytes)
        let plan = model.currentPlan(for: profile)
        let taps = isConnected ? model.resolvedTapRequests() : []
        let showMultiPen = MultiPenDisclosure.showMultiPenControls(knownPenCount: state.knownProfiles.count)

        let sortedFiles = filteredAndSorted(files: penFiles)

        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                // Progressive Multi-Pen Switcher Pill (ONLY with 2+ known pens)
                if showMultiPen {
                    Button {
                        model.showPenSwitcherSheet = true
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "arrow.left.arrow.right.circle.fill")
                                .foregroundStyle(palette.primary)
                            Text(model.displayName(for: profile))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.onSurface)
                            Image(systemName: "chevron.down")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(palette.onSurfaceVariant)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(palette.surfaceContainerHigh, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("pen.switcherPill")
                }

                // Pen Hero Card
                penHeroCard(
                    profile: profile,
                    isConnected: isConnected,
                    isDemo: state.demoMode,
                    language: viewedPen?.identity.language ?? profile.identity.language,
                    fileCount: penFiles.count,
                    summary: storageSummary,
                    palette: palette
                )

                // Child-tapped missing titles hero card(s)
                ForEach(taps, id: \.audioId) { tap in
                    tapHeroCard(tap: tap, profile: profile, palette: palette)
                }

                // Waiting planned additions hero card
                if !plan.additions.isEmpty || plan.conflicts > 0 {
                    waitingHeroCard(
                        profile: profile,
                        plan: plan,
                        isConnected: isConnected,
                        writable: state.writablePen != nil,
                        freeBytes: freeBytes,
                        showMultiPen: showMultiPen,
                        palette: palette
                    )
                }

                // Installed titles header + search + sort
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(l10n.f("pen_installed_titles_1_d", penFiles.count))
                            .font(.headline)
                            .foregroundStyle(palette.onSurface)
                        Spacer()
                        Menu {
                            ForEach(PenSort.allCases, id: \.self) { sort in
                                Button {
                                    model.penSort = sort
                                } label: {
                                    if model.penSort == sort {
                                        Label(l10n.penSortLabel(sort), systemImage: "checkmark")
                                    } else {
                                        Text(l10n.penSortLabel(sort))
                                    }
                                }
                            }
                        } label: {
                            Label(l10n.penSortLabel(model.penSort), systemImage: "arrow.up.arrow.down")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.primary)
                        }
                        .accessibilityIdentifier("pen.sortMenu")
                    }

                    @Bindable var bindable = model
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(palette.onSurfaceVariant)
                        TextField(l10n.s("ios_pen_search_placeholder"), text: $bindable.penSearchQuery)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .accessibilityIdentifier("pen.searchField")
                        if !model.penSearchQuery.isEmpty {
                            Button {
                                model.penSearchQuery = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(palette.onSurfaceVariant)
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(palette.surfaceContainerLow, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .padding(.top, 4)

                if sortedFiles.isEmpty {
                    Text(penFiles.isEmpty ? l10n.s("pen_no_titles") : l10n.s("lib_no_matching_titles"))
                        .font(.subheadline)
                        .foregroundStyle(palette.onSurfaceVariant)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 24)
                } else {
                    ForEach(sortedFiles, id: \.self) { file in
                        installedTitleRow(file: file, palette: palette)
                    }
                }
            }
            .padding(16)
            .padding(.bottom, model.transferSnapshot.isBusy ? 108 : 16)
        }
        .accessibilityIdentifier("pen.homeView")
    }

    // MARK: - Subviews

    private func penHeroCard(
        profile: PenProfile,
        isConnected: Bool,
        isDemo: Bool,
        language: String?,
        fileCount: Int,
        summary: PenStorageSummary,
        palette: PenPalette
    ) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 12) {
                PenAvatarView(size: 56)
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.displayName(for: profile))
                        .font(.title3.weight(.bold))
                        .foregroundStyle(palette.onSurface)
                        .accessibilityIdentifier("pen.hero.name")
                    if let languageLabel = l10n.penLanguageLabel(language) {
                        Text(languageLabel)
                            .font(.caption)
                            .foregroundStyle(palette.onSurfaceVariant)
                    }
                    if isDemo {
                        StatusBadge(l10n.s("ios_pen_hero_subtitle_demo"), systemImage: "sparkles", tone: .secondary)
                    } else if isConnected {
                        StatusBadge(l10n.s("pen_connected"), systemImage: "checkmark.circle.fill", tone: .success)
                    } else {
                        StatusBadge(
                            l10n.f("pen_disconnected_last_seen_1_s", l10n.formatDate(profile.lastSeen)),
                            systemImage: "cable.connector.slash",
                            tone: .neutral
                        )
                    }
                }
                Spacer(minLength: 4)
                Button(l10n.s("pen_rename")) {
                    if isDemo {
                        model.showDemoReadOnlyNotice()
                    } else {
                        renamingProfile = IdentifiableBox(id: profile.id, value: profile)
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityIdentifier("pen.hero.renameButton")
            }

            // Storage glance -> Pen Storage
            Button {
                model.penPath.append(.storage)
            } label: {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        if let pct = summary.percentFree {
                            Text(l10n.f("pen_percent_free_1_d", pct))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.onSurface)
                        } else {
                            Text(l10n.s("pen_capacity_unknown"))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.onSurface)
                        }
                        Spacer()
                        if let free = summary.freeBytes {
                            if let total = summary.totalBytes {
                                Text("\(l10n.f("ui_1_s_free", l10n.formatBytes(free))) · \(l10n.f("pen_of_total_1_s", l10n.formatBytes(total)))")
                                    .font(.caption)
                                    .foregroundStyle(palette.onSurfaceVariant)
                            } else {
                                Text(l10n.f("ui_1_s_free", l10n.formatBytes(free)))
                                    .font(.caption)
                                    .foregroundStyle(palette.onSurfaceVariant)
                            }
                        }
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(palette.onSurfaceVariant)
                    }

                    if let free = summary.freeBytes, let total = summary.totalBytes, total > 0 {
                        let used = max(0, total - free)
                        ProgressView(value: Double(used), total: Double(total))
                            .tint(palette.primary)
                    }

                    HStack(spacing: 8) {
                        Text(l10n.plural("pen_titles_installed", fileCount))
                            .font(.caption)
                            .foregroundStyle(palette.onSurfaceVariant)
                        if let est = summary.estimatedTitlesRemaining {
                            Text("·")
                                .foregroundStyle(palette.onSurfaceVariant)
                            Text(l10n.plural("pen_more_titles_fit", est))
                                .font(.caption)
                                .foregroundStyle(palette.onSurfaceVariant)
                        }
                    }
                }
                .padding(12)
                .background(palette.surfaceContainerLowest, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("pen.hero.storageGlance")

            // Reconnect / Connect another pen
            HStack(spacing: 10) {
                if !isConnected && !isDemo {
                    Button {
                        model.reconnectSavedBookmarks()
                    } label: {
                        Label(l10n.s("ios_reconnect_pen"), systemImage: "arrow.clockwise")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.onPrimary)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(palette.primary)
                    .controlSize(.small)
                    .accessibilityIdentifier("pen.hero.reconnectButton")
                }
                Button {
                    model.penPath.append(.connectWizard)
                } label: {
                    Label(l10n.s("connect_swap"), systemImage: "folder.badge.plus")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityIdentifier("pen.hero.connectAnotherButton")
            }
        }
        .padding(16)
        .background(palette.surfaceContainerLow, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    @ViewBuilder
    private func tapHeroCard(tap: ResolvedTapRequest, profile: PenProfile, palette: PenPalette) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            switch tap {
            case .ready(let audioId, let entry):
                let title = model.displayTitle(filename: entry.filename, audioId: entry.id, entry: entry)
                let cover = model.displayCoverBook(filename: entry.filename, audioId: entry.id)
                let kind = classifyProductKind(book: cover, filename: entry.filename, audioId: entry.id, inCatalog: true)

                Label(l10n.s("pen_tap_headline"), systemImage: "hand.tap.fill")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(palette.onPrimaryContainer)

                HStack(spacing: 12) {
                    BookCoverView(filename: entry.filename, title: title, productKind: kind, coverBook: cover, cornerRadius: 10)
                        .frame(width: 52, height: 64)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title)
                            .font(.headline)
                            .foregroundStyle(palette.onPrimaryContainer)
                        Text(l10n.formatBytes(entry.size))
                            .font(.caption)
                            .foregroundStyle(palette.onPrimaryContainer.opacity(0.8))
                    }
                    Spacer()
                }

                Toggle(isOn: Binding(
                    get: { profile.autoInstallTapped },
                    set: { model.setAutoInstallTapped(profileId: profile.id, enabled: $0) }
                )) {
                    Text(l10n.s("pen_auto_install_tapped"))
                        .font(.caption)
                        .foregroundStyle(palette.onPrimaryContainer)
                }
                .tint(palette.primary)

                let needsReview = model.needsLanguageSwitchReview(for: entry)
                HStack(spacing: 10) {
                    Button {
                        if needsReview {
                            model.penPath.append(.title(TitleRoute(filename: entry.filename, audioId: audioId, catalogEntry: entry)))
                        } else {
                            model.putOnPen(entry: entry)
                        }
                    } label: {
                        Text(l10n.s(needsReview ? "label_book_details" : "pen_put_on_pen"))
                            .fontWeight(.semibold)
                            .foregroundStyle(palette.onPrimary)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(palette.primary)
                    .accessibilityIdentifier("pen.tap.putOnPen.\(audioId)")

                    Button(l10n.s("pen_dismiss")) {
                        model.dismissTapRequest(audioId: audioId)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("pen.tap.dismiss.\(audioId)")
                }

            case .ambiguous(let audioId, let candidates):
                Label(l10n.s("pen_tap_review_headline"), systemImage: "questionmark.circle.fill")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(palette.onSecondaryContainer)
                Text(l10n.plural("pen_tap_ambiguous", audioId, candidates.count))
                    .font(.footnote)
                    .foregroundStyle(palette.onSecondaryContainer)
                HStack(spacing: 10) {
                    Button {
                        model.libraryQuery = "\(audioId)"
                        model.selectedTab = .library
                    } label: {
                        Text(l10n.s("pen_open_library"))
                            .fontWeight(.semibold)
                            .foregroundStyle(palette.onSecondary)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(palette.secondary)
                    Button(l10n.s("pen_dismiss")) {
                        model.dismissTapRequest(audioId: audioId)
                    }
                    .buttonStyle(.bordered)
                }

            case .unknown(let audioId):
                Label(l10n.s("pen_tap_review_headline"), systemImage: "questionmark.circle.fill")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(palette.onSecondaryContainer)
                Text(l10n.f("pen_tap_unknown_1_d", audioId))
                    .font(.footnote)
                    .foregroundStyle(palette.onSecondaryContainer)
                Button(l10n.s("pen_dismiss")) {
                    model.dismissTapRequest(audioId: audioId)
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            {
                if case .ready = tap { return palette.primaryContainer }
                return palette.secondaryContainer
            }(),
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
    }

    private func waitingHeroCard(
        profile: PenProfile,
        plan: PenPlan,
        isConnected: Bool,
        writable: Bool,
        freeBytes: Int64?,
        showMultiPen: Bool,
        palette: PenPalette
    ) -> some View {
        let count = plan.additions.count
        let fits = hasInstallSpace(free: freeBytes, size: plan.bytes)
        let canOneTap = isConnected && (writable || model.sessionState.demoMode) && plan.conflicts == 0 && fits && count > 0

        return VStack(alignment: .leading, spacing: 10) {
            Text(
                isConnected
                    ? l10n.plural("pen_waiting_headline", count, model.displayName(for: profile))
                    : l10n.plural("pen_waiting_offline", count)
            )
            .font(.subheadline.weight(.bold))
            .foregroundStyle(palette.onTertiaryContainer)

            if plan.conflicts > 0 {
                Text(l10n.plural("pen_waiting_conflicts", plan.conflicts, l10n.formatBytes(plan.bytes)))
                    .font(.footnote)
                    .foregroundStyle(palette.onTertiaryContainer)
            } else if isConnected {
                Text(l10n.f("pen_waiting_no_conflicts_1_s", l10n.formatBytes(plan.bytes)))
                    .font(.footnote)
                    .foregroundStyle(palette.onTertiaryContainer)
            } else {
                Text(l10n.f("pen_waiting_offline_detail_1_s_2_s", model.displayName(for: profile), l10n.formatBytes(plan.bytes)))
                    .font(.footnote)
                    .foregroundStyle(palette.onTertiaryContainer)
            }

            HStack(spacing: 10) {
                if canOneTap {
                    Button {
                        if let target = model.capturePenTarget() {
                            _ = model.syncPen(plan: plan, target: target)
                        } else {
                            _ = model.syncPen(plan: plan)
                        }
                    } label: {
                        Text(l10n.plural("pen_install_waiting", count))
                            .fontWeight(.semibold)
                            .foregroundStyle(palette.onPrimary)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(palette.primary)
                    .accessibilityIdentifier("pen.waiting.installButton")
                }
                if showMultiPen || plan.conflicts > 0 || !canOneTap {
                    Button(l10n.s("pen_review")) {
                        model.penPath.append(.syncReview(profileId: profile.id))
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("pen.waiting.reviewButton")
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.tertiaryContainer, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func installedTitleRow(file: SavedPenFile, palette: PenPalette) -> some View {
        let entry = model.library.catalogEntry(filename: file.name, id: file.id)
        let title = model.displayTitle(filename: file.name, audioId: file.id, entry: entry)
        let cover = model.displayCoverBook(filename: file.name, audioId: file.id)
        let kind = classifyProductKind(book: cover, filename: file.name, audioId: file.id, inCatalog: entry != nil)
        let protected = !BookActions.removable(filename: file.name, id: file.id)

        return Button {
            model.penPath.append(.title(TitleRoute(filename: file.name, audioId: file.id)))
        } label: {
            HStack(spacing: 12) {
                BookCoverView(filename: file.name, title: title, productKind: kind, coverBook: cover, cornerRadius: 8)
                    .frame(width: 48, height: 60)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.onSurface)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    HStack(spacing: 6) {
                        Text(l10n.productKindLabel(kind))
                        Text("·")
                        Text(l10n.formatBytes(file.size))
                        if protected {
                            StatusBadge(l10n.s("pen_protected"), tone: .neutral)
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(palette.onSurfaceVariant)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(palette.onSurfaceVariant)
            }
            .padding(10)
            .background(palette.surfaceContainerLow, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("pen.installedRow.\(file.name)")
    }

    private func filteredAndSorted(files: [SavedPenFile]) -> [SavedPenFile] {
        let q = model.penSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered: [SavedPenFile]
        if q.isEmpty {
            filtered = files
        } else {
            filtered = files.filter { file in
                let entry = model.library.catalogEntry(filename: file.name, id: file.id)
                let title = model.displayTitle(filename: file.name, audioId: file.id, entry: entry)
                if title.lowercased().contains(q) { return true }
                if file.name.lowercased().contains(q) { return true }
                if let id = file.id, String(id) == q { return true }
                return false
            }
        }
        return model.penSort.order(
            filtered,
            title: { file in
                let entry = model.library.catalogEntry(filename: file.name, id: file.id)
                return model.displayTitle(filename: file.name, audioId: file.id, entry: entry)
            },
            size: { $0.size },
            date: { $0.modifiedAt }
        )
    }
}
