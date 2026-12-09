import SwiftUI
import UIKit
import ImageIO

/// Poster/logo loader tuned for Apple TV HD's 2 GB RAM: images are decoded already downsampled
/// (never at full resolution), kept in a bounded memory cache, and backed by the URLCache on disk.
final class ImageLoader: @unchecked Sendable {
    static let shared = ImageLoader()
    private let cache = NSCache<NSString, UIImage>()

    private init() {
        cache.totalCostLimit = 48 * 1024 * 1024
        cache.countLimit = 300
    }

    func image(for url: URL, maxPixel: Int) async -> UIImage? {
        let key = "\(maxPixel)|\(url.absoluteString)" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        guard let result = try? await HTTPClient.shared.data(for: URLRequest(url: url, timeoutInterval: 15), retries: 1),
              let image = Self.downsample(result.0, maxPixel: maxPixel) else { return nil }
        let cost = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
        cache.setObject(image, forKey: key, cost: cost)
        return image
    }

    static func downsample(_ data: Data, maxPixel: Int) -> UIImage? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: cgImage)
    }

    func clearMemory() { cache.removeAllObjects() }
}

/// Async poster with a placeholder. Size it with `.frame(...)` then `.clipped()` at the call site.
struct PosterImage: View {
    let url: URL?
    var maxPixel: Int = 480
    var symbol: String = "film"

    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                LinearGradient(colors: [Color(white: 0.24), Color(white: 0.12)],
                               startPoint: .top, endPoint: .bottom)
                Image(systemName: symbol)
                    .font(.system(size: 48, weight: .regular))
                    .foregroundStyle(.white.opacity(0.35))
            }
        }
        .task(id: url) {
            image = nil
            guard let url else { return }
            image = await ImageLoader.shared.image(for: url, maxPixel: maxPixel)
        }
    }
}
