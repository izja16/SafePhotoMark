import SwiftUI

struct InspectorPane: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Form {
                Section {
                    if model.blurEnabled {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(L10n.string(.blurRadius))
                                Spacer()
                                Text("\(model.blurRadiusPercent, specifier: "%.1f")%")
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                            Slider(
                                value: $model.blurRadiusPercent,
                                in: BlurSettings.radiusPercentRange
                            ) { editing in
                                if !editing { model.flushSettings() }
                            }
                            SettingHint(key: .blurHint)
                            if model.isGeneratingBlurMask {
                                HStack(spacing: 8) {
                                    ProgressView()
                                        .controlSize(.small)
                                    Text(L10n.string(.blurDetecting))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            if let note = model.blurPreviewNote {
                                Text(note)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                } header: {
                    Toggle(L10n.string(.sectionBlur), isOn: $model.blurEnabled)
                        .font(.headline)
                        .toggleStyle(.switch)
                }
                .disabled(model.isProcessing || model.isAutoRedacting)

                Section {
                    if model.redactionEnabled {
                        redactionControls
                    }
                } header: {
                    Toggle(L10n.string(.sectionRedaction), isOn: $model.redactionEnabled)
                        .font(.headline)
                        .toggleStyle(.switch)
                }
                .disabled(model.isProcessing)

                Section {
                    if model.watermarkEnabled {
                        watermarkControls
                    }
                } header: {
                    Toggle(L10n.string(.sectionWatermark), isOn: $model.watermarkEnabled)
                        .font(.headline)
                        .toggleStyle(.switch)
                }
                .disabled(model.isProcessing || model.isAutoRedacting)

                Section(L10n.string(.sectionOutput)) {
                    Picker(L10n.string(.format), selection: $model.outputFormat) {
                        ForEach(OutputFormat.allCases) { format in
                            Text(format.title).tag(format)
                        }
                    }

                    if model.outputFormat.usesLossyQuality {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(L10n.string(.quality))
                                Spacer()
                                Text("\(Int((model.quality * 100).rounded()))%")
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                            Slider(value: $model.quality, in: 0.5 ... 1.0) { editing in
                                if !editing { model.flushSettings() }
                            }
                            SettingHint(key: .qualityHint)
                        }
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Toggle(L10n.string(.stripMetadata), isOn: $model.stripMetadata)
                        SettingHint(key: .stripMetadataHint)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Toggle(L10n.string(.randomRename), isOn: $model.randomRename)
                        SettingHint(key: .randomRenameHint)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text(L10n.string(.outputFolder))
                        Text(model.outputFolderDisplayName)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .lineLimit(2)
                        Button(L10n.string(.chooseOutputFolder)) {
                            model.chooseOutputFolder()
                        }
                        .appButton()
                        SettingHint(key: .outputFolderHint)
                    }
                }
                .disabled(model.isProcessing || model.isAutoRedacting)

                Section(L10n.string(.sectionProcessing)) {
                    VStack(alignment: .leading, spacing: 4) {
                        Toggle(L10n.string(.rememberSettings), isOn: $model.rememberSettings)
                        SettingHint(key: .rememberSettingsHint)
                    }

                    Toggle(L10n.string(.completionSound), isOn: $model.playCompletionSound)

                    if model.isProcessing {
                        VStack(alignment: .leading, spacing: 8) {
                            ProgressView(
                                value: Double(model.processedCount),
                                total: Double(max(model.processingTotal, 1))
                            )
                            Text(L10n.format(.processingProgress, Int64(model.processedCount), Int64(model.processingTotal)))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Button(L10n.string(.cancel), role: .cancel) {
                                model.cancelProcessing()
                            }
                            .appButton()
                            .disabled(model.isCancelling)
                        }
                    } else {
                        Button(L10n.string(.startProcessing)) {
                            model.startProcessing()
                        }
                        .appButton(.prominent)
                        .keyboardShortcut(.defaultAction)
                        .disabled(!model.canStartProcessing)
                        .frame(maxWidth: .infinity, alignment: .leading)

                        if model.photos.isEmpty {
                            Text(L10n.string(.importPhotosFirst))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else if model.watermarkEnabled && model.watermark == nil {
                            Text(L10n.string(.chooseWatermarkFirst))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else if model.allModulesOff {
                            SettingHint(key: .modulesAllOffHint)
                        }

                        if model.successCount + model.failureCount > 0, !model.isProcessing {
                            Text(L10n.format(.finishedSummary, Int64(model.successCount), Int64(model.failureCount)))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Button(L10n.string(.showInFinder)) {
                                model.revealOutputInFinder()
                            }
                            .appButton()
                            .disabled(model.outputFolder == nil && model.lastRunSucceeded.isEmpty)
                        }
                    }

                    SettingHint(key: .privacyNote)
                }
            }
            .formStyle(.grouped)
            .padding(.top, 6)
            .onDisappear { model.flushSettings() }
        }
    }

    @ViewBuilder
    private var redactionControls: some View {
        Picker(L10n.string(.redactionTool), selection: $model.redactionTool) {
            ForEach(RedactionTool.allCases) { tool in
                Text(tool.title).tag(tool)
            }
        }
        .pickerStyle(.segmented)

        if model.redactionTool == .brush {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(L10n.string(.brushWidth))
                    Spacer()
                    Text("\(model.brushWidthPercent, specifier: "%.1f")%")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Slider(
                    value: $model.brushWidthPercent,
                    in: RedactionSettings.brushPercentRange
                ) { editing in
                    if !editing { model.flushSettings() }
                }
            }
        }

        Picker(L10n.string(.redactionEffect), selection: $model.redactionEffectKind) {
            ForEach(RedactionEffectKind.allCases) { kind in
                Text(kind.title).tag(kind)
            }
        }
        .pickerStyle(.segmented)

        if model.redactionEffectKind == .mosaic {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(L10n.string(.mosaicSize))
                    Spacer()
                    Text("\(model.mosaicPercent, specifier: "%.1f")%")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Slider(
                    value: $model.mosaicPercent,
                    in: RedactionSettings.mosaicPercentRange
                ) { editing in
                    if !editing { model.flushSettings() }
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text(L10n.string(.fillColor))
                HStack(spacing: 8) {
                    fillPreset(L10n.string(.fillBlack), color: .black)
                    fillPreset(L10n.string(.fillWhite), color: .white)
                    fillPreset(L10n.string(.fillGray), color: .gray)
                    ColorPicker(
                        L10n.string(.fillColor),
                        selection: fillColorBinding,
                        supportsOpacity: false
                    )
                    .labelsHidden()
                }
            }
        }

        HStack(spacing: 8) {
            Button(L10n.string(.undo)) { model.undoRedaction() }
                .appButton(.small)
                .disabled(!model.canUndoRedaction)
            Button(L10n.string(.redo)) { model.redoRedaction() }
                .appButton(.small)
                .disabled(!model.canRedoRedaction)
            Button(L10n.string(.deleteRegion)) { model.deleteSelectedRegion() }
                .appButton(.small)
                .disabled(!model.canDeleteSelectedRegion)
            Button(L10n.string(.clearRedaction)) { model.clearSelectedRedaction() }
                .appButton(.small)
                .disabled(!model.canClearRedaction)
        }

        VStack(alignment: .leading, spacing: 8) {
            Toggle(L10n.string(.autoRedactFaces), isOn: $model.autoDetectFaces)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Toggle(L10n.string(.autoRedactPlates), isOn: .constant(false))
                    .disabled(true)
                Text(L10n.string(.autoRedactPlatesLater))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if model.isAutoRedacting {
                VStack(alignment: .leading, spacing: 8) {
                    ProgressView(
                        value: Double(model.autoRedactProgressDone),
                        total: Double(max(model.autoRedactProgressTotal, 1))
                    )
                    Text(
                        L10n.format(
                            .autoRedactProgress,
                            Int64(model.autoRedactProgressDone),
                            Int64(model.autoRedactProgressTotal)
                        )
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    Button(L10n.string(.cancel), role: .cancel) {
                        model.cancelAutoRedact()
                    }
                    .appButton()
                }
            } else {
                Button(L10n.string(.autoRedact)) {
                    model.autoRedactAllPhotos()
                }
                .appButton()
                .disabled(model.photos.isEmpty || !model.autoDetectFaces)
            }
            SettingHint(key: .autoRedactHint)
        }
        .disabled(model.isProcessing)
    }

    @ViewBuilder
    private var watermarkControls: some View {
        WatermarkWell()

        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(L10n.string(.size))
                Spacer()
                Text("\(Int(model.sizePercent.rounded()))%")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Slider(
                value: $model.sizePercent,
                in: WatermarkCompositor.sizePercentRange
            ) { editing in
                if !editing { model.flushSettings() }
            }
            SettingHint(key: .sizeHint)
        }

        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(L10n.string(.opacity))
                Spacer()
                Text("\(Int((model.opacity * 100).rounded()))%")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Slider(value: $model.opacity, in: 0 ... 1) { editing in
                if !editing { model.flushSettings() }
            }
        }

        VStack(alignment: .leading, spacing: 8) {
            WatermarkModeSegmentedControl(selection: $model.watermarkMode)
                .fixedSize()
                .centeredInForm()

            switch model.watermarkMode {
            case .manual:
                SettingHint(key: .modeManualHint)
            case .random:
                SettingHint(key: .modeRandomHint)
            case .fixed:
                Picker(L10n.string(.position), selection: $model.position) {
                    ForEach(WatermarkPosition.allCases) { position in
                        Text(position.title).tag(position)
                    }
                }
            }
        }
    }

    private var fillColorBinding: Binding<Color> {
        Binding(
            get: { model.fillColor.swiftUIColor },
            set: { model.fillColor = OpaqueColor($0) }
        )
    }

    private func fillPreset(_ title: String, color: OpaqueColor) -> some View {
        Button(title) {
            model.fillColor = color
        }
        .appButton(.small)
        .overlay(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .stroke(model.fillColor == color ? Color.accentColor : Color.clear, lineWidth: 2)
        )
    }
}

struct SettingHint: View {
    let key: L10nKey

    var body: some View {
        Text(L10n.string(key))
            .font(.caption)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.leading)
            .lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
