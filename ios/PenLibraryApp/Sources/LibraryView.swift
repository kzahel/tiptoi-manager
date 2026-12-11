import PenLibraryCore
import SwiftUI

public struct LibraryView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.l10n) private var l10n
    @Environment(\.colorScheme) private var colorScheme

    public init() {}

    private var languagePillLabel: String {
        CatalogLanguage.allCases
            .filter { model.catalogLanguages.contains($0) }
            .map(\.rawValue)
            .joined(separator: " + ")
    }

    public var body: some View {
        let palette = PenPalette.forScheme(colorScheme)
        let built = model.buildLibraryRows()
        let rows = built.rows
        let liveSelected = model.catalogLanguages.contains(where: \.liveSupported)

        VStack(spacing: 0) {
            // Fixed search + filter header
            VStack(spacing: 10) {
                @Bindable var bindable = model
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(palette.onSurfaceVariant)
                    TextField(l10n.s("ios_library_search_placeholder"), text: $bindable.libraryQuery)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("library.searchField")
                    if !model.libraryQuery.isEmpty {
                        Button {
                            model.libraryQuery = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(palette.onSurfaceVariant)
                        }
                        .accessibilityLabel(l10n.s("lib_clear_search"))
                        .accessibilityIdentifier("library.clearSearch")
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(palette.surfaceContainerLow, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .padding(.horizontal, 16)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        filterChip(.all, label: l10n.s("lib_filter_all"), palette: palette)
                        filterChip(.onPen, label: l10n.s("lib_filter_on_pen"), palette: palette)
                        filterChip(.games, label: l10n.s("lib_filter_games"), palette: palette)
                        filterChip(.books, label: l10n.s("lib_filter_books"), palette: palette)
                        filterChip(
                            .queued,
                            label: built.queuedCount > 0 ? l10n.f("lib_label_count_1_s_2_d", l10n.s("lib_filter_queued"), built.queuedCount) : l10n.s("lib_filter_queued"),
                            palette: palette
                        )
                        filterChip(
                            .backups,
                            label: built.backupsCount > 0 ? l10n.f("lib_label_count_1_s_2_d", l10n.s("lib_filter_backups"), built.backupsCount) : l10n.s("lib_filter_backups"),
                            palette: palette
                        )
                    }
                    .padding(.horizontal, 16)
                }
            }
            .padding(.top, 8)
            .padding(.bottom, 10)
            .background(palette.background)

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let notice = model.libraryState.metadataNotice, !model.sessionState.demoMode {
                        HStack(spacing: 10) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(palette.onSecondaryContainer)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(l10n.s("lib_metadata_notice_title"))
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(palette.onSecondaryContainer)
                                Text(notice)
                                    .font(.caption2)
                                    .foregroundStyle(palette.onSecondaryContainer)
                                    .lineLimit(2)
                            }
                            Spacer()
                            Button(l10n.s("ios_retry")) {
                                model.refreshCatalog()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                        .padding(12)
                        .background(palette.secondaryContainer, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }

                    if !liveSelected && !model.sessionState.demoMode {
                        Text(l10n.s("lib_live_hidden_notice"))
                            .font(.footnote)
                            .foregroundStyle(palette.onSurfaceVariant)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(palette.surfaceContainerLow, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }

                    if model.libraryState.catalog.isEmpty && rows.isEmpty && !model.sessionState.demoMode {
                        emptyCatalogView(palette: palette)
                    } else if rows.isEmpty {
                        Text(l10n.s("lib_no_matching_titles"))
                            .font(.subheadline)
                            .foregroundStyle(palette.onSurfaceVariant)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.vertical, 36)
                    } else {
                        Text(l10n.plural("lib_result_count", rows.count))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.onSurfaceVariant)

                        if model.libraryGridLayout {
                            let cols = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
                            LazyVGrid(columns: cols, spacing: 12) {
                                ForEach(rows) { item in
                                    gridCard(item: item, palette: palette)
                                }
                            }
                        } else {
                            LazyVStack(spacing: 10) {
                                ForEach(rows) { item in
                                    listRow(item: item, palette: palette)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, model.transferSnapshot.isBusy ? 108 : 20)
            }
        }
        .background(palette.background)
        .navigationTitle(l10n.s("app_tab_library"))
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    model.showCatalogLanguagesSheet = true
                } label: {
                    HStack(spacing: 4) {
                        Text(languagePillLabel)
                            .font(.caption.weight(.bold))
                        Image(systemName: "chevron.down")
                            .font(.caption2.weight(.bold))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(palette.surfaceContainerHigh, in: Capsule())
                }
                .accessibilityLabel(l10n.f("lib_catalog_languages_description_1_s", languagePillLabel))
                .accessibilityIdentifier("library.catalogLanguagesPill")

                Button {
                    model.refreshCatalog()
                } label: {
                    if model.isRefreshingCatalog {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .disabled(model.isRefreshingCatalog)
                .accessibilityLabel(l10n.s("ios_refresh"))
                .accessibilityIdentifier("library.refreshButton")

                Button {
                    model.libraryGridLayout.toggle()
                } label: {
                    Image(systemName: model.libraryGridLayout ? "list.bullet" : "square.grid.2x2")
                }
                .accessibilityLabel(model.libraryGridLayout ? l10n.s("lib_list_view") : l10n.s("lib_grid_view"))
                .accessibilityIdentifier("library.layoutToggle")
            }
        }
    }

    // MARK: - Subviews

    private func filterChip(_ filter: LibraryFilter, label: String, palette: PenPalette) -> some View {
        let selected = model.libraryFilter == filter
        return Button {
            model.libraryFilter = filter
        } label: {
            Text(label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(selected ? palette.onPrimaryContainer : palette.onSurfaceVariant)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(selected ? palette.primaryContainer : palette.surfaceContainerLow, in: Capsule())
                .overlay(
                    Capsule().strokeBorder(selected ? palette.primary : palette.outlineVariant, lineWidth: selected ? 1.2 : 0.7)
                )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("library.chip.\(filter.rawValue)")
    }

    private func emptyCatalogView(palette: PenPalette) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "books.vertical.fill")
                .font(.system(size: 40))
                .foregroundStyle(palette.primary)
            Text(l10n.s("lib_empty_library_body"))
                .font(.subheadline)
                .foregroundStyle(palette.onSurfaceVariant)
                .multilineTextAlignment(.center)
            Button {
                model.refreshCatalog()
            } label: {
                if model.isRefreshingCatalog {
                    ProgressView()
                        .tint(palette.onPrimary)
                } else {
                    Text(l10n.s("ios_load_catalog"))
                        .fontWeight(.semibold)
                        .foregroundStyle(palette.onPrimary)
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(palette.primary)
            .controlSize(.large)
            .disabled(model.isRefreshingCatalog)
            .accessibilityIdentifier("library.loadCatalogButton")
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .background(palette.surfaceContainerLow, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func gridCard(item: LibraryRowItem, palette: PenPalette) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                model.libraryPath.append(.title(item.route))
            } label: {
                VStack(alignment: .leading, spacing: 8) {
                    ZStack(alignment: .topLeading) {
                        BookCoverView(
                            filename: item.filename,
                            title: item.title,
                            productKind: item.productKind,
                            coverBook: item.coverBook,
                            cornerRadius: 12
                        )
                        .aspectRatio(0.78, contentMode: .fit)

                        statusBadge(for: item)
                            .padding(6)
                    }

                    Text(item.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.onSurface)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    Text("\(l10n.productKindLabel(item.productKind)) · \(l10n.formatBytes(item.size))")
                        .font(.caption2)
                        .foregroundStyle(palette.onSurfaceVariant)
                        .lineLimit(1)
                }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("library.card.\(item.filename)")

            if !item.isOnPen && !item.isTransferring, let entry = item.catalogEntry {
                quickActionButton(entry: entry, item: item, palette: palette)
            }
        }
        .padding(10)
        .background(palette.surfaceContainerLow, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func listRow(item: LibraryRowItem, palette: PenPalette) -> some View {
        HStack(spacing: 12) {
            Button {
                model.libraryPath.append(.title(item.route))
            } label: {
                HStack(spacing: 12) {
                    BookCoverView(
                        filename: item.filename,
                        title: item.title,
                        productKind: item.productKind,
                        coverBook: item.coverBook,
                        cornerRadius: 8
                    )
                    .frame(width: 50, height: 64)

                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.onSurface)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        HStack(spacing: 6) {
                            Text(l10n.productKindLabel(item.productKind))
                            Text("·")
                            Text(l10n.formatBytes(item.size))
                        }
                        .font(.caption)
                        .foregroundStyle(palette.onSurfaceVariant)
                        statusBadge(for: item)
                    }
                    Spacer(minLength: 4)
                }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("library.row.\(item.filename)")

            if !item.isOnPen && !item.isTransferring, let entry = item.catalogEntry {
                quickActionButton(entry: entry, item: item, palette: palette, compact: true)
            }
        }
        .padding(10)
        .background(palette.surfaceContainerLow, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    @ViewBuilder
    private func statusBadge(for item: LibraryRowItem) -> some View {
        if item.isTransferring {
            StatusBadge(l10n.s("lib_badge_transferring"), systemImage: "arrow.down.circle.fill", tone: .primary)
        } else if item.isOnPen {
            StatusBadge(l10n.s("lib_badge_on_pen"), systemImage: "checkmark.circle.fill", tone: .success)
        } else if item.isQueued {
            StatusBadge(l10n.s("lib_badge_queued"), systemImage: "clock.fill", tone: .secondary)
        } else if item.backup != nil {
            StatusBadge(l10n.s("lib_badge_backup"), systemImage: "externaldrive.fill", tone: .tertiary)
        }
    }

    private func quickActionButton(entry: CatalogEntry, item: LibraryRowItem, palette: PenPalette, compact: Bool = false) -> some View {
        let connected = model.sessionState.viewedPen != nil
        let a11yLabel = connected
            ? l10n.f("lib_quick_install_1_s", item.title)
            : l10n.f("lib_quick_queue_1_s", item.title)

        return Button {
            if model.sessionState.demoMode {
                model.showDemoReadOnlyNotice()
            } else if connected {
                model.putOnPen(entry: entry)
            } else {
                model.toggleQueueForViewedPen(entry: entry)
            }
        } label: {
            if compact {
                Image(systemName: item.isQueued ? "checkmark.circle.fill" : "plus.circle.fill")
                    .font(.title3)
                    .foregroundStyle(palette.primary)
            } else {
                HStack(spacing: 4) {
                    Image(systemName: item.isQueued ? "checkmark" : "plus")
                    Text(connected ? l10n.s("pen_put_on_pen") : (item.isQueued ? l10n.s("lib_badge_queued") : l10n.s("lib_queue_for_next_connect")))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .font(.caption.weight(.semibold))
                .frame(maxWidth: .infinity)
            }
        }
        .buttonStyle(.bordered)
        .tint(palette.primary)
        .controlSize(.small)
        .accessibilityLabel(a11yLabel)
        .accessibilityIdentifier("library.quickAction.\(item.filename)")
    }
}

// MARK: - Catalog Languages Sheet

public struct CatalogLanguagesSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.l10n) private var l10n
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss

    @State private var selected: Set<CatalogLanguage> = []
    @State private var warning: String?

    public init() {}

    public var body: some View {
        let palette = PenPalette.forScheme(colorScheme)
        NavigationStack {
            List {
                Section {
                    Text(l10n.s("lib_catalog_languages_body"))
                        .font(.footnote)
                        .foregroundStyle(palette.onSurfaceVariant)
                }

                Section {
                    ForEach(CatalogLanguage.allCases, id: \.self) { lang in
                        let isOn = selected.contains(lang)
                        Button {
                            toggle(lang)
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(l10n.f("lib_language_row_1_s_2_s", l10n.catalogLanguageName(lang), lang.rawValue))
                                        .foregroundStyle(palette.onSurface)
                                    Text(lang.liveSupported ? l10n.s("lib_feed_live") : l10n.s("lib_feed_pending"))
                                        .font(.caption)
                                        .foregroundStyle(lang.liveSupported ? palette.success : palette.onSurfaceVariant)
                                }
                                Spacer()
                                Image(systemName: isOn ? "checkmark.square.fill" : "square")
                                    .foregroundStyle(lang.liveSupported ? palette.primary : palette.outline)
                            }
                        }
                        .disabled(!lang.liveSupported)
                        .accessibilityIdentifier("catalogLang.row.\(lang.rawValue)")
                    }
                }

                if let warning {
                    Section {
                        Text(warning)
                            .font(.caption)
                            .foregroundStyle(palette.error)
                    }
                }
            }
            .navigationTitle(l10n.s("lib_catalog_languages"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(l10n.s("ios_done")) {
                        model.setCatalogLanguages(selected)
                        dismiss()
                    }
                    .accessibilityIdentifier("catalogLang.done")
                }
            }
            .onAppear {
                selected = model.catalogLanguages
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func toggle(_ lang: CatalogLanguage) {
        guard lang.liveSupported else { return }
        if selected.contains(lang) {
            if selected.count <= 1 {
                warning = l10n.s("lib_last_language")
                return
            }
            selected.remove(lang)
        } else {
            selected.insert(lang)
        }
        warning = nil
    }
}
