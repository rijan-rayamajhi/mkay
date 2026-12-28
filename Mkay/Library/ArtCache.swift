import AppKit
import ImageIO

/// Still frames cut to the size they are shown at, decoded away from the main thread.
/// Drawing the full 1600-pixel stills straight into small posters made scrolling stutter.
final class ArtCache: @unchecked Sendable {
    enum Size: String, CaseIterable {
        case poster, wide, hero
        var pixels: (width: Int, height: Int)? {
            switch self {
            case .poster: (440, 660)
            case .wide: (580, 326)
            case .hero: nil // as stored
            }
        }
    }

    private let cache = NSCache<NSString, CGImage>()

    init() { cache.totalCostLimit = 160 << 20 }

    func cached(_ id: UUID, _ size: Size) -> CGImage? { cache.object(forKey: key(id, size)) }

    func forget(_ id: UUID) { Size.allCases.forEach { cache.removeObject(forKey: key(id, $0)) } }

    func load(_ id: UUID, _ size: Size, from file: URL) async -> CGImage? {
        if let image = cached(id, size) { return image }
        let work = Task.detached(priority: .userInitiated) { () -> CGImage? in
            guard !Task.isCancelled, let image = Self.decode(file, size) else { return nil }
            self.cache.setObject(image, forKey: self.key(id, size), cost: image.bytesPerRow * image.height)
            return image
        }
        // A card scrolled away before its turn needn't be decoded.
        return await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
    }

    private func key(_ id: UUID, _ size: Size) -> NSString { "\(id.uuidString)-\(size.rawValue)" as NSString }

    private static func decode(_ file: URL, _ size: Size) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = facts[kCGImagePropertyPixelWidth] as? Double, let height = facts[kCGImagePropertyPixelHeight] as? Double,
              width > 0, height > 0 else { return nil }
        guard let target = size.pixels else {
            return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        }
        let scale = max(Double(target.width) / width, Double(target.height) / height)
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceShouldCacheImmediately: true,
                       kCGImageSourceThumbnailMaxPixelSize: ceil(max(width, height) * min(1, scale))] as CFDictionary
        guard let small = CGImageSourceCreateThumbnailAtIndex(source, 0, options),
              let context = CGContext(data: nil, width: target.width, height: target.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        let w = width * scale, h = height * scale
        context.interpolationQuality = .high
        context.draw(small, in: CGRect(x: (Double(target.width) - w) / 2, y: (Double(target.height) - h) / 2, width: w, height: h))
        // The dark fade behind the title, drawn once here instead of live on every card.
        let fade = CGGradient(colorsSpace: nil, colors: [CGColor(gray: 0, alpha: 0.85), CGColor(gray: 0, alpha: 0)] as CFArray, locations: [0, 1])!
        context.drawLinearGradient(fade, start: .zero, end: CGPoint(x: 0, y: Double(target.height) * 0.57), options: [])
        return context.makeImage()
    }
}
