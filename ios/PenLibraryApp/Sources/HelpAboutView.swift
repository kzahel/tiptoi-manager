import SwiftUI

public struct HelpAboutView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.l10n) private var l10n
    @Environment(\.colorScheme) private var colorScheme

    @State private var showLicenses = false

    public init() {}

    static let privacyURL = URL(string: "https://kzahel.github.io/tiptoi-manager/privacy/")!
    static let sourceURL = URL(string: "https://github.com/kzahel/tiptoi-manager")!

    static func supportURL(languageCode: String) -> URL {
        let base = "https://kzahel.github.io/tiptoi-manager/"
        return URL(string: languageCode == "de" ? base + "de/" : base)!
    }

    private var appVersion: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.5.1"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "2"
        return "\(short) (\(build))"
    }

    public var body: some View {
        let palette = PenPalette.forScheme(colorScheme)

        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // Header
                HStack(spacing: 14) {
                    PenAvatarView(size: 60)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(l10n.s("app_title"))
                            .font(.title3.weight(.bold))
                            .foregroundStyle(palette.onSurface)
                        Text(l10n.f("ios_help_version_1_s", appVersion))
                            .font(.caption)
                            .foregroundStyle(palette.onSurfaceVariant)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(palette.surfaceContainerLow, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                // iOS Setup steps
                VStack(alignment: .leading, spacing: 10) {
                    Text(l10n.s("help_setup_title"))
                        .font(.headline)
                        .foregroundStyle(palette.onSurface)
                    setupStep(1, l10n.s("ios_help_setup_1"), palette: palette)
                    setupStep(2, l10n.s("ios_help_setup_2"), palette: palette)
                    setupStep(3, l10n.s("ios_help_setup_3"), palette: palette)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(palette.surfaceContainerLow, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                // Privacy & local-only promise
                VStack(alignment: .leading, spacing: 8) {
                    Label(l10n.s("help_privacy_title"), systemImage: "lock.shield.fill")
                        .font(.headline)
                        .foregroundStyle(palette.onSurface)
                    Text(l10n.s("help_privacy_body"))
                        .font(.subheadline)
                        .foregroundStyle(palette.onSurfaceVariant)
                    Text(l10n.s("ui_independent"))
                        .font(.caption)
                        .foregroundStyle(palette.onSurfaceVariant)
                        .padding(.top, 4)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(palette.surfaceContainerLow, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                VStack(alignment: .leading, spacing: 12) {
                    Text(l10n.s("ios_help_links_title"))
                        .font(.headline)
                        .foregroundStyle(palette.onSurface)
                    Link(l10n.s("ios_help_privacy_link"), destination: Self.privacyURL)
                    Link(l10n.s("ios_help_support_link"), destination: Self.supportURL(languageCode: l10n.languageCode))
                    Link(l10n.s("ios_help_source_link"), destination: Self.sourceURL)
                }
                .tint(palette.primary)
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(palette.surfaceContainerLow, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                // Open-source notices viewer (offline bundled THIRD_PARTY_NOTICES.md)
                DisclosureGroup(l10n.s("ios_help_licenses_title"), isExpanded: $showLicenses) {
                    Text(model.loadThirdPartyNotices())
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(palette.onSurfaceVariant)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 8)
                }
                .font(.headline)
                .tint(palette.primary)
                .padding(16)
                .background(palette.surfaceContainerLow, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .accessibilityIdentifier("help.licensesDisclosure")
            }
            .padding(16)
        }
        .background(palette.background)
        .navigationTitle(l10n.s("label_help_about"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func setupStep(_ number: Int, _ text: String, palette: PenPalette) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(number)")
                .font(.caption.weight(.bold))
                .frame(width: 22, height: 22)
                .background(palette.primaryContainer, in: Circle())
                .foregroundStyle(palette.onPrimaryContainer)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(palette.onSurfaceVariant)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
