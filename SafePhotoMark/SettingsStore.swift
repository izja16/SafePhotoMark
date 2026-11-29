import Foundation

/// Codable snapshot of user-facing settings (not bookmarks).
struct SettingsSnapshot: Codable, Equatable, Sendable {
    var sizePercent: Double
    var position: WatermarkPosition
    var watermarkMode: WatermarkMode
    var opacity: Double
    var outputFormat: OutputFormat
    var quality: Double
    var playCompletionSound: Bool
    var stripMetadata: Bool
    var randomRename: Bool
    var blurEnabled: Bool
    var blurRadiusPercent: Double
    var redactionEnabled: Bool
    var watermarkEnabled: Bool
    var redactionTool: RedactionTool
    var redactionEffectKind: RedactionEffectKind
    var mosaicPercent: Double
    var fillColor: OpaqueColor
    var brushWidthPercent: Double
    var autoDetectFaces: Bool

    static let defaultValue = SettingsSnapshot(
        sizePercent: WatermarkCompositor.defaultSizePercent,
        position: .bottomRight,
        watermarkMode: .random,
        opacity: WatermarkCompositor.defaultOpacity,
        outputFormat: .sameAsSource,
        quality: 0.95,
        playCompletionSound: true,
        stripMetadata: true,
        randomRename: false,
        blurEnabled: false,
        blurRadiusPercent: BlurSettings.defaultRadiusPercent,
        redactionEnabled: false,
        watermarkEnabled: true,
        redactionTool: .rectangle,
        redactionEffectKind: .mosaic,
        mosaicPercent: RedactionSettings.defaultMosaicPercent,
        fillColor: .black,
        brushWidthPercent: RedactionSettings.defaultBrushPercent,
        autoDetectFaces: true
    )

    init(
        sizePercent: Double,
        position: WatermarkPosition,
        watermarkMode: WatermarkMode,
        opacity: Double,
        outputFormat: OutputFormat,
        quality: Double,
        playCompletionSound: Bool,
        stripMetadata: Bool,
        randomRename: Bool,
        blurEnabled: Bool = false,
        blurRadiusPercent: Double = BlurSettings.defaultRadiusPercent,
        redactionEnabled: Bool = false,
        watermarkEnabled: Bool = true,
        redactionTool: RedactionTool = .rectangle,
        redactionEffectKind: RedactionEffectKind = .mosaic,
        mosaicPercent: Double = RedactionSettings.defaultMosaicPercent,
        fillColor: OpaqueColor = .black,
        brushWidthPercent: Double = RedactionSettings.defaultBrushPercent,
        autoDetectFaces: Bool = true
    ) {
        self.sizePercent = sizePercent
        self.position = position
        self.watermarkMode = watermarkMode
        self.opacity = opacity
        self.outputFormat = outputFormat
        self.quality = quality
        self.playCompletionSound = playCompletionSound
        self.stripMetadata = stripMetadata
        self.randomRename = randomRename
        self.blurEnabled = blurEnabled
        self.blurRadiusPercent = blurRadiusPercent
        self.redactionEnabled = redactionEnabled
        self.watermarkEnabled = watermarkEnabled
        self.redactionTool = redactionTool
        self.redactionEffectKind = redactionEffectKind
        self.mosaicPercent = mosaicPercent
        self.fillColor = fillColor
        self.brushWidthPercent = brushWidthPercent
        self.autoDetectFaces = autoDetectFaces
    }

    init(from decoder: Decoder) throws {
        let defaults = SettingsSnapshot.defaultValue
        let container = try decoder.container(keyedBy: CodingKeys.self)
        sizePercent = try container.decode(Double.self, forKey: .sizePercent)
        position = try container.decode(WatermarkPosition.self, forKey: .position)
        watermarkMode = try container.decode(WatermarkMode.self, forKey: .watermarkMode)
        opacity = try container.decode(Double.self, forKey: .opacity)
        outputFormat = try container.decode(OutputFormat.self, forKey: .outputFormat)
        quality = try container.decode(Double.self, forKey: .quality)
        playCompletionSound = try container.decode(Bool.self, forKey: .playCompletionSound)
        stripMetadata = try container.decode(Bool.self, forKey: .stripMetadata)
        randomRename = try container.decode(Bool.self, forKey: .randomRename)
        blurEnabled = try container.decodeIfPresent(Bool.self, forKey: .blurEnabled) ?? defaults.blurEnabled
        blurRadiusPercent = try container.decodeIfPresent(Double.self, forKey: .blurRadiusPercent) ?? defaults.blurRadiusPercent
        redactionEnabled = try container.decodeIfPresent(Bool.self, forKey: .redactionEnabled) ?? defaults.redactionEnabled
        watermarkEnabled = try container.decodeIfPresent(Bool.self, forKey: .watermarkEnabled) ?? defaults.watermarkEnabled
        redactionTool = try container.decodeIfPresent(RedactionTool.self, forKey: .redactionTool) ?? defaults.redactionTool
        redactionEffectKind = try container.decodeIfPresent(RedactionEffectKind.self, forKey: .redactionEffectKind) ?? defaults.redactionEffectKind
        mosaicPercent = try container.decodeIfPresent(Double.self, forKey: .mosaicPercent) ?? defaults.mosaicPercent
        fillColor = try container.decodeIfPresent(OpaqueColor.self, forKey: .fillColor) ?? defaults.fillColor
        brushWidthPercent = try container.decodeIfPresent(Double.self, forKey: .brushWidthPercent) ?? defaults.brushWidthPercent
        autoDetectFaces = try container.decodeIfPresent(Bool.self, forKey: .autoDetectFaces) ?? defaults.autoDetectFaces
    }
}

/// Centralizes UserDefaults keys, the remember-settings flag, the settings
/// snapshot, and security-scoped bookmarks for the output folder and watermark.
@MainActor
final class SettingsStore {
    static let rememberSettingsKey = "SafePhotoMark.rememberSettings"
    static let snapshotKey = "SafePhotoMark.settingsSnapshot"
    static let outputFolderBookmarkKey = "SafePhotoMark.outputFolderBookmark"
    static let watermarkBookmarkKey = "SafePhotoMark.watermarkBookmark"

    // Legacy 1.0 key names, read when no snapshot has been written yet.
    private static let legacyKeys: [String] = [
        "SafePhotoMark.sizePercent",
        "SafePhotoMark.position",
        "SafePhotoMark.randomPlacement",
        "SafePhotoMark.watermarkMode",
        "SafePhotoMark.opacity",
        "SafePhotoMark.outputFormat",
        "SafePhotoMark.quality",
        "SafePhotoMark.playCompletionSound",
        "SafePhotoMark.stripMetadata",
        "SafePhotoMark.randomRename"
    ]

    var rememberSettings: Bool {
        didSet {
            UserDefaults.standard.set(rememberSettings, forKey: Self.rememberSettingsKey)
        }
    }

    init() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: Self.rememberSettingsKey) != nil {
            rememberSettings = defaults.bool(forKey: Self.rememberSettingsKey)
        } else {
            rememberSettings = true
        }
    }

    func loadSnapshot() -> SettingsSnapshot {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: Self.snapshotKey),
           let snapshot = try? JSONDecoder().decode(SettingsSnapshot.self, from: data) {
            return validated(snapshot)
        }
        return validated(loadLegacySnapshot())
    }

    func saveSnapshot(_ snapshot: SettingsSnapshot) {
        guard rememberSettings else { return }
        if let data = try? JSONEncoder().encode(snapshot) {
            UserDefaults.standard.set(data, forKey: Self.snapshotKey)
        }
    }

    func clearPersistedSettings() {
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: Self.snapshotKey)
        for key in Self.legacyKeys {
            defaults.removeObject(forKey: key)
        }
        defaults.removeObject(forKey: Self.outputFolderBookmarkKey)
        defaults.removeObject(forKey: Self.watermarkBookmarkKey)
    }

    func saveOutputFolderBookmark(_ url: URL) {
        guard rememberSettings else { return }
        BookmarkStore.saveSecurityScopedBookmark(url, key: Self.outputFolderBookmarkKey)
    }

    func saveWatermarkBookmark(_ url: URL) {
        guard rememberSettings else { return }
        BookmarkStore.saveSecurityScopedBookmark(url, key: Self.watermarkBookmarkKey)
    }

    func resolveOutputFolder() -> (url: URL, access: SecurityScopedAccess)? {
        BookmarkStore.resolveSecurityScopedBookmark(key: Self.outputFolderBookmarkKey)
    }

    func resolveWatermark() -> (url: URL, access: SecurityScopedAccess)? {
        BookmarkStore.resolveSecurityScopedBookmark(key: Self.watermarkBookmarkKey)
    }

    private func validated(_ snapshot: SettingsSnapshot) -> SettingsSnapshot {
        var value = snapshot
        if !WatermarkCompositor.sizePercentRange.contains(value.sizePercent) {
            value.sizePercent = SettingsSnapshot.defaultValue.sizePercent
        }
        if !(0 ... 1).contains(value.opacity) {
            value.opacity = SettingsSnapshot.defaultValue.opacity
        }
        if !(0.5 ... 1.0).contains(value.quality) {
            value.quality = SettingsSnapshot.defaultValue.quality
        }
        if !BlurSettings.radiusPercentRange.contains(value.blurRadiusPercent) {
            value.blurRadiusPercent = SettingsSnapshot.defaultValue.blurRadiusPercent
        }
        if !RedactionSettings.mosaicPercentRange.contains(value.mosaicPercent) {
            value.mosaicPercent = SettingsSnapshot.defaultValue.mosaicPercent
        }
        if !RedactionSettings.brushPercentRange.contains(value.brushWidthPercent) {
            value.brushWidthPercent = SettingsSnapshot.defaultValue.brushWidthPercent
        }
        return value
    }

    private func loadLegacySnapshot() -> SettingsSnapshot {
        var snapshot = SettingsSnapshot.defaultValue
        let defaults = UserDefaults.standard
        if let storedSize = defaults.object(forKey: "SafePhotoMark.sizePercent") as? Double,
           WatermarkCompositor.sizePercentRange.contains(storedSize) {
            snapshot.sizePercent = storedSize
        }
        if let raw = defaults.string(forKey: "SafePhotoMark.position") {
            if raw == "randomCenter" {
                snapshot.watermarkMode = .random
                snapshot.position = .bottomRight
            } else if let value = WatermarkPosition(rawValue: raw) {
                snapshot.position = value
            }
        }
        if let raw = defaults.string(forKey: "SafePhotoMark.watermarkMode"),
           let value = WatermarkMode(rawValue: raw) {
            snapshot.watermarkMode = value
        } else if defaults.object(forKey: "SafePhotoMark.randomPlacement") != nil {
            snapshot.watermarkMode = defaults.bool(forKey: "SafePhotoMark.randomPlacement") ? .random : .fixed
        }
        if let storedOpacity = defaults.object(forKey: "SafePhotoMark.opacity") as? Double,
           (0 ... 1).contains(storedOpacity) {
            snapshot.opacity = storedOpacity
        }
        if let raw = defaults.string(forKey: "SafePhotoMark.outputFormat"),
           let value = OutputFormat(rawValue: raw) {
            snapshot.outputFormat = value
        }
        if let storedQuality = defaults.object(forKey: "SafePhotoMark.quality") as? Double,
           (0.5 ... 1.0).contains(storedQuality) {
            snapshot.quality = storedQuality
        }
        if defaults.object(forKey: "SafePhotoMark.playCompletionSound") != nil {
            snapshot.playCompletionSound = defaults.bool(forKey: "SafePhotoMark.playCompletionSound")
        }
        if defaults.object(forKey: "SafePhotoMark.stripMetadata") != nil {
            snapshot.stripMetadata = defaults.bool(forKey: "SafePhotoMark.stripMetadata")
        }
        if defaults.object(forKey: "SafePhotoMark.randomRename") != nil {
            snapshot.randomRename = defaults.bool(forKey: "SafePhotoMark.randomRename")
        }
        return snapshot
    }
}
