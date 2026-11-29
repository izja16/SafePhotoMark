import CoreGraphics
import Foundation
import Vision

/// On-device face detection. Detections are returned as padded rectangles in
/// top-left normalized image space so they can be dropped straight into the
/// per-photo redaction undo stack.
enum FaceDetector {
    static func detect(in image: CGImage) throws -> [CGRect] {
        let request = VNDetectFaceRectanglesRequest()
        let handler = VNImageRequestHandler(cgImage: image, orientation: .up, options: [:])
        try handler.perform([request])
        let observations = request.results ?? []
        return observations.map { observation in
            RedactionGeometry.paddedTopLeftRect(fromVisionNormalized: observation.boundingBox)
        }
        .filter { $0.width > 0 && $0.height > 0 }
    }

    static func regions(
        in image: CGImage,
        effect: RedactionEffect
    ) throws -> [RedactionRegion] {
        try detect(in: image).map { rect in
            RedactionRegion(
                tool: .rectangle,
                effect: effect,
                shape: .rectangle(rect)
            )
        }
    }
}
