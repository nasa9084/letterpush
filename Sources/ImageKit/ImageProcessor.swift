import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Prepares a picked photo for the blog: orientation applied, scaled down, re-encoded, and with every bit of
/// metadata (EXIF, GPS, …) left out, since the image ends up in a public repository.
enum ImageProcessor {
    struct Settings: Codable, Equatable {
        var maxLongEdge: Int = 2048
        var jpegQuality: Double = 0.85
    }

    struct Prepared {
        let data: Data
        /// "jpg" or "png"
        let fileExtension: String
        let pixelWidth: Int
        let pixelHeight: Int
        let originalWidth: Int
        let originalHeight: Int
        let originalBytes: Int
        /// When the photo was taken (from EXIF), if known
        let captureDate: Date?
    }

    enum ProcessError: LocalizedError {
        case unreadable
        case encodeFailed
        var errorDescription: String? {
            switch self {
            case .unreadable: String(localized: "画像を読み込めませんでした")
            case .encodeFailed: String(localized: "画像を変換できませんでした")
            }
        }
    }

    static func prepare(_ data: Data, settings: Settings) throws -> Prepared {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0 else {
            throw ProcessError.unreadable
        }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        var width = properties[kCGImagePropertyPixelWidth] as? Int ?? 0
        var height = properties[kCGImagePropertyPixelHeight] as? Int ?? 0
        if let orientation = properties[kCGImagePropertyOrientation] as? Int, (5...8).contains(orientation) {
            swap(&width, &height)
        }

        // PNG stays PNG (screenshots, diagrams); everything else becomes JPEG
        let sourceType = CGImageSourceGetType(source).flatMap { UTType($0 as String) }
        let keepPNG = sourceType?.conforms(to: .png) == true
        let longEdge = max(width, height)
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true, // bakes the EXIF orientation into the pixels
            kCGImageSourceThumbnailMaxPixelSize: min(settings.maxLongEdge, max(longEdge, 1)),
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw ProcessError.unreadable
        }

        let output = NSMutableData()
        let type = keepPNG ? UTType.png : UTType.jpeg
        guard let destination = CGImageDestinationCreateWithData(output, type.identifier as CFString, 1, nil) else {
            throw ProcessError.encodeFailed
        }
        // Only the encoding options are passed: no metadata from the source is copied
        let destinationOptions: [CFString: Any] = keepPNG ? [:] : [kCGImageDestinationLossyCompressionQuality: settings.jpegQuality]
        CGImageDestinationAddImage(destination, image, destinationOptions as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw ProcessError.encodeFailed }

        return Prepared(
            data: output as Data, fileExtension: keepPNG ? "png" : "jpg",
            pixelWidth: image.width, pixelHeight: image.height,
            originalWidth: width, originalHeight: height, originalBytes: data.count,
            captureDate: captureDate(properties))
    }

    /// A small image for lists: decoded at `maxPixel` on its long edge with orientation applied, so a large photo is
    /// never decoded whole. Nil if the data is not an image.
    static func thumbnail(_ data: Data, maxPixel: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0 else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// Default file name for a body image: when it was taken (yyyyMMdd-HHmm), else now.
    static func defaultBaseName(captureDate: Date?) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmm"
        return formatter.string(from: captureDate ?? Date())
    }

    private static func captureDate(_ properties: [CFString: Any]) -> Date? {
        guard let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any],
              let text = exif[kCGImagePropertyExifDateTimeOriginal] as? String else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return formatter.date(from: text)
    }
}
