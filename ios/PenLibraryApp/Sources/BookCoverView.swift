import PenLibraryCore
import SwiftUI
import UIKit

/// Renders a book/title cover from:
/// 1. App-private local user photo override (`CoverOverrides`),
/// 2. Original vector sample art in Demo mode (`sample-0/1/2`),
/// 3. Bounded `CoverCache` (allowlisted Ravensburger HTTPS only), or
/// 4. Clean original vector fallback art (`FallbackCoverArt`).
public struct BookCoverView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var colorScheme

    public let filename: String
    public let title: String
    public let productKind: ProductKind
    public let coverBook: BookInfo?
    public let cornerRadius: CGFloat

    @State private var loadedImage: UIImage?
    @State private var activeKey: String = ""

    public init(
        filename: String,
        title: String,
        productKind: ProductKind,
        coverBook: BookInfo?,
        cornerRadius: CGFloat = 12
    ) {
        self.filename = filename
        self.title = title
        self.productKind = productKind
        self.coverBook = coverBook
        self.cornerRadius = cornerRadius
    }

    private var remoteURL: String? {
        coverBook?.thumbUrl ?? coverBook?.coverUrl
    }

    private var taskKey: String {
        "\(filename.lowercased())|\(remoteURL ?? "")|\(model.coverOverridesRevision)|\(model.sessionState.demoMode)"
    }

    public var body: some View {
        let palette = PenPalette.forScheme(colorScheme)
        Color.clear
            .overlay {
                if let image = loadedImage {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else if model.sessionState.demoMode, let article = coverBook?.article, article.hasPrefix("sample-") {
                    DemoSampleCoverArt(article: article, title: title)
                } else {
                    FallbackCoverArt(title: title, kind: productKind, palette: palette)
                }
            }
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(palette.outlineVariant.opacity(0.6), lineWidth: 0.75)
            )
            .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .task(id: taskKey) {
                await loadCover()
            }
    }

    private func loadCover() async {
        let key = taskKey
        activeKey = key
        let fname = filename
        let urlString = remoteURL
        let isDemo = model.sessionState.demoMode
        let overrides = model.library.coverOverrides
        let cache = model.library.covers

        if !isDemo, let overrideURL = overrides.overrideFile(for: fname),
           let data = try? Data(contentsOf: overrideURL),
           let img = UIImage(data: data) {
            if activeKey == key {
                loadedImage = img
            }
            return
        }

        guard !isDemo, let urlString else {
            if activeKey == key {
                loadedImage = nil
            }
            return
        }

        if let mem = cache.cachedInMemory(url: urlString), let img = UIImage(data: mem) {
            if activeKey == key {
                loadedImage = img
            }
            return
        }

        let image: UIImage? = await Task.detached(priority: .utility) {
            guard !Task.isCancelled else { return nil }
            guard let data = try? cache.imageData(for: urlString), !Task.isCancelled else { return nil }
            return UIImage(data: data)
        }.value

        if !Task.isCancelled && activeKey == key {
            loadedImage = image
        }
    }
}

/// Original geometric sample cover artwork for Demo mode (zero third-party/copyrighted art).
private struct DemoSampleCoverArt: View {
    let article: String
    let title: String

    private var colors: (Color, Color, String) {
        switch article {
        case "sample-0":
            return (Color(red: 0.13, green: 0.45, blue: 0.34), Color(red: 0.36, green: 0.72, blue: 0.51), "tree.fill")
        case "sample-1":
            return (Color(red: 0.12, green: 0.21, blue: 0.42), Color(red: 0.30, green: 0.47, blue: 0.76), "sparkles")
        default:
            return (Color(red: 0.65, green: 0.30, blue: 0.14), Color(red: 0.89, green: 0.56, blue: 0.26), "music.note.list")
        }
    }

    var body: some View {
        let (top, bottom, symbol) = colors
        ZStack {
            LinearGradient(colors: [top, bottom], startPoint: .topLeading, endPoint: .bottomTrailing)
            VStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 32, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .padding(.horizontal, 8)
            }
        }
    }
}

/// Clean vector fallback cover when offline, loading, or for custom `.gme` files.
private struct FallbackCoverArt: View {
    let title: String
    let kind: ProductKind
    let palette: PenPalette

    private var symbolName: String {
        switch kind {
        case .book: return "book.closed.fill"
        case .game: return "die.face.5.fill"
        case .audio: return "headphones"
        case .custom: return "waveform.circle.fill"
        case .title: return "doc.text.fill"
        }
    }

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [palette.primaryContainer.opacity(0.9), palette.surfaceContainerHigh],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            VStack(spacing: 6) {
                Image(systemName: symbolName)
                    .font(.system(size: 26, weight: .medium))
                    .foregroundStyle(palette.primary)
                Text(title)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(palette.onSurface)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .padding(.horizontal, 6)
            }
        }
    }
}
