import AppKit
import SwiftUI

/// Gesture layer for the preview: draw, select, move, and resize redaction
/// regions in normalized image space. The baked mosaic / fill lives in the
/// preview bitmap; this view only draws guides and handles.
struct RedactionCanvas: View {
    @EnvironmentObject private var model: AppModel
    let display: CGRect
    let imageSize: CGSize

    @State private var liveRegion: RedactionRegion?
    @State private var activeGesture: ActiveGesture?
    @State private var hoverCursor: NSCursor?

    private enum ActiveGesture {
        case draw(id: UUID, start: CGPoint, startingCount: Int)
        case move(id: UUID, original: RedactionShape, start: CGPoint)
        case resize(id: UUID, original: CGRect, handle: CornerHandle, isEllipse: Bool)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
                .contentShape(Rectangle())
                .gesture(canvasGesture)
                .onHover { hovering in
                    if !hovering, hoverCursor != nil {
                        hoverCursor = nil
                        NSCursor.pop()
                    }
                }
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let location):
                        updateCursor(at: location)
                    case .ended:
                        if hoverCursor != nil {
                            hoverCursor = nil
                            NSCursor.pop()
                        }
                    }
                }

            ForEach(visibleRegions) { region in
                regionOverlay(region, isLive: false)
            }
            if let liveRegion {
                regionOverlay(liveRegion, isLive: true)
            }
        }
        .frame(width: display.width, height: display.height)
        .position(x: display.midX, y: display.midY)
        .allowsHitTesting(model.usesRedactionGestures)
    }

    private var visibleRegions: [RedactionRegion] {
        model.selectedRedaction?.regions ?? []
    }

    @ViewBuilder
    private func regionOverlay(_ region: RedactionRegion, isLive: Bool) -> some View {
        let frame = displayRect(for: region.shape)
        let selected = region.id == model.selectedRegionID || isLive
        Rectangle()
            .fill(Color.clear)
            .frame(width: max(frame.width, 1), height: max(frame.height, 1))
            .overlay(
                outline(for: region.shape, in: frame.size, selected: selected)
            )
            .position(x: frame.midX, y: frame.midY)
            .allowsHitTesting(false)

        if selected, isRectLike(region.shape) {
            ForEach(CornerHandle.allCases, id: \.self) { handle in
                Circle()
                    .fill(Color.white)
                    .overlay(Circle().stroke(Color.accentColor, lineWidth: 1))
                    .frame(width: 8, height: 8)
                    .position(handlePoint(handle, in: frame))
                    .allowsHitTesting(false)
            }
        }
    }

    private func outline(for shape: RedactionShape, in size: CGSize, selected: Bool) -> some View {
        let color = selected ? Color.accentColor : Color.white.opacity(0.85)
        let width: CGFloat = selected ? 1.5 : 1
        return Group {
            switch shape {
            case .ellipse:
                Ellipse()
                    .stroke(color, style: StrokeStyle(lineWidth: width, dash: selected ? [] : [5, 3]))
                    .shadow(color: .black.opacity(0.4), radius: 1)
            default:
                RoundedRectangle(cornerRadius: 1, style: .continuous)
                    .stroke(color, style: StrokeStyle(lineWidth: width, dash: selected ? [] : [5, 3]))
                    .shadow(color: .black.opacity(0.4), radius: 1)
            }
        }
    }

    private var canvasGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard model.usesRedactionGestures else { return }
                let point = normalizedPoint(value.startLocation)
                let current = normalizedPoint(value.location)
                if activeGesture == nil {
                    beginGesture(at: point, current: current)
                }
                updateGesture(current: current, lockCircle: isLockCirclePressed())
            }
            .onEnded { value in
                guard activeGesture != nil else { return }
                let current = normalizedPoint(value.location)
                endGesture(current: current, lockCircle: isLockCirclePressed())
            }
    }

    private func beginGesture(at start: CGPoint, current: CGPoint) {
        if let selected = selectedRectLike(),
           let handle = hitHandle(in: selected.shape.boundingRect, at: start) {
            model.beginRedactionTransaction()
            let isEllipse = if case .ellipse = selected.shape { true } else { false }
            activeGesture = .resize(
                id: selected.id,
                original: selected.shape.boundingRect.standardized,
                handle: handle,
                isEllipse: isEllipse
            )
            updateGesture(current: current, lockCircle: isLockCirclePressed())
            return
        }
        if let existing = hitRegion(at: start), isRectLike(existing.shape) {
            model.selectRegion(id: existing.id)
            model.beginRedactionTransaction()
            activeGesture = .move(id: existing.id, original: existing.shape, start: start)
            updateGesture(current: current, lockCircle: false)
            return
        }
        if let existing = hitRegion(at: start), !isRectLike(existing.shape) {
            model.selectRegion(id: existing.id)
            // Brush strokes can be selected (and deleted) but are not moved.
            if hypot(current.x - start.x, current.y - start.y) < 0.002 {
                activeGesture = nil
                return
            }
        }

        let startingCount = model.selectedRedaction?.regions.count ?? 0
        model.beginRedactionTransaction()
        let region = makeRegion(from: start, to: current, lockCircle: isLockCirclePressed())
        model.appendDraftRegion(region)
        liveRegion = region
        activeGesture = .draw(id: region.id, start: start, startingCount: startingCount)
    }

    private func updateGesture(current: CGPoint, lockCircle: Bool) {
        guard let activeGesture else { return }
        switch activeGesture {
        case .draw(let id, let start, _):
            var region = liveRegion ?? makeRegion(from: start, to: current, lockCircle: lockCircle)
            region.id = id
            region.shape = makeShape(from: start, to: current, existing: region.shape, lockCircle: lockCircle)
            liveRegion = region
            model.updateRegionInPlace(region, refresh: shouldRefreshLive(region))
        case .move(let id, let original, let start):
            let delta = CGPoint(x: current.x - start.x, y: current.y - start.y)
            guard var region = region(id: id) else { return }
            region.shape = clampedShape(original.translated(by: delta))
            model.updateRegionInPlace(region, refresh: true)
        case .resize(let id, let original, let handle, let isEllipse):
            guard var region = region(id: id) else { return }
            let rect = handle.resizedRect(original: original, to: current, lockCircle: lockCircle || isLockFor(region.tool))
            region.shape = isEllipse ? .ellipse(rect) : .rectangle(rect)
            model.updateRegionInPlace(region, refresh: true)
        }
    }

    private func endGesture(current: CGPoint, lockCircle: Bool) {
        defer {
            activeGesture = nil
            liveRegion = nil
        }
        guard let activeGesture else { return }
        switch activeGesture {
        case .draw(let id, let start, let startingCount):
            let translation = hypot(current.x - start.x, current.y - start.y)
            if model.redactionTool != .brush, translation < 0.008 {
                model.discardRedactionTransaction()
                if let existing = hitRegion(at: start) {
                    model.selectRegion(id: existing.id)
                } else {
                    model.selectRegion(id: nil)
                }
                return
            }
            var region = liveRegion ?? makeRegion(from: start, to: current, lockCircle: lockCircle)
            region.id = id
            region.shape = makeShape(from: start, to: current, existing: region.shape, lockCircle: lockCircle)
            model.commitNewRegion(region)
        case .move, .resize:
            if let id = gestureRegionID(activeGesture), let region = region(id: id) {
                model.commitNewRegion(region)
            } else {
                model.schedulePreviewRefresh()
            }
        }
    }

    private func shouldRefreshLive(_ region: RedactionRegion) -> Bool {
        // Brush needs a live bake so the stroke is visible as it is drawn.
        if case .brush = region.shape { return true }
        return false
    }

    private func makeRegion(from start: CGPoint, to end: CGPoint, lockCircle: Bool) -> RedactionRegion {
        RedactionRegion(
            tool: model.redactionTool,
            effect: model.currentRedactionEffect,
            shape: makeShape(from: start, to: end, existing: nil, lockCircle: lockCircle)
        )
    }

    private func makeShape(
        from start: CGPoint,
        to end: CGPoint,
        existing: RedactionShape?,
        lockCircle: Bool
    ) -> RedactionShape {
        switch model.redactionTool {
        case .brush:
            var points: [CGPoint] = []
            if case .brush(let current, _) = existing {
                points = current
            } else {
                points = [RedactionGeometry.clampNormalized(start)]
            }
            let next = RedactionGeometry.clampNormalized(end)
            if points.last.map({ hypot($0.x - next.x, $0.y - next.y) > 0.0008 }) ?? true {
                points.append(next)
            }
            return .brush(points: points, widthPercent: model.brushWidthPercent)
        case .rectangle:
            return .rectangle(RedactionGeometry.rect(from: start, to: end, lockCircle: false))
        case .circle:
            return .ellipse(RedactionGeometry.rect(from: start, to: end, lockCircle: lockCircle))
        }
    }

    private func clampedShape(_ shape: RedactionShape) -> RedactionShape {
        switch shape {
        case .brush(let points, let width):
            return .brush(points: points.map(RedactionGeometry.clampNormalized), widthPercent: width)
        case .rectangle(let rect):
            return .rectangle(RedactionGeometry.clampNormalized(rect))
        case .ellipse(let rect):
            return .ellipse(RedactionGeometry.clampNormalized(rect))
        }
    }

    private func normalizedPoint(_ location: CGPoint) -> CGPoint {
        guard display.width > 0, display.height > 0 else { return .zero }
        // Gesture locations are in the Color.clear space, which is the display size
        // and is itself positioned over the image. Convert from view-local points.
        return RedactionGeometry.clampNormalized(
            CGPoint(x: location.x / display.width, y: location.y / display.height)
        )
    }

    private func displayRect(for shape: RedactionShape) -> CGRect {
        let bounds = RedactionGeometry.clampNormalized(shape.boundingRect)
        return CGRect(
            x: bounds.origin.x * display.width,
            y: bounds.origin.y * display.height,
            width: max(2, bounds.width * display.width),
            height: max(2, bounds.height * display.height)
        )
    }

    private func handlePoint(_ handle: CornerHandle, in frame: CGRect) -> CGPoint {
        switch handle {
        case .topLeft: return CGPoint(x: frame.minX, y: frame.minY)
        case .topRight: return CGPoint(x: frame.maxX, y: frame.minY)
        case .bottomLeft: return CGPoint(x: frame.minX, y: frame.maxY)
        case .bottomRight: return CGPoint(x: frame.maxX, y: frame.maxY)
        }
    }

    private func hitHandle(in normalizedRect: CGRect, at point: CGPoint) -> CornerHandle? {
        let frame = displayRect(for: .rectangle(normalizedRect))
        let threshold: CGFloat = 10
        for handle in CornerHandle.allCases {
            let handlePoint = handlePoint(handle, in: frame)
            let px = point.x * display.width
            let py = point.y * display.height
            if hypot(handlePoint.x - px, handlePoint.y - py) <= threshold {
                return handle
            }
        }
        return nil
    }

    private func hitRegion(at point: CGPoint) -> RedactionRegion? {
        for region in visibleRegions.reversed() {
            if regionContains(region, point: point) {
                return region
            }
        }
        return nil
    }

    private func regionContains(_ region: RedactionRegion, point: CGPoint) -> Bool {
        switch region.shape {
        case .rectangle(let rect):
            return RedactionGeometry.clampNormalized(rect).insetBy(dx: -0.006, dy: -0.006).contains(point)
        case .ellipse(let rect):
            let bounds = RedactionGeometry.clampNormalized(rect)
            guard bounds.width > 0, bounds.height > 0 else { return false }
            let nx = (point.x - bounds.midX) / (bounds.width / 2)
            let ny = (point.y - bounds.midY) / (bounds.height / 2)
            return (nx * nx + ny * ny) <= 1.08
        case .brush(let points, let widthPercent):
            let radius = max(widthPercent / 200.0, 0.008)
            return points.contains { hypot($0.x - point.x, $0.y - point.y) <= radius }
        }
    }

    private func selectedRectLike() -> RedactionRegion? {
        guard let id = model.selectedRegionID, let region = region(id: id), isRectLike(region.shape) else {
            return nil
        }
        return region
    }

    private func region(id: UUID) -> RedactionRegion? {
        if let liveRegion, liveRegion.id == id { return liveRegion }
        return visibleRegions.first(where: { $0.id == id })
    }

    private func isRectLike(_ shape: RedactionShape) -> Bool {
        switch shape {
        case .rectangle, .ellipse: return true
        case .brush: return false
        }
    }

    private func isLockFor(_ tool: RedactionTool) -> Bool {
        tool == .circle && isLockCirclePressed()
    }

    private func isLockCirclePressed() -> Bool {
        NSEvent.modifierFlags.contains(.shift)
    }

    private func gestureRegionID(_ gesture: ActiveGesture) -> UUID? {
        switch gesture {
        case .draw(let id, _, _): return id
        case .move(let id, _, _): return id
        case .resize(let id, _, _, _): return id
        }
    }

    private func updateCursor(at location: CGPoint) {
        guard model.usesRedactionGestures else { return }
        let point = normalizedPoint(location)
        let next: NSCursor
        if let selected = selectedRectLike(), hitHandle(in: selected.shape.boundingRect, at: point) != nil {
            next = NSCursor.crosshair
        } else if let region = hitRegion(at: point), isRectLike(region.shape) {
            next = NSCursor.openHand
        } else {
            next = NSCursor.crosshair
        }
        if hoverCursor !== next {
            if hoverCursor != nil { NSCursor.pop() }
            next.push()
            hoverCursor = next
        }
    }
}

extension CornerHandle: Hashable {}

