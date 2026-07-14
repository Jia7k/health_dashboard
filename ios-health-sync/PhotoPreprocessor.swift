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
    case encodedInputTooLarge
    case imageDimensionsTooLarge
    case imageTooComplex

    var errorDescription: String? {
        switch self {
        case .invalidImage:
            return "That photo could not be read. Choose another photo."
        case .encodedInputTooLarge:
            return "That photo file is too large to prepare safely. Choose a smaller photo."
        case .imageDimensionsTooLarge:
            return "That photo has too many pixels to prepare safely. Choose a smaller photo."
        case .imageTooComplex:
            return "That photo is too complex to prepare safely. Choose a simpler photo."
        }
    }
}

final class TemporaryMealPhotoFile: @unchecked Sendable {
    let url: URL

    private let lock = NSLock()
    private var needsCleanup = true

    private init(url: URL) {
        self.url = url
    }

    static func copying(
        _ sourceURL: URL,
        into destinationDirectory: URL = FileManager.default.temporaryDirectory,
        maximumEncodedBytes: Int = PhotoPreprocessor.defaultMaximumEncodedInputBytes,
        fileManager: FileManager = .default
    ) throws -> TemporaryMealPhotoFile {
        guard maximumEncodedBytes > 0 else {
            throw PhotoPreprocessingError.encodedInputTooLarge
        }
        try Task.checkCancellation()

        if let size = try? fileManager.attributesOfItem(atPath: sourceURL.path)[.size] as? NSNumber,
           size.int64Value > Int64(maximumEncodedBytes) {
            throw PhotoPreprocessingError.encodedInputTooLarge
        }

        try fileManager.createDirectory(
            at: destinationDirectory,
            withIntermediateDirectories: true
        )
        let destinationURL = destinationDirectory
            .appendingPathComponent("meal-photo-\(UUID().uuidString)")
            .appendingPathExtension("source")
        guard fileManager.createFile(atPath: destinationURL.path, contents: nil) else {
            throw PhotoPreprocessingError.invalidImage
        }

        do {
            let input = try FileHandle(forReadingFrom: sourceURL)
            let output = try FileHandle(forWritingTo: destinationURL)
            defer {
                try? input.close()
                try? output.close()
            }

            var copiedBytes = 0
            while let chunk = try input.read(upToCount: 64 * 1_024), !chunk.isEmpty {
                try Task.checkCancellation()
                guard chunk.count <= maximumEncodedBytes - copiedBytes else {
                    throw PhotoPreprocessingError.encodedInputTooLarge
                }
                try output.write(contentsOf: chunk)
                copiedBytes += chunk.count
            }
            try Task.checkCancellation()
            guard copiedBytes > 0 else {
                throw PhotoPreprocessingError.invalidImage
            }
            return TemporaryMealPhotoFile(url: destinationURL)
        } catch let error as PhotoPreprocessingError {
            try? fileManager.removeItem(at: destinationURL)
            throw error
        } catch is CancellationError {
            try? fileManager.removeItem(at: destinationURL)
            throw CancellationError()
        } catch {
            try? fileManager.removeItem(at: destinationURL)
            throw PhotoPreprocessingError.invalidImage
        }
    }

    func cleanup(fileManager: FileManager = .default) {
        let shouldRemove = lock.withLock {
            guard needsCleanup else { return false }
            needsCleanup = false
            return true
        }
        if shouldRemove {
            try? fileManager.removeItem(at: url)
        }
    }

    deinit {
        cleanup()
    }
}

enum MealPhotoInput: @unchecked Sendable {
    case encodedData(Data)
    case temporaryFile(TemporaryMealPhotoFile)
    case cameraImage(CGImage, orientation: CGImagePropertyOrientation)
}

protocol PhotoPreprocessing: Sendable {
    func sanitize(_ input: MealPhotoInput) throws -> SanitizedMealPhoto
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
    static let defaultMaximumEncodedInputBytes = 25_000_000

    private static let targetLongestEdges = [1_600, 1_280, 1_024]
    private static let qualities = [0.82, 0.72, 0.62]

    private let maximumPayloadBytes: Int
    private let maximumEncodedInputBytes: Int
    private let maximumSourceDimension: Int
    private let maximumSourcePixelCount: Int
    private let encoder: any JPEGEncoding

    init(
        maximumPayloadBytes: Int = 2_000_000,
        maximumEncodedInputBytes: Int = Self.defaultMaximumEncodedInputBytes,
        maximumSourceDimension: Int = 16_384,
        maximumSourcePixelCount: Int = 64_000_000,
        encoder: any JPEGEncoding = ImageIOJPEGEncoder()
    ) {
        self.maximumPayloadBytes = maximumPayloadBytes
        self.maximumEncodedInputBytes = maximumEncodedInputBytes
        self.maximumSourceDimension = maximumSourceDimension
        self.maximumSourcePixelCount = maximumSourcePixelCount
        self.encoder = encoder
    }

    func sanitize(_ data: Data) throws -> SanitizedMealPhoto {
        try sanitize(.encodedData(data))
    }

    func sanitize(_ input: MealPhotoInput) throws -> SanitizedMealPhoto {
        try Task.checkCancellation()
        switch input {
        case let .encodedData(data):
            try validateEncodedByteCount(data.count)
            guard let source = CGImageSourceCreateWithData(
                data as CFData,
                [kCGImageSourceShouldCache: false] as CFDictionary
            ) else {
                throw PhotoPreprocessingError.invalidImage
            }
            return try sanitize(source)

        case let .temporaryFile(file):
            defer { file.cleanup() }
            let byteCount = try encodedByteCount(at: file.url)
            try validateEncodedByteCount(byteCount)
            try Task.checkCancellation()
            guard let source = CGImageSourceCreateWithURL(
                file.url as CFURL,
                [kCGImageSourceShouldCache: false] as CFDictionary
            ) else {
                throw PhotoPreprocessingError.invalidImage
            }
            return try sanitize(source)

        case let .cameraImage(image, orientation):
            try validateDimensions(width: image.width, height: image.height)
            try Task.checkCancellation()
            let thumbnail = try renderCameraImage(
                image,
                orientation: orientation,
                targetLongestEdge: Self.targetLongestEdges[0]
            )
            try Task.checkCancellation()
            return try encode(thumbnail)
        }
    }

    private func sanitize(_ source: CGImageSource) throws -> SanitizedMealPhoto {
        try Task.checkCancellation()
        guard
            CGImageSourceGetCount(source) == 1,
            CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete,
            let properties = CGImageSourceCopyPropertiesAtIndex(
                source,
                0,
                [kCGImageSourceShouldCache: false] as CFDictionary
            ) as? [CFString: Any],
            let width = pixelDimension(properties[kCGImagePropertyPixelWidth]),
            let height = pixelDimension(properties[kCGImagePropertyPixelHeight])
        else {
            throw PhotoPreprocessingError.invalidImage
        }
        try validateDimensions(width: width, height: height)
        try Task.checkCancellation()

        let thumbnailOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: Self.targetLongestEdges[0],
            kCGImageSourceShouldCache: false,
            kCGImageSourceShouldCacheImmediately: false
        ]
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(
            source,
            0,
            thumbnailOptions as CFDictionary
        ) else {
            throw PhotoPreprocessingError.invalidImage
        }
        try Task.checkCancellation()
        guard max(thumbnail.width, thumbnail.height) <= Self.targetLongestEdges[0] else {
            throw PhotoPreprocessingError.invalidImage
        }
        return try encode(thumbnail)
    }

    private func encode(_ thumbnail: CGImage) throws -> SanitizedMealPhoto {
        for targetLongestEdge in Self.targetLongestEdges {
            try Task.checkCancellation()
            let rendered = try resize(thumbnail, targetLongestEdge: targetLongestEdge)
            try Task.checkCancellation()
            for quality in Self.qualities {
                try Task.checkCancellation()
                guard let encoded = encoder.encode(rendered, quality: quality) else {
                    throw PhotoPreprocessingError.invalidImage
                }
                try Task.checkCancellation()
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

    private func validateEncodedByteCount(_ byteCount: Int) throws {
        guard byteCount > 0 else { throw PhotoPreprocessingError.invalidImage }
        guard byteCount <= maximumEncodedInputBytes else {
            throw PhotoPreprocessingError.encodedInputTooLarge
        }
    }

    private func encodedByteCount(at url: URL) throws -> Int {
        guard
            let value = try? FileManager.default.attributesOfItem(atPath: url.path)[.size]
                as? NSNumber,
            value.int64Value > 0,
            value.int64Value <= Int64(Int.max)
        else {
            throw PhotoPreprocessingError.invalidImage
        }
        return Int(value.int64Value)
    }

    private func pixelDimension(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber else { return nil }
        let double = number.doubleValue
        guard
            double.isFinite,
            double > 0,
            double.rounded(.towardZero) == double,
            double <= Double(Int.max)
        else {
            return nil
        }
        return Int(double)
    }

    private func validateDimensions(width: Int, height: Int) throws {
        guard width > 0, height > 0 else {
            throw PhotoPreprocessingError.invalidImage
        }
        guard
            width <= maximumSourceDimension,
            height <= maximumSourceDimension,
            height <= maximumSourcePixelCount,
            width <= maximumSourcePixelCount / height
        else {
            throw PhotoPreprocessingError.imageDimensionsTooLarge
        }
    }

    private func resize(_ source: CGImage, targetLongestEdge: Int) throws -> CGImage {
        let longestEdge = max(source.width, source.height)
        guard longestEdge > targetLongestEdge else { return source }
        let scale = Double(targetLongestEdge) / Double(longestEdge)
        let outputWidth = max(1, Int((Double(source.width) * scale).rounded(.down)))
        let outputHeight = max(1, Int((Double(source.height) * scale).rounded(.down)))
        guard let context = CGContext(
            data: nil,
            width: outputWidth,
            height: outputHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw PhotoPreprocessingError.invalidImage
        }
        context.setFillColor(UIColor.black.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: outputWidth, height: outputHeight))
        context.interpolationQuality = .high
        context.draw(source, in: CGRect(x: 0, y: 0, width: outputWidth, height: outputHeight))
        guard let output = context.makeImage() else {
            throw PhotoPreprocessingError.invalidImage
        }
        return output
    }

    private func renderCameraImage(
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
