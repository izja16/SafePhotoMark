import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import Vision

/// System-native foreground lift + masked Gaussian blur.
/// Uses Vision's class-agnostic foreground instance mask and, when available,
/// accurate person segmentation to improve hair. No third-party models, no
/// network, no depth, and no true bokeh.
enum BackgroundBlur {
    static let ciContext: CIContext = {
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        return CIContext(options: [
            .workingColorSpace: srgb,
            .outputColorSpace: srgb,
            .useSoftwareRenderer: false
        ])
    }()

    /// Builds a **blur** mask (white = blur the background, black = keep the
    /// foreground sharp) at the source image's resolution.
    static func makeBlurMask(for image: CGImage) throws -> CGImage {
        let handler = VNImageRequestHandler(cgImage: image, orientation: .up, options: [:])
        let foregroundRequest = VNGenerateForegroundInstanceMaskRequest()
        let personRequest = VNGeneratePersonSegmentationRequest()
        personRequest.qualityLevel = .accurate
        personRequest.outputPixelFormat = kCVPixelFormatType_OneComponent8

        try handler.perform([foregroundRequest, personRequest])

        var foreground = CIImage()
        var hasForeground = false

        if let observation = foregroundRequest.results?.first,
           !observation.allInstances.isEmpty,
           let buffer = try? observation.generateScaledMaskForImage(
            forInstances: observation.allInstances,
            from: handler
           ) {
            foreground = CIImage(cvPixelBuffer: buffer)
            hasForeground = true
        }

        if let person = personRequest.results?.first {
            var personImage = CIImage(cvPixelBuffer: person.pixelBuffer)
            let size = CGSize(width: image.width, height: image.height)
            if personImage.extent.width > 0, personImage.extent.height > 0 {
                personImage = personImage.transformed(
                    by: CGAffineTransform(
                        translationX: -personImage.extent.origin.x,
                        y: -personImage.extent.origin.y
                    )
                )
                let scaleX = size.width / personImage.extent.width
                let scaleY = size.height / personImage.extent.height
                personImage = personImage
                    .transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))
                    .cropped(to: CGRect(origin: .zero, size: size))
                if hasForeground {
                    let union = CIFilter.maximumCompositing()
                    union.inputImage = matchedExtent(foreground, to: size)
                    union.backgroundImage = personImage
                    foreground = union.outputImage ?? personImage
                } else {
                    foreground = personImage
                    hasForeground = true
                }
            }
        }

        let canvas = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let blurMask: CIImage
        if hasForeground {
            let inverted = CIFilter.colorInvert()
            inverted.inputImage = matchedExtent(foreground, to: canvas.size)
            blurMask = inverted.outputImage ?? CIImage(color: CIColor.white).cropped(to: canvas)
        } else {
            // Nothing salient: treat the whole frame as background.
            blurMask = CIImage(color: CIColor.white).cropped(to: canvas)
        }

        guard let cgImage = ciContext.createCGImage(blurMask, from: canvas) else {
            throw ImagePipelineError.cannotCreateImage
        }
        return cgImage
    }

    /// Applies `CIMaskedVariableBlur` with a radius proportional to the shorter
    /// side, so preview and full-resolution export stay visually consistent.
    static func apply(base: CGImage, blurMask: CGImage, radiusPercent: Double) throws -> CGImage {
        let canvas = CGRect(x: 0, y: 0, width: base.width, height: base.height)
        let input = CIImage(cgImage: base)
        var mask = CIImage(cgImage: blurMask)
        if mask.extent.size != canvas.size {
            let scaleX = canvas.width / max(mask.extent.width, 1)
            let scaleY = canvas.height / max(mask.extent.height, 1)
            mask = mask
                .transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))
                .cropped(to: canvas)
        }

        let filter = CIFilter.maskedVariableBlur()
        filter.inputImage = input
        filter.mask = mask
        filter.radius = Float(RedactionGeometry.blurRadiusPixels(percent: radiusPercent, imageSize: canvas.size))

        guard let output = filter.outputImage?.cropped(to: canvas),
              let cgImage = ciContext.createCGImage(output, from: canvas)
        else {
            throw ImagePipelineError.cannotCreateImage
        }
        return cgImage
    }

    private static func matchedExtent(_ image: CIImage, to size: CGSize) -> CIImage {
        let canvas = CGRect(origin: .zero, size: size)
        if image.extent.size == size { return image.cropped(to: canvas) }
        guard image.extent.width > 0, image.extent.height > 0 else {
            return CIImage(color: CIColor.black).cropped(to: canvas)
        }
        let scaleX = size.width / image.extent.width
        let scaleY = size.height / image.extent.height
        return image
            .transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))
            .cropped(to: canvas)
    }
}
