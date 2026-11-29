import AppKit
import Foundation
import ImageIO

enum BatchProcessor {
    /// Process a single photo. Callers should wrap this in an autorelease pool
    /// and avoid running many huge HEIC files in parallel.
    ///
    /// Cancellation is checked before decode, before compose, and before write.
    /// A file that has already been written is not rolled back if the batch is
    /// cancelled afterwards.
    static func processOne(
        source: URL,
        destination: URL,
        format: OutputFormat,
        watermark: WatermarkPayload?,
        settings: ExportSettings,
        placement: WatermarkPlacement?,
        regions: [RedactionRegion] = [],
        isCancelled: @escaping () -> Bool = { Task.isCancelled }
    ) throws -> URL {
        func throwIfCancelled() throws {
            if Task.isCancelled || isCancelled() {
                throw ImagePipelineError.cancelled
            }
        }

        try throwIfCancelled()
        // Export path: skip flattenToSRGB; the pipeline redraws into sRGB.
        let decoded = try ImageDecoder.decodeRaw(url: source)
        let current = decoded.cgImage

        try throwIfCancelled()
        var blurStep: ImagePipeline.BlurStep?
        if settings.blurEnabled {
            let mask = try BackgroundBlur.makeBlurMask(for: current)
            blurStep = ImagePipeline.BlurStep(
                mask: SendableCGImage(image: mask),
                radiusPercent: settings.blurRadiusPercent
            )
        }

        try throwIfCancelled()
        let appliedRegions = settings.redactionEnabled ? regions : []

        var watermarkStep: ImagePipeline.WatermarkStep?
        if settings.watermarkEnabled, let watermark {
            let canvas = CGSize(width: current.width, height: current.height)
            let markSize = WatermarkCompositor.markSize(
                canvas: canvas,
                percent: settings.sizePercent,
                aspect: watermark.aspectRatio
            )
            let markImage = try watermark.cgImage(targetWidth: markSize.width)
            var rng = SystemRandomNumberGenerator()
            let rect = WatermarkCompositor.resolvePlacement(
                canvas: canvas,
                mark: markSize,
                position: settings.position,
                random: settings.watermarkMode.placesRandomly,
                existing: placement,
                rng: &rng
            ).rect
            watermarkStep = ImagePipeline.WatermarkStep(
                image: SendableCGImage(image: markImage),
                rectTopLeft: rect,
                opacity: settings.opacity
            )
        }

        try throwIfCancelled()
        let composed = try ImagePipeline.apply(
            base: current,
            blur: blurStep,
            regions: appliedRegions,
            watermark: watermarkStep,
            format: format
        )

        try throwIfCancelled()
        if destination.standardizedFileURL.resolvingSymlinksInPath()
            == source.standardizedFileURL.resolvingSymlinksInPath() {
            throw ImagePipelineError.cannotWrite(L10n.string(.refuseOverwrite))
        }

        try ImageExporter.export(
            image: composed,
            to: destination,
            format: format,
            quality: settings.quality,
            stripMetadata: settings.stripMetadata,
            source: source
        )
        return destination
    }
}

enum ThumbnailLoader {
    static let defaultMaxPixel = 96

    static func load(url: URL, maxPixel: Int = ThumbnailLoader.defaultMaxPixel) -> NSImage? {
        guard let cgImage = loadCGImage(url: url, maxPixel: maxPixel) else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
    }

    static func loadCGImage(url: URL, maxPixel: Int = ThumbnailLoader.defaultMaxPixel) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetCount(source) > 0,
              let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else {
            return nil
        }
        return cgImage
    }
}
