import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

enum ScanFilter: String, CaseIterable, Codable, Identifiable {
    case original, enhance, grayscale, blackAndWhite
    var id: Self { self }
    var label: String {
        switch self {
        case .original: return "Original"
        case .enhance: return "Clean up"
        case .grayscale: return "Grayscale"
        case .blackAndWhite: return "Black & white"
        }
    }
    var symbol: String {
        switch self {
        case .original: return "photo"
        case .enhance: return "wand.and.stars"
        case .grayscale: return "circle.lefthalf.filled"
        case .blackAndWhite: return "circle.righthalf.filled.inverse"
        }
    }
}

struct TextLine: Sendable {
    let text: String
    /// Normalised, origin bottom left.
    let box: CGRect
}

enum ImageProcessor {
    private static let context = CIContext(options: [.cacheIntermediates: false])

    static func thumbnail(_ source: CGImageSource, maxPixel: Int?) -> CGImage? {
        var options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        if let maxPixel { options[kCGImageSourceThumbnailMaxPixelSize] = maxPixel }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// Applies a page's edits: turn, then crop, then filter. The file on disk is never changed.
    static func render(_ page: ScanPage, maxPixel: Int?, cropped: Bool = true) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(page.url as CFURL, nil) else { return nil }
        let input = maxPixel == nil ? CGImageSourceCreateImageAtIndex(source, 0, nil) : thumbnail(source, maxPixel: maxPixel)
        guard let input else { return nil }
        if page.turns == 0, page.filter == .original, page.crop == nil || !cropped { return input }

        var image = CIImage(cgImage: input)
        let orientations: [CGImagePropertyOrientation] = [.up, .right, .down, .left]
        image = image.oriented(orientations[page.turns % 4])
        if cropped, let c = page.crop {
            let e = image.extent
            image = image.cropped(to: CGRect(x: e.minX + c.minX * e.width, y: e.minY + (1 - c.maxY) * e.height,
                                             width: c.width * e.width, height: c.height * e.height).integral.intersection(e))
        }
        let extent = image.extent
        switch page.filter {
        case .original: break
        case .enhance:
            let f = CIFilter.documentEnhancer()
            f.inputImage = image
            f.amount = 1
            image = f.outputImage ?? image
        case .grayscale:
            image = image.applyingFilter("CIPhotoEffectMono")
        case .blackAndWhite:
            let f = CIFilter.colorThresholdOtsu()
            f.inputImage = image.applyingFilter("CIPhotoEffectMono")
            image = f.outputImage ?? image
        }
        return context.createCGImage(image, from: extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
    }

    static func data(_ image: CGImage, type: UTType, dpi: Double, quality: Double = 0.9) -> Data? {
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, type.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: quality,
                                                 kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? out as Data : nil
    }

    /// Re-wraps an image as JPEG so PDFs store it compressed.
    static func jpegBacked(_ image: CGImage, quality: Double) -> CGImage {
        guard let data = data(image, type: .jpeg, dpi: 72, quality: quality),
              let provider = CGDataProvider(data: data as CFData),
              let jpeg = CGImage(jpegDataProviderSource: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { return image }
        return jpeg
    }

    /// Finds the document or photo on the glass. Returns a normalised rect with a top-left origin.
    static func findContent(_ image: CGImage) -> CGRect? {
        let request = VNDetectDocumentSegmentationRequest()
        try? VNImageRequestHandler(cgImage: image).perform([request])
        guard let hit = request.results?.first, hit.confidence > 0.6 else { return nil }
        let xs = [hit.topLeft.x, hit.topRight.x, hit.bottomLeft.x, hit.bottomRight.x]
        let ys = [hit.topLeft.y, hit.topRight.y, hit.bottomLeft.y, hit.bottomRight.y]
        let box = CGRect(x: xs.min()!, y: 1 - ys.max()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
            .intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        guard box.width > 0.05, box.height > 0.05, box.width * box.height < 0.97 else { return nil }
        return box
    }

    static func recognizeText(_ image: CGImage) -> [TextLine] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        try? VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).compactMap { r in
            r.topCandidates(1).first.map { TextLine(text: $0.string, box: r.boundingBox) }
        }
    }
}
