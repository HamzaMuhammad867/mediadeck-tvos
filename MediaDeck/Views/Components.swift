import SwiftUI

/// 16:9 card used on Home shelves and in episode lists.
struct MediaCard: View {
    let ref: MediaRef
    var progress: Double?
    var width: CGFloat = 420

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .bottom) {
                PosterImage(url: ref.imageURL, maxPixel: 640, symbol: symbol)
                    .frame(width: width, height: width * 9 / 16)
                    .clipped()
                if let progress, progress > 0 {
                    ProgressView(value: progress)
                        .tint(.white)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 12)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(ref.title)
                    .font(.headline)
                    .lineLimit(1)
                Text(ref.subtitle ?? ref.source.label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(16)
            .frame(width: width, alignment: .leading)
        }
    }

    private var symbol: String {
        switch ref.source {
        case .url: return "play.rectangle"
        case .jellyfin, .plex: return "film"
        }
    }
}

/// 2:3 poster card used in server libraries.
struct PosterCard: View {
    let item: ServerItem
    var width: CGFloat = 250

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .bottom) {
                PosterImage(url: item.imageURL, maxPixel: 480, symbol: item.kind.symbol)
                    .frame(width: width, height: width * 1.5)
                    .clipped()
                if let progress = item.progress {
                    ProgressView(value: progress)
                        .tint(.white)
                        .padding(.horizontal, 12)
                        .padding(.bottom, 10)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title)
                    .font(.callout.weight(.semibold))
                    .lineLimit(2)
                if let subtitle = item.subtitle {
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(12)
            .frame(width: width, alignment: .leading)
        }
    }
}

/// Horizontal, focus-sectioned shelf of cards.
struct Shelf<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.title3.weight(.semibold))
                .padding(.horizontal, 80)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 44) { content() }
                    .padding(.horizontal, 80)
                    .padding(.vertical, 34)
            }
        }
        .focusSection()
    }
}

struct LoadingErrorView: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        VStack(spacing: 32) {
            ContentUnavailableView("Something went wrong", systemImage: "exclamationmark.triangle",
                                   description: Text(message))
            Button("Try again", action: retry)
        }
    }
}
