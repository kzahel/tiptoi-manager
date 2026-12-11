import PenLibraryCore
import SwiftUI

public struct PenLibraryRootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.l10n) private var l10n
    @Environment(\.colorScheme) private var colorScheme

    public init() {}

    private var overlayBottomPadding: CGFloat {
        if #available(iOS 26.0, *) {
            return 92
        }
        return 58
    }

    public var body: some View {
        @Bindable var bindable = model
        let palette = PenPalette.forScheme(colorScheme)

        VStack(spacing: 0) {
            if model.sessionState.demoMode {
                DemoBannerView()
            }

            ZStack(alignment: .bottom) {
                TabView(selection: $bindable.selectedTab) {
                    // Tab 1: Pen
                    NavigationStack(path: $bindable.penPath) {
                        PenHomeView()
                            .navigationDestination(for: PenRoute.self) { route in
                                switch route {
                                case .connectWizard:
                                    ConnectWizardView()
                                case .storage:
                                    PenStorageView()
                                case .syncReview(let profileId):
                                    SyncReviewView(profileId: profileId)
                                case .title(let titleRoute):
                                    TitleDetailView(route: titleRoute)
                                }
                            }
                    }
                    .tabItem {
                        Label(l10n.s("app_tab_pen"), systemImage: "pencil.and.outline")
                    }
                    .tag(AppTab.pen)
                    .accessibilityIdentifier("tab.pen")

                    // Tab 2: Library
                    NavigationStack(path: $bindable.libraryPath) {
                        LibraryView()
                            .navigationDestination(for: LibraryRoute.self) { route in
                                switch route {
                                case .title(let titleRoute):
                                    TitleDetailView(route: titleRoute)
                                }
                            }
                    }
                    .tabItem {
                        Label(l10n.s("app_tab_library"), systemImage: "books.vertical")
                    }
                    .tag(AppTab.library)
                    .accessibilityIdentifier("tab.library")

                    // Tab 3: More
                    NavigationStack(path: $bindable.morePath) {
                        MoreView()
                            .navigationDestination(for: MoreRoute.self) { route in
                                switch route {
                                case .phoneStorage:
                                    PhoneStorageView()
                                case .helpAbout:
                                    HelpAboutView()
                                case .title(let titleRoute):
                                    TitleDetailView(route: titleRoute)
                                #if DEBUG
                                case .debugDiagnostics:
                                    DebugDiagnosticsView()
                                #endif
                                }
                            }
                    }
                    .tabItem {
                        Label(l10n.s("app_tab_more"), systemImage: "ellipsis.circle")
                    }
                    .tag(AppTab.more)
                    .accessibilityIdentifier("tab.more")
                }
                .tint(palette.primary)

                // Docked overlays above tab bar (extra clearance on iOS 26+ Liquid Glass floating tab bar)
                VStack(spacing: 8) {
                    if let message = model.bannerMessage {
                        StatusBannerView(
                            message: message,
                            isError: model.bannerIsError,
                            onDismiss: { model.dismissBanner() }
                        )
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                    FloatingTransferPill()
                }
                .padding(.bottom, overlayBottomPadding)
                .animation(.easeInOut(duration: 0.2), value: model.bannerMessage)
                .animation(.easeInOut(duration: 0.2), value: model.transferSnapshot.isBusy)
            }
        }
        .sheet(isPresented: $bindable.showTransferSheet) {
            TransferQueueSheet()
        }
        .sheet(isPresented: $bindable.showPenSwitcherSheet) {
            PenSwitcherSheet()
        }
        .sheet(isPresented: $bindable.showCatalogLanguagesSheet) {
            CatalogLanguagesSheet()
        }
        .sheet(isPresented: $bindable.showFolderPicker) {
            FolderDocumentPicker(
                onPick: { url in
                    model.showFolderPicker = false
                    model.handlePickedPenFolder(url)
                },
                onCancel: {
                    model.showFolderPicker = false
                    model.handlePickerCanceled()
                }
            )
            .ignoresSafeArea()
        }
    }
}
