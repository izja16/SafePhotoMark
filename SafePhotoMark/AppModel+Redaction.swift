import AppKit
import Foundation

extension AppModel {
    var currentRedactionEffect: RedactionEffect {
        RedactionEffect(
            kind: redactionEffectKind,
            mosaicPercent: mosaicPercent,
            fillColor: fillColor
        )
    }

    var selectedRedaction: RedactionHistory? {
        selectedPhoto?.redaction
    }

    var canUndoRedaction: Bool {
        redactionEnabled && !isProcessing && !isAutoRedacting && (selectedRedaction?.canUndo == true)
    }

    var canRedoRedaction: Bool {
        redactionEnabled && !isProcessing && !isAutoRedacting && (selectedRedaction?.canRedo == true)
    }

    var canClearRedaction: Bool {
        redactionEnabled && !isProcessing && !isAutoRedacting && (selectedRedaction?.isEmpty == false)
    }

    var canDeleteSelectedRegion: Bool {
        redactionEnabled && !isProcessing && !isAutoRedacting && selectedRegionID != nil
    }

    var unreviewedAutoRedactCount: Int {
        guard redactionEnabled else { return 0 }
        return photos.filter { $0.autoDetectionCount != nil && !$0.hasBeenReviewed }.count
    }

    var selectedPhotoIndex: Int? {
        guard let selectedPhotoID else { return nil }
        return photos.firstIndex(where: { $0.id == selectedPhotoID })
    }

    var canSelectPreviousPhoto: Bool {
        guard let index = selectedPhotoIndex else { return false }
        return index > 0
    }

    var canSelectNextPhoto: Bool {
        guard let index = selectedPhotoIndex else { return false }
        return index + 1 < photos.count
    }

    func selectPreviousPhoto() {
        guard let index = selectedPhotoIndex, index > 0 else { return }
        selectPhoto(id: photos[index - 1].id)
    }

    func selectNextPhoto() {
        guard let index = selectedPhotoIndex, index + 1 < photos.count else { return }
        selectPhoto(id: photos[index + 1].id)
    }

    /// Marks the current photo reviewed and advances, even when it has no regions.
    func skipSelectedPhoto() {
        if let index = selectedPhotoIndex {
            photos[index].hasBeenReviewed = true
        }
        if canSelectNextPhoto {
            selectNextPhoto()
        }
    }

    func undoRedaction() {
        guard canUndoRedaction, let index = selectedPhotoIndex else { return }
        photos[index].redaction.undo()
        if let selectedRegionID, !photos[index].redaction.regions.contains(where: { $0.id == selectedRegionID }) {
            self.selectedRegionID = nil
        }
        schedulePreviewRefresh()
    }

    func redoRedaction() {
        guard canRedoRedaction, let index = selectedPhotoIndex else { return }
        photos[index].redaction.redo()
        schedulePreviewRefresh()
    }

    func clearSelectedRedaction() {
        guard canClearRedaction, let index = selectedPhotoIndex else { return }
        photos[index].redaction.clear()
        selectedRegionID = nil
        schedulePreviewRefresh()
    }

    func deleteSelectedRegion() {
        guard canDeleteSelectedRegion, let index = selectedPhotoIndex, let id = selectedRegionID else { return }
        photos[index].redaction.remove(id: id)
        selectedRegionID = nil
        schedulePreviewRefresh()
    }

    func selectRegion(id: RedactionRegion.ID?) {
        selectedRegionID = id
    }

    /// Starts an undo transaction before a live draw / move / resize.
    func beginRedactionTransaction() {
        guard !isProcessing, !isAutoRedacting, redactionEnabled, let index = selectedPhotoIndex else { return }
        photos[index].redaction.beginTransaction()
    }

    func cancelEmptyRedactionTransaction(startingCount: Int) {
        guard let index = selectedPhotoIndex else { return }
        photos[index].redaction.cancelEmptyTransaction(startingCount: startingCount)
    }

    func discardRedactionTransaction() {
        guard let index = selectedPhotoIndex else { return }
        photos[index].redaction.discardTransaction()
        schedulePreviewRefresh()
    }

    func appendDraftRegion(_ region: RedactionRegion) {
        guard !isProcessing, !isAutoRedacting, redactionEnabled, let index = selectedPhotoIndex else { return }
        photos[index].redaction.appendDraft(region)
        selectedRegionID = region.id
        photos[index].hasBeenReviewed = true
        schedulePreviewRefresh()
    }

    func updateRegionInPlace(_ region: RedactionRegion, refresh: Bool = true) {
        guard !isProcessing, !isAutoRedacting, redactionEnabled, let index = selectedPhotoIndex else { return }
        photos[index].redaction.replaceInPlace(region)
        selectedRegionID = region.id
        photos[index].hasBeenReviewed = true
        if refresh {
            schedulePreviewRefresh()
        }
    }

    func commitNewRegion(_ region: RedactionRegion) {
        guard !isProcessing, !isAutoRedacting, redactionEnabled, let index = selectedPhotoIndex else { return }
        // Transaction already captured the pre-change state.
        if photos[index].redaction.regions.contains(where: { $0.id == region.id }) {
            photos[index].redaction.replaceInPlace(region)
        } else {
            photos[index].redaction.appendDraft(region)
        }
        selectedRegionID = region.id
        photos[index].hasBeenReviewed = true
        schedulePreviewRefresh()
    }

    func applyEffectToSelectedRegion() {
        guard !isProcessing, !isAutoRedacting, redactionEnabled else { return }
        guard let index = selectedPhotoIndex, let id = selectedRegionID else { return }
        guard var region = photos[index].redaction.regions.first(where: { $0.id == id }) else { return }
        let updated = currentRedactionEffect
        guard region.effect != updated else { return }
        photos[index].redaction.beginTransaction()
        region.effect = updated
        photos[index].redaction.replaceInPlace(region)
        schedulePreviewRefresh()
    }

    var usesRedactionGestures: Bool {
        redactionEnabled && previewInteractionMode == .redact && !isProcessing && !isAutoRedacting
    }

    var usesWatermarkGestures: Bool {
        watermarkEnabled && watermark != nil && previewInteractionMode == .watermark && !isProcessing
    }

    func confirmUnreviewedIfNeeded() -> Bool {
        let remaining = unreviewedAutoRedactCount
        guard remaining > 0 else { return true }
        let alert = NSAlert()
        alert.messageText = L10n.string(.reviewUnreviewedTitle)
        alert.informativeText = L10n.format(.reviewUnreviewedMessage, Int64(remaining))
        alert.alertStyle = .warning
        alert.addButton(withTitle: L10n.string(.reviewContinue))
        alert.addButton(withTitle: L10n.string(.cancel))
        return alert.runModal() == .alertFirstButtonReturn
    }

    func autoRedactAllPhotos() {
        guard !isProcessing, !isAutoRedacting, redactionEnabled else { return }
        guard autoDetectFaces else { return }
        guard !photos.isEmpty else { return }

        isAutoRedacting = true
        autoRedactProgressDone = 0
        autoRedactProgressTotal = photos.count
        let effect = currentRedactionEffect
        let items: [(UUID, URL)] = photos.map { ($0.id, $0.url) }

        Task { [weak self] in
            for (offset, item) in items.enumerated() {
                guard let model = self, !Task.isCancelled else { break }
                let stillRunning = await MainActor.run { model.isAutoRedacting }
                guard stillRunning else { break }
                let cached = await MainActor.run { model.previewCacheImage(for: item.1) }
                let detected: Result<[RedactionRegion], Error> = await Task.detached(priority: .userInitiated) {
                    Result {
                        let image: CGImage
                        if let cached {
                            image = cached
                        } else {
                            image = try ImageDecoder.decode(url: item.1, maxPixelSize: 1600).cgImage
                        }
                        return try FaceDetector.regions(in: image, effect: effect)
                    }
                }.value

                await MainActor.run {
                    guard let model = self, model.isAutoRedacting else { return }
                    switch detected {
                    case .success(let regions):
                        model.applyAutoDetectedRegions(id: item.0, regions: regions)
                    case .failure:
                        model.applyAutoDetectedRegions(id: item.0, regions: [])
                    }
                    model.autoRedactProgressDone = offset + 1
                }
            }
            await MainActor.run {
                guard let model = self else { return }
                model.isAutoRedacting = false
                if let first = model.photos.first?.id {
                    model.selectPhoto(id: first)
                }
            }
        }
    }

    func cancelAutoRedact() {
        isAutoRedacting = false
    }

    func previewCacheImage(for url: URL) -> CGImage? {
        previewSourceImage(for: url)
    }

    func applyAutoDetectedRegions(id: PhotoItem.ID, regions: [RedactionRegion]) {
        guard let index = photos.firstIndex(where: { $0.id == id }) else { return }
        photos[index].autoDetectionCount = regions.count
        photos[index].hasBeenReviewed = false
        if !regions.isEmpty {
            photos[index].redaction.append(contentsOf: regions)
        }
        if selectedPhotoID == id {
            schedulePreviewRefresh()
        }
    }
}

enum CornerHandle: CaseIterable {
    case topLeft, topRight, bottomLeft, bottomRight

    func resizedRect(original: CGRect, to point: CGPoint, lockCircle: Bool) -> CGRect {
        var start = original.origin
        var end = CGPoint(x: original.maxX, y: original.maxY)
        switch self {
        case .topLeft:
            start = point
            end = CGPoint(x: original.maxX, y: original.maxY)
        case .topRight:
            start = CGPoint(x: original.minX, y: point.y)
            end = CGPoint(x: point.x, y: original.maxY)
        case .bottomLeft:
            start = CGPoint(x: point.x, y: original.minY)
            end = CGPoint(x: original.maxX, y: point.y)
        case .bottomRight:
            start = original.origin
            end = point
        }
        return RedactionGeometry.rect(from: start, to: end, lockCircle: lockCircle)
    }
}
