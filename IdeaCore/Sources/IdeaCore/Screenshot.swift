import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Gets a picture ready to be kept: small enough for the vault and the AI, and still readable.
public enum Screenshot {
    /// Leaves room for the text around it within the gatekeeper's limit of one megabyte, as base64 adds a third.
    static let largest = 600_000

    /// A JPEG without the original's metadata, such as where a photo was taken. Nil if it isn't a picture.
    public static func prepared(from data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let details = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let width = details?[kCGImagePropertyPixelWidth] as? Double ?? 1, height = details?[kCGImagePropertyPixelHeight] as? Double ?? 1
        // A whole page in one screenshot may be up to four times as long, or its words would be too narrow to read.
        let length = max(1, min(max(width, height) / max(1, min(width, height)) / 3, 4))
        for (side, quality) in [(1_800, 0.8), (1_800, 0.6), (1_400, 0.6), (1_000, 0.5), (700, 0.4)] {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                // Turns photos the right way up.
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: Int(Double(side) * length),
            ]
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
            let jpeg = NSMutableData()
            guard let target = CGImageDestinationCreateWithData(jpeg, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
            CGImageDestinationAddImage(target, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
            guard CGImageDestinationFinalize(target) else { return nil }
            if jpeg.length <= largest { return jpeg as Data }
        }
        return nil
    }
}
