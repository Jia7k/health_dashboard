import CoreGraphics
import Foundation
import ImageIO
import UIKit
import UniformTypeIdentifiers

struct SanitizedMealPhoto: Equatable, Sendable {
    let jpegData: Data
    let pixelWidth: Int
    let pixelHeight: Int
    let mimeType: String
}

enum PhotoPreprocessingError: Error, Equatable, LocalizedError, Sendable {
    case invalidImage
    case imageTooComplex

    var errorDescription: String? {
        switch self {
        case .invalidImage:
            return "That photo could not be read. Choose another photo."
        case .imageTooComplex:
            return "That photo is too complex to prepare safely. Choose a simpler photo."
        }
    }
}

protocol PhotoPreprocessing: Sendable {
    func sanitize(_ data: Data) throws -> SanitizedMealPhoto
}

protocol JPEGEncoding: Sendable {
    func encode(_ image: CGImage, quality: Double) -> Data?
}

struct ImageIOJPEGEncoder: JPEGEncoding {
    func encode(_ image: CGImage, quality: Double) -> Data? {
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }
        let properties: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: quality
        ]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return JPEGMetadataStripper.strip(from: output as Data)
    }
}

private enum JPEGMetadataStripper {
    static func strip(from data: Data) -> Data? {
        let bytes = [UInt8](data)
        guard bytes.count >= 4, bytes[0] == 0xFF, bytes[1] == 0xD8 else {
            return nil
        }

        var output = Data(bytes.prefix(2))
        var index = 2
        while index < bytes.count {
            guard bytes[index] == 0xFF else { return nil }
            let markerStart = index
            while index < bytes.count, bytes[index] == 0xFF {
                index += 1
            }
            guard index < bytes.count else { return nil }

            let marker = bytes[index]
            index += 1
            if marker == 0xDA {
                output.append(contentsOf: bytes[markerStart...])
                return output
            }
            if marker == 0xD9 {
                output.append(contentsOf: bytes[markerStart..<index])
                return output
            }
            if marker == 0x01 || (0xD0...0xD7).contains(marker) {
                output.append(contentsOf: bytes[markerStart..<index])
                continue
            }

            guard index + 1 < bytes.count else { return nil }
            let length = Int(bytes[index]) << 8 | Int(bytes[index + 1])
            guard length >= 2, index + length <= bytes.count else { return nil }
            let segmentEnd = index + length
            let isPrivacyMetadata = (0xE1...0xEF).contains(marker) || marker == 0xFE
            if !isPrivacyMetadata {
                output.append(contentsOf: bytes[markerStart..<segmentEnd])
            }
            index = segmentEnd
        }
        return nil
    }
}

struct PhotoPreprocessor: PhotoPreprocessing {
    private static let targetLongestEdges = [1_600, 1_280, 1_024]
    private static let qualities = [0.82, 0.72, 0.62]

    private let maximumPayloadBytes: Int
    private let encoder: any JPEGEncoding

    init(
        maximumPayloadBytes: Int = 2_000_000,
        encoder: any JPEGEncoding = ImageIOJPEGEncoder()
    ) {
        self.maximumPayloadBytes = maximumPayloadBytes
        self.encoder = encoder
    }

    func sanitize(_ data: Data) throws -> SanitizedMealPhoto {
        guard
            !data.isEmpty,
            let source = CGImageSourceCreateWithData(data as CFData, [
                kCGImageSourceShouldCache: false
            ] as CFDictionary),
            CGImageSourceGetCount(source) == 1,
            let sourceImage = CGImageSourceCreateImageAtIndex(source, 0, [
                kCGImageSourceShouldCacheImmediately: true
            ] as CFDictionary)
        else {
            throw PhotoPreprocessingError.invalidImage
        }

        let orientation = sourceOrientation(source)
        for targetLongestEdge in Self.targetLongestEdges {
            let rendered = try render(
                sourceImage,
                orientation: orientation,
                targetLongestEdge: targetLongestEdge
            )
            for quality in Self.qualities {
                guard let encoded = encoder.encode(rendered, quality: quality) else {
                    throw PhotoPreprocessingError.invalidImage
                }
                if encoded.count < maximumPayloadBytes {
                    return SanitizedMealPhoto(
                        jpegData: encoded,
                        pixelWidth: rendered.width,
                        pixelHeight: rendered.height,
                        mimeType: "image/jpeg"
                    )
                }
            }
        }
        throw PhotoPreprocessingError.imageTooComplex
    }

    private func sourceOrientation(_ source: CGImageSource) -> CGImagePropertyOrientation {
        guard
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let value = properties[kCGImagePropertyOrientation] as? NSNumber,
            let orientation = CGImagePropertyOrientation(rawValue: value.uint32Value)
        else {
            return .up
        }
        return orientation
    }

    private func render(
        _ source: CGImage,
        orientation: CGImagePropertyOrientation,
        targetLongestEdge: Int
    ) throws -> CGImage {
        let swapsAxes = [
            CGImagePropertyOrientation.left,
            .leftMirrored,
            .right,
            .rightMirrored
        ].contains(orientation)
        let orientedWidth = swapsAxes ? source.height : source.width
        let orientedHeight = swapsAxes ? source.width : source.height
        let scale = min(1, Double(targetLongestEdge) / Double(max(orientedWidth, orientedHeight)))
        let outputWidth = max(1, Int((Double(orientedWidth) * scale).rounded(.down)))
        let outputHeight = max(1, Int((Double(orientedHeight) * scale).rounded(.down)))

        let image = UIImage(
            cgImage: source,
            scale: 1,
            orientation: uiOrientation(orientation)
        )
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        let renderer = UIGraphicsImageRenderer(
            size: CGSize(width: outputWidth, height: outputHeight),
            format: format
        )
        let rendered = renderer.image { context in
            UIColor.black.setFill()
            context.fill(CGRect(x: 0, y: 0, width: outputWidth, height: outputHeight))
            image.draw(in: CGRect(x: 0, y: 0, width: outputWidth, height: outputHeight))
        }
        guard let output = rendered.cgImage else {
            throw PhotoPreprocessingError.invalidImage
        }
        return output
    }

    private func uiOrientation(_ orientation: CGImagePropertyOrientation) -> UIImage.Orientation {
        switch orientation {
        case .up: return .up
        case .upMirrored: return .upMirrored
        case .down: return .down
        case .downMirrored: return .downMirrored
        case .left: return .left
        case .leftMirrored: return .leftMirrored
        case .right: return .right
        case .rightMirrored: return .rightMirrored
        @unknown default: return .up
        }
    }
}
