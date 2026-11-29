import CoreGraphics
import XCTest
@testable import SafePhotoMark

final class RedactionHistoryTests: XCTestCase {
    func testUndoRedoAndClear() {
        var history = RedactionHistory()
        XCTAssertTrue(history.isEmpty)
        XCTAssertFalse(history.canUndo)
        XCTAssertFalse(history.canRedo)

        let first = RedactionRegion(tool: .rectangle, effect: .default, shape: .rectangle(CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.2)))
        let second = RedactionRegion(tool: .circle, effect: .default, shape: .ellipse(CGRect(x: 0.5, y: 0.5, width: 0.2, height: 0.2)))
        history.append(first)
        history.append(second)
        XCTAssertEqual(history.regions.count, 2)
        XCTAssertTrue(history.canUndo)

        XCTAssertTrue(history.undo())
        XCTAssertEqual(history.regions.map(\.id), [first.id])
        XCTAssertTrue(history.canRedo)

        XCTAssertTrue(history.redo())
        XCTAssertEqual(history.regions.map(\.id), [first.id, second.id])

        history.clear()
        XCTAssertTrue(history.isEmpty)
        XCTAssertTrue(history.undo())
        XCTAssertEqual(history.regions.count, 2)

        history.remove(id: first.id)
        XCTAssertEqual(history.regions.map(\.id), [second.id])
    }

    func testTransactionGroupsLiveEditsIntoOneUndoStep() {
        var history = RedactionHistory()
        let id = UUID()
        var region = RedactionRegion(
            id: id,
            tool: .rectangle,
            effect: .default,
            shape: .rectangle(CGRect(x: 0.1, y: 0.1, width: 0.1, height: 0.1))
        )
        history.beginTransaction()
        history.appendDraft(region)
        region.shape = .rectangle(CGRect(x: 0.1, y: 0.1, width: 0.4, height: 0.4))
        history.replaceInPlace(region)
        XCTAssertEqual(history.regions.count, 1)
        XCTAssertTrue(history.canUndo)
        XCTAssertFalse(history.canRedo)

        history.undo()
        XCTAssertTrue(history.regions.isEmpty)
        history.redo()
        XCTAssertEqual(Double(history.regions.first?.shape.boundingRect.width ?? -1), 0.4, accuracy: 0.0001)
    }

    func testAppendManyIsASingleUndoStep() {
        var history = RedactionHistory()
        let regions = (0..<3).map { index in
            RedactionRegion(
                tool: .rectangle,
                effect: .default,
                shape: .rectangle(CGRect(x: Double(index) * 0.2, y: 0.1, width: 0.15, height: 0.15))
            )
        }
        history.append(contentsOf: regions)
        XCTAssertEqual(history.regions.count, 3)
        history.undo()
        XCTAssertTrue(history.isEmpty)
    }
}

final class RedactionGeometryTests: XCTestCase {
    func testVisionRectIsFlippedAndPadded() {
        // Vision: origin bottom-left, a 0.20-wide face whose bottom is at y=0.20
        // so its top-left origin in top-left space is y = 1 - 0.20 - 0.25 = 0.55
        let vision = CGRect(x: 0.20, y: 0.20, width: 0.20, height: 0.25)
        let padded = RedactionGeometry.paddedTopLeftRect(fromVisionNormalized: vision, paddingFactor: 0.25)
        XCTAssertEqual(padded.minX, 0.20 - 0.20 * 0.25, accuracy: 0.0001)
        XCTAssertEqual(padded.width, 0.20 * 1.5, accuracy: 0.0001)
        XCTAssertEqual(padded.minY, 0.55 - 0.25 * 0.25, accuracy: 0.0001)
        XCTAssertEqual(padded.height, 0.25 * 1.5, accuracy: 0.0001)
    }

    func testPaddingClampsToUnitSquare() {
        let vision = CGRect(x: 0, y: 0, width: 0.2, height: 0.2)
        let padded = RedactionGeometry.paddedTopLeftRect(fromVisionNormalized: vision, paddingFactor: 0.5)
        XCTAssertGreaterThanOrEqual(padded.minX, 0)
        XCTAssertGreaterThanOrEqual(padded.minY, 0)
        XCTAssertLessThanOrEqual(padded.maxX, 1)
        XCTAssertLessThanOrEqual(padded.maxY, 1)
    }

    func testPixelScalingIsProportional() {
        let normalized = CGRect(x: 0.10, y: 0.20, width: 0.25, height: 0.50)
        let small = RedactionGeometry.pixelRect(normalized: normalized, imageSize: CGSize(width: 100, height: 80))
        let large = RedactionGeometry.pixelRect(normalized: normalized, imageSize: CGSize(width: 400, height: 320))
        XCTAssertEqual(small.origin.x, 10, accuracy: 0.001)
        XCTAssertEqual(small.origin.y, 16, accuracy: 0.001)
        XCTAssertEqual(small.width, 25, accuracy: 0.001)
        XCTAssertEqual(small.height, 40, accuracy: 0.001)
        XCTAssertEqual(large.origin.x, small.origin.x * 4, accuracy: 0.001)
        XCTAssertEqual(large.origin.y, small.origin.y * 4, accuracy: 0.001)
        XCTAssertEqual(large.width, small.width * 4, accuracy: 0.001)
        XCTAssertEqual(large.height, small.height * 4, accuracy: 0.001)
    }

    func testLockCircleUsesTheLargerAxis() {
        let start = CGPoint(x: 0.2, y: 0.2)
        let end = CGPoint(x: 0.5, y: 0.3)
        let locked = RedactionGeometry.rect(from: start, to: end, lockCircle: true)
        XCTAssertEqual(locked.width, locked.height, accuracy: 0.0001)
        XCTAssertEqual(locked.width, 0.3, accuracy: 0.0001)
        let free = RedactionGeometry.rect(from: start, to: end, lockCircle: false)
        XCTAssertEqual(free.width, 0.3, accuracy: 0.0001)
        XCTAssertEqual(free.height, 0.1, accuracy: 0.0001)
    }

    func testShapeTranslationAndClamp() {
        let moved = RedactionShape.rectangle(CGRect(x: 0.8, y: 0.8, width: 0.3, height: 0.3))
            .translated(by: CGPoint(x: 0.1, y: 0.1))
        let clamped = RedactionGeometry.clampNormalized(moved.boundingRect)
        XCTAssertEqual(clamped.maxX, 1, accuracy: 0.0001)
        XCTAssertEqual(clamped.maxY, 1, accuracy: 0.0001)
        XCTAssertEqual(clamped.minX, 0.9, accuracy: 0.0001)
    }
}
