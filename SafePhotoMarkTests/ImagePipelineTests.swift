import CoreGraphics
import XCTest
@testable import SafePhotoMark

final class ImagePipelineTests: XCTestCase {
    func testSolidFillCoversOnlyTheNormalizedRegion() throws {
        let base = try makeImage(width: 100, height: 100, color: .white)
        let region = RedactionRegion(
            tool: .rectangle,
            effect: RedactionEffect(kind: .fill, mosaicPercent: 3, fillColor: .black),
            shape: .rectangle(CGRect(x: 0.20, y: 0.20, width: 0.40, height: 0.40))
        )
        let output = try ImagePipeline.apply(
            base: base,
            blur: nil,
            regions: [region],
            watermark: nil,
            format: .png
        )
        XCTAssertEqual(sample(output, x: 10, y: 10), .white)
        XCTAssertEqual(sample(output, x: 40, y: 40), .black)
        XCTAssertEqual(sample(output, x: 90, y: 90), .white)
    }

    func testWatermarkStaysSharpAfterAFullFrameBlur() throws {
        let base = try makeImage(width: 80, height: 80, color: RGB(0.8, 0.1, 0.1))
        let mask = try makeMask(width: 80, height: 80, white: true)
        let mark = try makeImage(width: 6, height: 6, color: .green)
        let rect = CGRect(x: 37, y: 37, width: 6, height: 6)
        let output = try ImagePipeline.apply(
            base: base,
            blur: ImagePipeline.BlurStep(mask: SendableCGImage(image: mask), radiusPercent: 12),
            regions: [],
            watermark: ImagePipeline.WatermarkStep(
                image: SendableCGImage(image: mark),
                rectTopLeft: rect,
                opacity: 1
            ),
            format: .png
        )
        let center = sample(output, x: 40, y: 40)
        XCTAssertGreaterThan(center.g, 0.85)
        XCTAssertLessThan(center.r, 0.15)
        XCTAssertLessThan(center.b, 0.15)
    }

    func testRedactionIsAppliedBeforeTheWatermark() throws {
        let base = try makeImage(width: 80, height: 80, color: .white)
        let fill = RedactionRegion(
            tool: .rectangle,
            effect: RedactionEffect(kind: .fill, mosaicPercent: 3, fillColor: .black),
            shape: .rectangle(CGRect(x: 0, y: 0, width: 1, height: 1))
        )
        let mark = try makeImage(width: 20, height: 20, color: .green)
        let output = try ImagePipeline.apply(
            base: base,
            blur: nil,
            regions: [fill],
            watermark: ImagePipeline.WatermarkStep(
                image: SendableCGImage(image: mark),
                rectTopLeft: CGRect(x: 30, y: 30, width: 20, height: 20),
                opacity: 1
            ),
            format: .png
        )
        XCTAssertEqual(sample(output, x: 4, y: 4), .black)
        let center = sample(output, x: 40, y: 40)
        XCTAssertGreaterThan(center.g, 0.85)
    }

    func testMosaicBlocksShareAColorInsideTheRegion() throws {
        let base = try makeHorizontalSplit(width: 120, height: 80)
        let region = RedactionRegion(
            tool: .rectangle,
            effect: RedactionEffect(kind: .mosaic, mosaicPercent: 10, fillColor: .black),
            shape: .rectangle(CGRect(x: 0.0, y: 0.0, width: 1.0, height: 1.0))
        )
        let output = try RedactionRenderer.apply(base: base, regions: [region])
        let a = sample(output, x: 4, y: 40)
        let b = sample(output, x: 6, y: 42)
        XCTAssertEqual(a.r, b.r, accuracy: 0.02)
        XCTAssertEqual(a.g, b.g, accuracy: 0.02)
        XCTAssertEqual(a.b, b.b, accuracy: 0.02)
        XCTAssertEqual(output.width, base.width)
        XCTAssertEqual(output.height, base.height)
    }

    func testBlockSizeScalesWithImageSize() {
        let small = RedactionGeometry.blockPixels(percent: 5, imageSize: CGSize(width: 100, height: 80))
        let large = RedactionGeometry.blockPixels(percent: 5, imageSize: CGSize(width: 400, height: 320))
        XCTAssertEqual(small, 4, accuracy: 0.01)
        XCTAssertEqual(large, small * 4, accuracy: 0.01)
    }

    // MARK: - Helpers

    private struct RGB: Equatable {
        var r: CGFloat
        var g: CGFloat
        var b: CGFloat

        static let white = RGB(1, 1, 1)
        static let black = RGB(0, 0, 0)
        static let green = RGB(0, 1, 0)

        init(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) {
            self.r = r
            self.g = g
            self.b = b
        }

        static func == (lhs: RGB, rhs: RGB) -> Bool {
            abs(lhs.r - rhs.r) < 0.03
                && abs(lhs.g - rhs.g) < 0.03
                && abs(lhs.b - rhs.b) < 0.03
        }
    }

    private func makeImage(width: Int, height: Int, color: RGB) throws -> CGImage {
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: srgb,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw ImagePipelineError.cannotCreateImage
        }
        ctx.setFillColor(CGColor(srgbRed: color.r, green: color.g, blue: color.b, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        guard let image = ctx.makeImage() else { throw ImagePipelineError.cannotCreateImage }
        return image
    }

    private func makeMask(width: Int, height: Int, white: Bool) throws -> CGImage {
        let space = CGColorSpaceCreateDeviceGray()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: space,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else {
            throw ImagePipelineError.cannotCreateImage
        }
        ctx.setFillColor(gray: white ? 1 : 0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        guard let image = ctx.makeImage() else { throw ImagePipelineError.cannotCreateImage }
        return image
    }

    private func makeHorizontalSplit(width: Int, height: Int) throws -> CGImage {
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: srgb,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw ImagePipelineError.cannotCreateImage
        }
        ctx.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
        ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: width / 2, y: 0, width: width - width / 2, height: height))
        guard let image = ctx.makeImage() else { throw ImagePipelineError.cannotCreateImage }
        return image
    }

    private func sample(_ image: CGImage, x: Int, y: Int) -> RGB {
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        var pixel = [UInt8](repeating: 0, count: 4)
        let ctx = CGContext(
            data: &pixel,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: srgb,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        // Convert top-left sample coordinates into CG's bottom-left space.
        ctx.translateBy(x: -CGFloat(x), y: -CGFloat(image.height - 1 - y))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return RGB(CGFloat(pixel[0]) / 255, CGFloat(pixel[1]) / 255, CGFloat(pixel[2]) / 255)
    }
}
