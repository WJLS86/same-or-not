import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import Metal

enum PerceptualHasher {
    private static let hashSide = 8
    private static let perceptualSide = 32
    private static let colorSide = 16
    private static let metalDevice = MTLCreateSystemDefaultDevice()
    private static let metalContext: CIContext? = metalDevice.map {
        CIContext(mtlDevice: $0, options: [.cacheIntermediates: false])
    }
    private static let dctCosines: [[Double]] = (0..<hashSide).map { frequency in
        (0..<perceptualSide).map { position in
            cos((Double(2 * position + 1) * Double(frequency) * .pi) / Double(2 * perceptualSide))
        }
    }

    static var isMetalAccelerated: Bool { metalContext != nil }

    static func imageSignature(at url: URL) throws -> ImageSignature {
        if let metalContext,
           let image = CIImage(
               contentsOf: url,
               options: [.applyOrientationProperty: true, .cacheImmediately: false]
           ) {
            return signature(for: image, context: metalContext)
        }

        // 没有可用 Metal 设备时保留 Core Graphics 回退，确保功能仍然可用。
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            throw MediaAnalysisError.cannotDecode("无法读取图片")
        }

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 128,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw MediaAnalysisError.cannotDecode("系统不支持解码该图片格式")
        }

        return signature(for: image)
    }

    static func signature(for image: CGImage) -> ImageSignature {
        if let metalContext {
            return signature(for: CIImage(cgImage: image), context: metalContext)
        }

        let pixels = grayscalePixels(for: image, width: perceptualSide, height: perceptualSide)
        let color = rgbaPixels(for: image, width: colorSide, height: colorSide)
        return makeSignature(
            pixels: pixels,
            width: perceptualSide,
            height: perceptualSide,
            colorPixels: color,
            aspectRatio: image.height == 0 ? 1 : Double(image.width) / Double(image.height)
        )
    }

    private static func signature(for image: CIImage, context: CIContext) -> ImageSignature {
        let extent = image.extent
        guard extent.width > 0, extent.height > 0, extent.width.isFinite, extent.height.isFinite else {
            return ImageSignature(rotationHashes: [0], aspectRatio: 1)
        }

        let translated = image.transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
        let pixels = grayscalePixels(
            for: translated,
            context: context,
            width: perceptualSide,
            height: perceptualSide,
            extent: extent
        )
        let colorPixels = rgbaPixels(
            for: translated,
            context: context,
            width: colorSide,
            height: colorSide,
            extent: extent
        )
        return makeSignature(
            pixels: pixels,
            width: perceptualSide,
            height: perceptualSide,
            colorPixels: colorPixels,
            aspectRatio: Double(extent.width / extent.height)
        )
    }

    private static func grayscalePixels(
        for image: CIImage,
        context: CIContext,
        width: Int,
        height: Int,
        extent: CGRect
    ) -> [UInt8] {
        let scaled = image.transformed(by: CGAffineTransform(
            scaleX: CGFloat(width) / extent.width,
            y: CGFloat(height) / extent.height
        ))
        let grayscale = scaled.applyingFilter("CIColorControls", parameters: [
            kCIInputSaturationKey: 0.0,
            kCIInputContrastKey: 1.0
        ])
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        context.render(
            grayscale,
            toBitmap: &rgba,
            rowBytes: width * 4,
            bounds: bounds,
            format: .RGBA8,
            colorSpace: CGColorSpaceCreateDeviceRGB()
        )

        var pixels = [UInt8](repeating: 0, count: width * height)
        for index in pixels.indices {
            let offset = index * 4
            let red = Int(rgba[offset])
            let green = Int(rgba[offset + 1])
            let blue = Int(rgba[offset + 2])
            pixels[index] = UInt8((red * 54 + green * 183 + blue * 19) / 256)
        }
        return pixels
    }

    private static func rgbaPixels(
        for image: CIImage,
        context: CIContext,
        width: Int,
        height: Int,
        extent: CGRect
    ) -> [UInt8] {
        let scaled = image.transformed(by: CGAffineTransform(
            scaleX: CGFloat(width) / extent.width,
            y: CGFloat(height) / extent.height
        ))
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        context.render(
            scaled,
            toBitmap: &rgba,
            rowBytes: width * 4,
            bounds: bounds,
            format: .RGBA8,
            colorSpace: CGColorSpaceCreateDeviceRGB()
        )
        return rgba
    }

    private static func makeSignature(
        pixels: [UInt8],
        width: Int,
        height: Int,
        colorPixels: [UInt8],
        aspectRatio: Double
    ) -> ImageSignature {
        let squarePixels = width == height && width == perceptualSide
            ? pixels
            : downsample(pixels, width: width, height: height, targetWidth: perceptualSide, targetHeight: perceptualSide)
        let rotations = squareRotations(squarePixels, side: perceptualSide)
        let averageHashes = uniqueSortedHashes(rotations.map { averageHash($0, width: perceptualSide, height: perceptualSide) })
        let differenceHashes = uniqueSortedHashes(rotations.map { differenceHash($0, width: perceptualSide, height: perceptualSide) })
        let perceptualHashes = uniqueSortedHashes(rotations.map { perceptualHash($0) })
        return ImageSignature(
            averageRotationHashes: averageHashes,
            differenceRotationHashes: differenceHashes,
            perceptualRotationHashes: perceptualHashes,
            colorHistogram: colorHistogram(fromRGBA: colorPixels),
            lumaStandardDeviation: lumaStandardDeviation(squarePixels),
            aspectRatio: aspectRatio
        )
    }

    static func minimumDistance(_ left: [UInt64], _ right: [UInt64]) -> Int {
        var best = 64
        for lhs in left {
            for rhs in right {
                best = min(best, (lhs ^ rhs).nonzeroBitCount)
            }
        }
        return best
    }

    static func aspectDifference(_ left: Double, _ right: Double) -> Double {
        guard left > 0, right > 0 else { return .infinity }
        let direct = abs(log(left / right))
        let rotated = abs(log((1 / left) / right))
        return min(direct, rotated)
    }

    static func colorDistance(_ left: [UInt8], _ right: [UInt8]) -> Double {
        guard !left.isEmpty, left.count == right.count else { return 0 }
        let total = zip(left, right).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
        return Double(total) / Double(left.count * 255)
    }

    private static func grayscalePixels(for image: CGImage, width: Int, height: Int) -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: width * height)
        let colorSpace = CGColorSpaceCreateDeviceGray()
        let context = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        )
        context?.interpolationQuality = .high
        context?.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return pixels
    }

    private static func rgbaPixels(for image: CGImage, width: Int, height: Int) -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let context = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
        context?.interpolationQuality = .high
        context?.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return pixels
    }

    private static func averageHash(_ pixels: [UInt8], width: Int, height: Int) -> UInt64 {
        let small = downsample(pixels, width: width, height: height, targetWidth: hashSide, targetHeight: hashSide)
        guard !pixels.isEmpty else { return 0 }
        let average = small.reduce(0) { $0 + Int($1) } / small.count
        var hash: UInt64 = 0
        for (index, value) in small.enumerated() where Int(value) >= average {
            hash |= UInt64(1) << UInt64(index)
        }
        return hash
    }

    private static func differenceHash(_ pixels: [UInt8], width: Int, height: Int) -> UInt64 {
        let small = downsample(pixels, width: width, height: height, targetWidth: hashSide + 1, targetHeight: hashSide)
        var hash: UInt64 = 0
        for y in 0..<hashSide {
            for x in 0..<hashSide {
                let index = y * (hashSide + 1) + x
                if small[index] > small[index + 1] {
                    hash |= UInt64(1) << UInt64(y * hashSide + x)
                }
            }
        }
        return hash
    }

    private static func perceptualHash(_ pixels: [UInt8]) -> UInt64 {
        guard pixels.count == perceptualSide * perceptualSide else { return 0 }
        var coefficients = [Double](repeating: 0, count: hashSide * hashSide)
        for u in 0..<hashSide {
            for v in 0..<hashSide {
                var sum = 0.0
                for y in 0..<perceptualSide {
                    let rowOffset = y * perceptualSide
                    let yCos = dctCosines[v][y]
                    for x in 0..<perceptualSide {
                        sum += Double(pixels[rowOffset + x]) * dctCosines[u][x] * yCos
                    }
                }
                let cu = u == 0 ? 1 / sqrt(2.0) : 1
                let cv = v == 0 ? 1 / sqrt(2.0) : 1
                coefficients[v * hashSide + u] = 0.25 * cu * cv * sum
            }
        }

        let acCoefficients = Array(coefficients.dropFirst()).sorted()
        guard let median = acCoefficients[safe: acCoefficients.count / 2] else { return 0 }
        var hash: UInt64 = 0
        for index in 1..<coefficients.count where coefficients[index] >= median {
            hash |= UInt64(1) << UInt64(index - 1)
        }
        return hash
    }

    private static func squareRotations(_ pixels: [UInt8], side: Int) -> [[UInt8]] {
        let once = rotateClockwise(pixels, side: side)
        let twice = rotateClockwise(once, side: side)
        let third = rotateClockwise(twice, side: side)
        return [pixels, once, twice, third]
    }

    private static func rotateClockwise(_ pixels: [UInt8], side: Int) -> [UInt8] {
        var result = [UInt8](repeating: 0, count: side * side)
        for y in 0..<side {
            for x in 0..<side {
                result[x * side + (side - 1 - y)] = pixels[y * side + x]
            }
        }
        return result
    }

    private static func downsample(
        _ pixels: [UInt8],
        width: Int,
        height: Int,
        targetWidth: Int,
        targetHeight: Int
    ) -> [UInt8] {
        guard width > 0, height > 0, targetWidth > 0, targetHeight > 0 else { return [] }
        var result = [UInt8](repeating: 0, count: targetWidth * targetHeight)
        for targetY in 0..<targetHeight {
            let startY = Int(Double(targetY) * Double(height) / Double(targetHeight))
            let endY = max(startY + 1, Int(Double(targetY + 1) * Double(height) / Double(targetHeight)))
            for targetX in 0..<targetWidth {
                let startX = Int(Double(targetX) * Double(width) / Double(targetWidth))
                let endX = max(startX + 1, Int(Double(targetX + 1) * Double(width) / Double(targetWidth)))
                var sum = 0
                var count = 0
                for y in startY..<min(endY, height) {
                    for x in startX..<min(endX, width) {
                        sum += Int(pixels[y * width + x])
                        count += 1
                    }
                }
                result[targetY * targetWidth + targetX] = count == 0 ? 0 : UInt8(sum / count)
            }
        }
        return result
    }

    private static func colorHistogram(fromRGBA pixels: [UInt8]) -> [UInt8] {
        guard !pixels.isEmpty else { return [] }
        var histogram = [Int](repeating: 0, count: 12)
        var pixelCount = 0
        var index = 0
        while index + 2 < pixels.count {
            let red = Int(pixels[index])
            let green = Int(pixels[index + 1])
            let blue = Int(pixels[index + 2])
            histogram[min(3, red / 64)] += 1
            histogram[4 + min(3, green / 64)] += 1
            histogram[8 + min(3, blue / 64)] += 1
            pixelCount += 1
            index += 4
        }
        guard pixelCount > 0 else { return [] }
        return histogram.map { UInt8(min(255, ($0 * 255) / pixelCount)) }
    }

    private static func lumaStandardDeviation(_ pixels: [UInt8]) -> Double {
        guard !pixels.isEmpty else { return 0 }
        let average = Double(pixels.reduce(0) { $0 + Int($1) }) / Double(pixels.count)
        let variance = pixels.reduce(0.0) { partial, value in
            let delta = Double(value) - average
            return partial + delta * delta
        } / Double(pixels.count)
        return sqrt(variance)
    }

    private static func uniqueSortedHashes(_ hashes: [UInt64]) -> [UInt64] {
        Array(Set(hashes)).sorted()
    }
}

private extension Array {
    subscript(safe index: Index) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

enum MediaAnalysisError: LocalizedError {
    case cannotDecode(String)
    case insufficientFrames

    var errorDescription: String? {
        switch self {
        case .cannotDecode(let message): return message
        case .insufficientFrames: return "无法从视频中提取足够的画面"
        }
    }
}

public enum AnalysisHardware {
    public static var isMetalAvailable: Bool {
        PerceptualHasher.isMetalAccelerated
    }
}
