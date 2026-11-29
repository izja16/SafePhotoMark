import AppKit
import CoreGraphics
import Foundation
import SwiftUI

enum PreviewInteractionMode: String, CaseIterable, Identifiable, Sendable, Hashable {
    case redact
    case watermark

    var id: String { rawValue }
}

enum RedactionTool: String, CaseIterable, Identifiable, Sendable, Hashable, Codable {
    case brush
    case rectangle
    case circle

    var id: String { rawValue }

    var title: String {
        switch self {
        case .brush: return L10n.string(.toolBrush)
        case .rectangle: return L10n.string(.toolRectangle)
        case .circle: return L10n.string(.toolCircle)
        }
    }
}

enum RedactionEffectKind: String, CaseIterable, Identifiable, Sendable, Hashable, Codable {
    case mosaic
    case fill

    var id: String { rawValue }

    var title: String {
        switch self {
        case .mosaic: return L10n.string(.effectMosaic)
        case .fill: return L10n.string(.effectFill)
        }
    }
}

/// Opaque sRGB color. Alpha is always 1 — redaction fills are never transparent.
struct OpaqueColor: Equatable, Sendable, Hashable, Codable {
    var red: Double
    var green: Double
    var blue: Double

    static let black = OpaqueColor(red: 0, green: 0, blue: 0)
    static let white = OpaqueColor(red: 1, green: 1, blue: 1)
    static let gray = OpaqueColor(red: 0.5, green: 0.5, blue: 0.5)

    var cgColor: CGColor {
        CGColor(
            srgbRed: min(max(red, 0), 1),
            green: min(max(green, 0), 1),
            blue: min(max(blue, 0), 1),
            alpha: 1
        )
    }

    var nsColor: NSColor {
        NSColor(
            srgbRed: min(max(red, 0), 1),
            green: min(max(green, 0), 1),
            blue: min(max(blue, 0), 1),
            alpha: 1
        )
    }

    var swiftUIColor: Color { Color(nsColor: nsColor) }

    init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    init(_ color: Color) {
        let ns = NSColor(color)
        let rgb = ns.usingColorSpace(.sRGB) ?? ns
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        rgb.getRed(&r, green: &g, blue: &b, alpha: &a)
        self.red = Double(r)
        self.green = Double(g)
        self.blue = Double(b)
    }
}

struct RedactionEffect: Equatable, Sendable, Codable {
    var kind: RedactionEffectKind
    /// Mosaic block size as a percentage of the image's shorter side.
    var mosaicPercent: Double
    var fillColor: OpaqueColor

    static let `default` = RedactionEffect(
        kind: .mosaic,
        mosaicPercent: RedactionSettings.defaultMosaicPercent,
        fillColor: .black
    )

    var mosaicPercentClamped: Double {
        min(max(mosaicPercent, RedactionSettings.mosaicPercentRange.lowerBound),
            RedactionSettings.mosaicPercentRange.upperBound)
    }
}

enum RedactionShape: Equatable, Sendable, Codable {
    /// Stroke points are normalized (0...1) in top-left image space.
    /// `widthPercent` is the stroke width as a percentage of the shorter side.
    case brush(points: [CGPoint], widthPercent: Double)
    /// Normalized bounding rectangle in top-left image space.
    case rectangle(CGRect)
    /// Normalized bounding rectangle of an ellipse in top-left image space.
    case ellipse(CGRect)

    var boundingRect: CGRect {
        switch self {
        case .brush(let points, let widthPercent):
            guard !points.isEmpty else { return .zero }
            var minX = points[0].x
            var minY = points[0].y
            var maxX = points[0].x
            var maxY = points[0].y
            for point in points.dropFirst() {
                minX = min(minX, point.x)
                minY = min(minY, point.y)
                maxX = max(maxX, point.x)
                maxY = max(maxY, point.y)
            }
            let pad = widthPercent / 200.0
            return CGRect(x: minX - pad, y: minY - pad, width: (maxX - minX) + pad * 2, height: (maxY - minY) + pad * 2)
        case .rectangle(let rect), .ellipse(let rect):
            return rect.standardized
        }
    }

    func translated(by delta: CGPoint) -> RedactionShape {
        switch self {
        case .brush(let points, let widthPercent):
            return .brush(points: points.map { CGPoint(x: $0.x + delta.x, y: $0.y + delta.y) }, widthPercent: widthPercent)
        case .rectangle(let rect):
            return .rectangle(rect.offsetBy(dx: delta.x, dy: delta.y))
        case .ellipse(let rect):
            return .ellipse(rect.offsetBy(dx: delta.x, dy: delta.y))
        }
    }
}

struct RedactionRegion: Identifiable, Equatable, Sendable, Codable {
    var id: UUID
    var tool: RedactionTool
    var effect: RedactionEffect
    var shape: RedactionShape

    init(
        id: UUID = UUID(),
        tool: RedactionTool,
        effect: RedactionEffect,
        shape: RedactionShape
    ) {
        self.id = id
        self.tool = tool
        self.effect = effect
        self.shape = shape
    }
}

/// Snapshot-based undo stack for one photo's redaction regions.
struct RedactionHistory: Equatable, Sendable {
    private(set) var regions: [RedactionRegion] = []
    private var past: [[RedactionRegion]] = []
    private var future: [[RedactionRegion]] = []

    var canUndo: Bool { !past.isEmpty }
    var canRedo: Bool { !future.isEmpty }
    var isEmpty: Bool { regions.isEmpty }

    /// Pushes the current state, then installs `regions`.
    mutating func commit(_ newRegions: [RedactionRegion]) {
        past.append(regions)
        future.removeAll()
        regions = newRegions
    }

    mutating func append(_ region: RedactionRegion) {
        commit(regions + [region])
    }

    mutating func append(contentsOf newRegions: [RedactionRegion]) {
        guard !newRegions.isEmpty else { return }
        commit(regions + newRegions)
    }

    /// Replaces a region in the current (uncommitted) draft. Used during a live
    /// drag; call `beginTransaction` first so the pre-drag state is undoable.
    mutating func replaceInPlace(_ region: RedactionRegion) {
        guard let index = regions.firstIndex(where: { $0.id == region.id }) else { return }
        regions[index] = region
    }

    /// Snapshots the current regions so later `replaceInPlace` / `appendDraft`
    /// work can be undone as a single step. No-op if a transaction is already open.
    mutating func beginTransaction() {
        past.append(regions)
        future.removeAll()
    }

    mutating func appendDraft(_ region: RedactionRegion) {
        regions.append(region)
    }

    /// Drops an empty transaction opened for a drag that never produced a region.
    mutating func cancelEmptyTransaction(startingCount: Int) {
        guard regions.count == startingCount, let last = past.popLast(), last == regions else { return }
    }

    mutating func remove(id: RedactionRegion.ID) {
        guard regions.contains(where: { $0.id == id }) else { return }
        commit(regions.filter { $0.id != id })
    }

    mutating func clear() {
        guard !regions.isEmpty else { return }
        commit([])
    }

    @discardableResult
    mutating func undo() -> Bool {
        guard let previous = past.popLast() else { return false }
        future.append(regions)
        regions = previous
        return true
    }

    @discardableResult
    mutating func redo() -> Bool {
        guard let next = future.popLast() else { return false }
        past.append(regions)
        regions = next
        return true
    }

    /// Reverts the latest transaction without leaving it on the redo stack.
    /// Used when a click was mistaken for a drag.
    mutating func discardTransaction() {
        guard let previous = past.popLast() else { return }
        regions = previous
    }
}

enum BlurSettings {
    static let radiusPercentRange: ClosedRange<Double> = 0.5 ... 12
    static let defaultRadiusPercent: Double = 3
}

enum RedactionSettings {
    static let mosaicPercentRange: ClosedRange<Double> = 1 ... 15
    static let defaultMosaicPercent: Double = 3
    static let brushPercentRange: ClosedRange<Double> = 0.5 ... 12
    static let defaultBrushPercent: Double = 2.5
    /// Extra margin around a detected face, as a fraction of the face rectangle.
    static let facePaddingFactor: CGFloat = 0.25
}

enum RedactionGeometry {
    /// Normalized point clamped to the unit square.
    static func clampNormalized(_ point: CGPoint) -> CGPoint {
        CGPoint(x: min(max(point.x, 0), 1), y: min(max(point.y, 0), 1))
    }

    static func clampNormalized(_ rect: CGRect) -> CGRect {
        let standardized = rect.standardized
        let x = min(max(standardized.origin.x, 0), 1)
        let y = min(max(standardized.origin.y, 0), 1)
        let maxX = min(max(standardized.origin.x + standardized.width, 0), 1)
        let maxY = min(max(standardized.origin.y + standardized.height, 0), 1)
        return CGRect(x: x, y: y, width: max(0, maxX - x), height: max(0, maxY - y))
    }

    /// Vision face rectangles use a bottom-left origin. Returns a padded,
    /// clamped rectangle in top-left normalized image space.
    static func paddedTopLeftRect(
        fromVisionNormalized rect: CGRect,
        paddingFactor: CGFloat = RedactionSettings.facePaddingFactor
    ) -> CGRect {
        let standardized = rect.standardized
        let topLeft = CGRect(
            x: standardized.origin.x,
            y: 1 - standardized.origin.y - standardized.height,
            width: standardized.width,
            height: standardized.height
        )
        let padX = topLeft.width * paddingFactor
        let padY = topLeft.height * paddingFactor
        let padded = topLeft.insetBy(dx: -padX, dy: -padY)
        return clampNormalized(padded)
    }

    static func pixelRect(normalized: CGRect, imageSize: CGSize) -> CGRect {
        CGRect(
            x: normalized.origin.x * imageSize.width,
            y: normalized.origin.y * imageSize.height,
            width: normalized.width * imageSize.width,
            height: normalized.height * imageSize.height
        )
    }

    static func pixelPoint(normalized: CGPoint, imageSize: CGSize) -> CGPoint {
        CGPoint(x: normalized.x * imageSize.width, y: normalized.y * imageSize.height)
    }

    static func shorterSide(_ size: CGSize) -> CGFloat {
        min(size.width, size.height)
    }

    /// Converts a corner-drag into a true circle bounding box when `lockCircle`
    /// is set, using the larger axis so the shape can grow freely.
    static func rect(from start: CGPoint, to end: CGPoint, lockCircle: Bool) -> CGRect {
        if lockCircle {
            let dx = end.x - start.x
            let dy = end.y - start.y
            let side = max(abs(dx), abs(dy))
            let endX = start.x + side * (dx < 0 ? -1 : 1)
            let endY = start.y + side * (dy < 0 ? -1 : 1)
            return clampNormalized(CGRect(x: start.x, y: start.y, width: endX - start.x, height: endY - start.y))
        }
        return clampNormalized(CGRect(x: start.x, y: start.y, width: end.x - start.x, height: end.y - start.y))
    }

    static func blockPixels(percent: Double, imageSize: CGSize) -> CGFloat {
        let clamped = min(max(percent, RedactionSettings.mosaicPercentRange.lowerBound),
                          RedactionSettings.mosaicPercentRange.upperBound)
        return max(2, shorterSide(imageSize) * CGFloat(clamped / 100))
    }

    static func brushPixels(percent: Double, imageSize: CGSize) -> CGFloat {
        let clamped = min(max(percent, RedactionSettings.brushPercentRange.lowerBound),
                          RedactionSettings.brushPercentRange.upperBound)
        return max(1, shorterSide(imageSize) * CGFloat(clamped / 100))
    }

    static func blurRadiusPixels(percent: Double, imageSize: CGSize) -> CGFloat {
        let clamped = min(max(percent, BlurSettings.radiusPercentRange.lowerBound),
                          BlurSettings.radiusPercentRange.upperBound)
        return max(1, shorterSide(imageSize) * CGFloat(clamped / 100))
    }
}
