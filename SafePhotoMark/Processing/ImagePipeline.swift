import CoreGraphics
import Foundation

/// Fixed 4.0 export / preview pipeline:
/// original → blur (if on) → redaction (if on) → watermark (if on).
/// The watermark is applied last so it stays sharp. Callers must pass the
/// original-resolution (or preview-resolution) pixels, never a screen snapshot.
enum ImagePipeline {
    struct BlurStep: Sendable {
        let mask: SendableCGImage
        let radiusPercent: Double
    }

    struct WatermarkStep: Sendable {
        let image: SendableCGImage
        let rectTopLeft: CGRect
        let opacity: Double
    }

    static func apply(
        base: CGImage,
        blur: BlurStep?,
        regions: [RedactionRegion],
        watermark: WatermarkStep?,
        format: OutputFormat
    ) throws -> CGImage {
        var current = base
        if let blur {
            current = try BackgroundBlur.apply(
                base: current,
                blurMask: blur.mask.image,
                radiusPercent: blur.radiusPercent
            )
        }
        if !regions.isEmpty {
            current = try RedactionRenderer.apply(base: current, regions: regions)
        }
        if let watermark {
            current = try WatermarkCompositor.compose(
                base: current,
                watermark: watermark.image.image,
                rectTopLeft: watermark.rectTopLeft,
                opacity: watermark.opacity,
                format: format
            )
        } else {
            current = try WatermarkCompositor.flattenForExport(base: current, format: format)
        }
        return current
    }
}
