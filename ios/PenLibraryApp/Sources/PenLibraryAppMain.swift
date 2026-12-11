import SwiftUI

@main
public struct PenLibraryAppMain: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var model = AppModel()

    public init() {}

    public var body: some Scene {
        WindowGroup {
            PenLibraryRootView()
                .environment(model)
                .environment(\.l10n, model.l10n)
                .preferredColorScheme(model.themePreference.swiftUIColorScheme)
                .onAppear {
                    model.start()
                }
                .onChange(of: scenePhase) { _, newPhase in
                    model.onScenePhaseChanged(newPhase)
                }
        }
    }
}
