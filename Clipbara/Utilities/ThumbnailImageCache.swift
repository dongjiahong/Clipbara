import AppKit
import Foundation
import ImageIO

struct ThumbnailImageCache {
    private static let maxDecodePixelSize: CGFloat = 360

    private nonisolated(unsafe) static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 120
        cache.totalCostLimit = 32 * 1024 * 1024
        return cache
    }()

    static func image(for item: ClipboardItem) -> NSImage? {
        let cacheKey = item.id.uuidString as NSString
        if let cached = cache.object(forKey: cacheKey) {
            return cached
        }

        let data = item.thumbnailData ?? item.resolvedRawData
        guard let image = downsampledImage(from: data, maxPixelSize: maxDecodePixelSize)
            ?? NSImage(data: data) else { return nil }
        let estimatedCost = max(data.count, Int(image.size.width * image.size.height * 4))
        cache.setObject(image, forKey: cacheKey, cost: estimatedCost)
        return image
    }

    /// Evicts all decoded thumbnails from RAM (called on memory pressure or extended idle).
    static func clear() {
        cache.removeAllObjects()
    }

    /// Decodes a downsampled thumbnail directly via ImageIO without decoding the
    /// full-resolution bitmap into memory first (OOM protection for 4K/8K clips).
    static func downsampledImage(from data: Data, maxPixelSize: CGFloat) -> NSImage? {
        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions as CFDictionary) else {
            return nil
        }
        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) else {
            return nil
        }
        return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
    }
}

/// Watches macOS system memory pressure and evicts caches before the system
/// terminates or throttles the app.
@MainActor
final class MemoryPressureMonitor {
    private var source: DispatchSourceMemoryPressure?
    private let onPressure: @MainActor () -> Void

    init(onPressure: @escaping @MainActor () -> Void) {
        self.onPressure = onPressure
    }

    func start() {
        guard source == nil else { return }
        let pressureSource = DispatchSource.makeMemoryPressureSource(
            eventMask: [.warning, .critical],
            queue: .main
        )
        pressureSource.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                self?.onPressure()
            }
        }
        pressureSource.resume()
        source = pressureSource
    }

    func stop() {
        source?.cancel()
        source = nil
    }
}
