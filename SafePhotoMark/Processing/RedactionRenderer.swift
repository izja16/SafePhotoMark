import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

/// Applies redaction regions at an arbitrary image resolution. Geometry is
/// stored in normalized top-left image space and scaled here, so the preview
/// and the full-resolution export share one data model.
enum RedactionRenderer {
    static func apply(base: CGImage, regions: [RedactionRegion]) throws -> CGImage {
        guard !regions.isEmpty else { return base }
        var current = base
        for region in regions {
            current = try apply(base: current, region: region)
        }
        return current
    }

    static func apply(base: CGImage, region: RedactionRegion) throws -> CGImage {
        switch region.effect.kind {
        case .fill:
            return try fill(base: base, region: region)
        case .mosaic:
            return try pixellate(base: base, region: region)
        }
    }

    static func path(for shape: RedactionShape, imageSize: CGSize, flippedToCG: Bool) -> CGPath {
        let path = CGMutablePath()
        switch shape {
        case .brush(let points, let widthPercent):
            let width = RedactionGeometry.brushPixels(percent: widthPercent, imageSize: imageSize)
            guard let first = points.first else { return path }
            var converted = points.map { convert($0, imageSize: imageSize, flippedToCG: flippedToCG) }
            if converted.count == 1 {
                let center = converted[0]
                path.addEllipse(in: CGRect(
                    x: center.x - width / 2,
                    y: center.y - width / 2,
                    width: width,
                    height: width
                ))
                return path
            }
            // Stroke is built by the caller with this path as the centerline.
            path.move(to: converted[0])
            for point in converted.dropFirst() {
                path.addLine(to: point)
            }
            _ = first
            _ = width
        case .rectangle(let rect):
            path.addRect(convert(rect, imageSize: imageSize, flippedToCG: flippedToCG))
        case .ellipse(let rect):
            path.addEllipse(in: convert(rect, imageSize: imageSize, flippedToCG: flippedToCG))
        }
        return path
    }

    static func strokeWidth(for shape: RedactionShape, imageSize: CGSize) -> CGFloat? {
        if case .brush(_, let widthPercent) = shape {
            return RedactionGeometry.brushPixels(percent: widthPercent, imageSize: imageSize)
        }
        return nil
    }

    private static func fill(base: CGImage, region: RedactionRegion) throws -> CGImage {
        let width = base.width
        let height = base.height
        let size = CGSize(width: width, height: height)
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        let alphaInfo = ImageAlpha.isOpaque(base)
            ? CGImageAlphaInfo.noneSkipLast.rawValue
            : CGImageAlphaInfo.premultipliedLast.rawValue
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: srgb,
            bitmapInfo: alphaInfo
        ) else {
            throw ImagePipelineError.cannotConvertColorSpace
        }
        ctx.interpolationQuality = .high
        ctx.draw(base, in: CGRect(x: 0, y: 0, width: width, height: height))
        ctx.setFillColor(region.effect.fillColor.cgColor)
        ctx.setStrokeColor(region.effect.fillColor.cgColor)
        addClip(ctx, shape: region.shape, imageSize: size)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        guard let image = ctx.makeImage() else {
            throw ImagePipelineError.cannotCreateImage
        }
        return image
    }

    private static func pixellate(base: CGImage, region: RedactionRegion) throws -> CGImage {
        let canvas = CGRect(x: 0, y: 0, width: base.width, height: base.height)
        let size = canvas.size
        let input = CIImage(cgImage: base)
        let scale = RedactionGeometry.blockPixels(percent: region.effect.mosaicPercentClamped, imageSize: size)

        let pixellate = CIFilter.pixellate()
        pixellate.inputImage = input
        pixellate.center = CGPoint(x: canvas.midX, y: canvas.midY)
        pixellate.scale = Float(scale)
        guard let mosaicked = pixellate.outputImage?.cropped(to: canvas) else {
            throw ImagePipelineError.cannotCreateImage
        }

        guard let mask = renderMask(shape: region.shape, imageSize: size) else {
            throw ImagePipelineError.cannotCreateImage
        }

        let blend = CIFilter.blendWithMask()
        blend.inputImage = mosaicked
        blend.backgroundImage = input
        blend.maskImage = CIImage(cgImage: mask)
        guard let output = blend.outputImage?.cropped(to: canvas),
              let cgImage = BackgroundBlur.ciContext.createCGImage(output, from: canvas)
        else {
            throw ImagePipelineError.cannotCreateImage
        }
        return cgImage
    }

    /// White where the region covers the image, black elsewhere, in Core Image's
    /// bottom-left orientation.
    static func renderMask(shape: RedactionShape, imageSize: CGSize) -> CGImage? {
        let width = max(1, Int(imageSize.width.rounded()))
        let height = max(1, Int(imageSize.height.rounded()))
        let colorSpace = CGColorSpaceCreateDeviceGray()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else {
            return nil
        }
        ctx.setFillColor(gray: 0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.setStrokeColor(gray: 1, alpha: 1)
        addClip(ctx, shape: shape, imageSize: CGSize(width: width, height: height))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()
    }

    private static func addClip(_ ctx: CGContext, shape: RedactionShape, imageSize: CGSize) {
        let cgPath = path(for: shape, imageSize: imageSize, flippedToCG: true)
        if let stroke = strokeWidth(for: shape, imageSize: imageSize), case .brush(let points, _) = shape, points.count != 1 {
            ctx.setLineWidth(stroke)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.addPath(cgPath)
            ctx.replacePathWithStrokedPath()
            ctx.clip()
        } else {
            ctx.addPath(cgPath)
            ctx.clip()
        }
    }

    private static func convert(_ point: CGPoint, imageSize: CGSize, flippedToCG: Bool) -> CGPoint {
        let pixel = RedactionGeometry.pixelPoint(normalized: point, imageSize: imageSize)
        if flippedToCG {
            return CGPoint(x: pixel.x, y: imageSize.height - pixel.y)
        }
        return pixel
    }

    private static func convert(_ rect: CGRect, imageSize: CGSize, flippedToCG: Bool) -> CGRect {
        let pixel = RedactionGeometry.pixelRect(normalized: rect.standardized, imageSize: imageSize)
        if flippedToCG {
            return CGRect(
                x: pixel.origin.x,
                y: imageSize.height - pixel.origin.y - pixel.height,
                width: pixel.width,
                height: pixel.height
            )
        }
        return pixel
    }
}
