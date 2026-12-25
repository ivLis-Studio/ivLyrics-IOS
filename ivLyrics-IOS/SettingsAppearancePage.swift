import SwiftUI

/// How the player looks: alignment, background, type and the colours of the voices. The preview stays
/// at the top and shows the screen that the part of the page under it changes.
struct SettingsAppearancePage: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var model: AppViewModel
    @EnvironmentObject private var navigator: SettingsNavigator
    /// What songs without a video get is in the preview while it is being chosen.
    @State private var withoutVideo = false

    private var video: Bool { settings.backgroundMode == AppSettings.backgroundVideo }
    private var solid: Bool {
        settings.backgroundMode == AppSettings.backgroundSolid || (video && settings.backgroundVideoFallback == AppSettings.backgroundSolid)
    }

    var body: some View {
        SettingsPage(.menu(.appearance), title: settings.t("tab.appearance"),
                     changes: [video, solid, navigator.typographyGroup, navigator.openTypographySlot]) { section in
            if section == "typography" && navigator.typographyGroup == "main" {
                SettingsMainScreenPreview(editing: navigator.openTypographySlot)
            } else {
                SettingsLyricsPreview(voice: navigator.editedVoice?.id, creatorVoice: section == "speakers", withoutVideo: withoutVideo)
            }
        } content: {
            SettingsSection(settings.t("section.layout")) {
                SettingsGroup {
                    SettingsSegmentedRow(
                        title: settings.t("setting.lyrics_alignment"), options: SettingsOptions.alignments(settings),
                        selection: Binding(get: { AppSettings.normalizeLyricsAlignment(settings.lyricsTextAlignment) },
                                           set: { settings.lyricsTextAlignment = AppSettings.normalizeLyricsAlignment($0) }),
                        symbols: SettingsOptions.alignmentSymbols, physical: true, identifier: "settings.choice.setting.lyrics_alignment"
                    )
                    .settingsRow("setting.lyrics_alignment")
                }
            }
            .settingsPreviewSection("layout")
            SettingsSection(settings.t("section.background")) { background }
                .settingsPreviewSection("background")
            SettingsSection(settings.t("section.typography")) { typography }
                .settingsPreviewSection("typography")
            SettingsSection(settings.t("section.speaker_colors")) { SettingsSpeakerColors() }
                .settingsPreviewSection("speakers")
        }
        .onChange(of: [settings.backgroundVideoFallback, settings.backgroundSolidColor]) { _, _ in withoutVideo = true }
        .onChange(of: [settings.backgroundMode, settings.backgroundVideoAspect, "\(settings.backgroundVideoScale)"]) { _, _ in withoutVideo = false }
    }

    private var background: some View {
        SettingsGroup {
            SettingsPictureTiles(
                title: settings.t("setting.background_mode"), options: SettingsOptions.backgroundModes(settings),
                selection: Binding(get: { settings.backgroundMode }, set: { value in
                    guard settings.backgroundMode != value else { return }
                    settings.backgroundMode = value
                    model.refreshBackgroundForCurrentTrack()
                })
            ) { SettingsBackgroundPicture(mode: $0.value, solidColor: settings.backgroundSolidColor) }
            .settingsRow("setting.background_mode")
            SettingsVideoRows(
                shown: video, prefix: "",
                fallback: settings.binding(\.backgroundVideoFallback), aspect: settings.binding(\.backgroundVideoAspect),
                edgeToEdge: settings.binding(\.backgroundVideoEdgeToEdge),
                scale: settings.slider(\.backgroundVideoScale, clamp: AppSettings.clampBackgroundVideoScale)
            )
            SettingsConditionalRow(id: "field.solid_color", shown: solid, controller: "setting.background_mode") {
                SettingsColorRow(title: settings.t("field.solid_color"), hexColor: settings.binding(\.backgroundSolidColor), fallback: "#1e3a8a",
                                 identifier: "settings.color.solid")
            }
            SettingsSliderRow(title: settings.t("setting.brightness"), value: settings.slider(\.backgroundBrightness), range: 0...100, standard: 30)
                .settingsRow("setting.brightness")
            SettingsSliderRow(title: settings.t("setting.blur"), value: settings.slider(\.backgroundBlur), range: 0...100, standard: 20)
                .settingsRow("setting.blur")
            SettingsToggleRow(title: settings.t("setting.noise"), isOn: settings.binding(\.backgroundNoiseEnabled),
                              identifier: "settings.toggle.setting.noise")
                .settingsRow("setting.noise")
            SettingsToggleRow(title: settings.t("setting.reduce_motion"), detail: settings.t("setting.reduce_motion_desc"),
                              isOn: settings.binding(\.backgroundReduceMotionEnabled), identifier: "settings.toggle.setting.reduce_motion")
                .settingsRow("setting.reduce_motion")
            SettingsToggleRow(title: settings.t("setting.artwork_fixed"), isOn: settings.binding(\.backgroundArtworkFixed),
                              identifier: "settings.toggle.setting.artwork_fixed")
                .settingsRow("setting.artwork_fixed")
        }
    }

    @ViewBuilder
    private var typography: some View {
        SettingsPartControl(
            title: settings.t("section.typography"),
            options: [SettingsChoice(value: "main", title: settings.t("settings.typography.main")),
                      SettingsChoice(value: "lyrics", title: settings.t("settings.typography.lyrics"))],
            selection: Binding(get: { navigator.typographyGroup }, set: { group in
                navigator.typographyGroup = group
                navigator.openTypographySlot = nil
            }),
            identifier: "settings.typography.group"
        )
        SettingsGroup {
            ForEach(AppSettings.typographySlots.filter { $0.id.hasPrefix(navigator.typographyGroup + "_") }) { slot in
                SettingsTypographyRow(slot: slot)
            }
        }
    }
}

/// What only matters while a video is the background.
struct SettingsVideoRows: View {
    @EnvironmentObject private var settings: AppSettings
    var shown: Bool
    /// Rows of the current song's background have their own identifiers.
    var prefix: String
    @Binding var fallback: String
    @Binding var aspect: String
    @Binding var edgeToEdge: Bool
    @Binding var scale: Double
    var onScaled: (Bool) -> Void = { _ in }

    var body: some View {
        row("setting.video_fallback") {
            SettingsChoiceRow(title: settings.t("setting.video_fallback"), options: SettingsOptions.videoFallbacks(settings), selection: $fallback,
                              identifier: "settings.choice.\(prefix)setting.video_fallback")
        }
        row("setting.video_aspect") {
            SettingsSegmentedRow(title: settings.t("setting.video_aspect"), options: SettingsOptions.videoAspects(settings), selection: $aspect,
                                 identifier: "settings.choice.\(prefix)setting.video_aspect")
        }
        row("setting.video_edge_to_edge") {
            SettingsToggleRow(title: settings.t("setting.video_edge_to_edge"), isOn: $edgeToEdge,
                              identifier: "settings.toggle.\(prefix)setting.video_edge_to_edge")
        }
        row("setting.video_scale") {
            SettingsSliderRow(title: settings.t("setting.video_scale"), value: $scale, range: 100...180, standard: 100,
                              identifier: "settings.slider.\(prefix)setting.video_scale", onEditingChanged: onScaled)
        }
    }

    private func row<Row: View>(_ key: String, @ViewBuilder content: @escaping () -> Row) -> some View {
        SettingsConditionalRow(id: prefix + key, shown: shown, controller: "setting.background_mode", row: content)
    }
}

/// One text of the player. Its size and weight open under the row; only one row is open at a time.
struct SettingsTypographyRow: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var navigator: SettingsNavigator
    @Environment(\.settingsPalette) private var palette
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    var slot: AppSettings.TypographySlot

    var body: some View {
        let _ = settings.typographyRevision
        let style = settings.typographySettings().style(slot.id)
        let title = settings.t("typography.slot.\(slot.id)")
        let now = "\(style.sizePercent)% · \(settings.t("typography.weight.\(style.weight)"))"
        DisclosureGroup(isExpanded: Binding(get: { navigator.openTypographySlot == slot.id },
                                            set: { navigator.openTypographySlot = $0 ? slot.id : nil })) {
            VStack(alignment: .leading, spacing: 4) {
                SettingsSliderRow(
                    title: settings.t("typography.size"), label: "\(title), \(settings.t("typography.size"))",
                    value: Binding(get: { Double(style.sizePercent) }, set: {
                        settings.setTypographyStyle(slotId: slot.id, sizePercent: Int($0.rounded()), weight: current.weight)
                    }),
                    range: 70...160, standard: Double(slot.defaultSizePercent), identifier: "settings.typography.\(slot.id).size"
                )
                weights(title)
            }
        } label: {
            HStack(spacing: 14) {
                Circle().fill(dot).frame(width: 8, height: 8).accessibilityHidden(true)
                // Beside the name while both fit on one line, otherwise below it.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        Text(title)
                            .settingsText(.label)
                            .foregroundStyle(palette.text)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(now)
                            .settingsText(.value)
                            .monospacedDigit()
                            .foregroundStyle(palette.accentText)
                            .fixedSize()
                    }
                    SettingsRowText(title: title, value: now)
                }
            }
        }
        .disclosureGroupStyle(SettingsDisclosureStyle(hint: settings.t("typography.slot.\(slot.id)_desc"), identifier: "settings.typography.\(slot.id)"))
        .settingsRowSurface(padded: false)
        .settingsRow("typography.\(slot.id)")
    }

    private var current: AppSettings.TypographyStyle { settings.typographySettings().style(slot.id) }

    @ViewBuilder
    private func weights(_ title: String) -> some View {
        let options = SettingsOptions.typographyWeights(settings)
        let selection = Binding(get: { current.weight }, set: {
            settings.setTypographyStyle(slotId: slot.id, sizePercent: current.sizePercent, weight: $0)
        })
        let control = SettingsSegmentedControl(title: title, options: options, selection: selection, identifier: "settings.typography.\(slot.id).weight")
            .padding(.horizontal, SettingsMetrics.rowInset)
            .padding(.bottom, 16)
        if dynamicTypeSize.isAccessibilitySize {
            SettingsChoiceRow(title: title, options: options, selection: selection)
        } else {
            control
        }
    }

    private var dot: Color {
        if slot.id.contains("original") { return palette.layerOriginal }
        if slot.id.contains("pronunciation") { return palette.layerPhonetic }
        if slot.id.contains("translation") { return palette.layerTranslation }
        return slot.id.contains("artist") ? palette.text4 : palette.text3
    }
}

// MARK: - Voices

/// The colours of the voices as rows of swatches; a swatch opens its colour.
struct SettingsSpeakerColors: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var model: AppViewModel
    /// The preview shows the voice whose colour is open.
    @EnvironmentObject private var navigator: SettingsNavigator
    private static let groups = ["normal", "duet", "male", "female"]

    var body: some View {
        let _ = settings.speakerColorRevision
        SettingsGroup {
            SettingsToggleRow(title: settings.t("setting.creator_speaker_colors"), detail: settings.t("setting.creator_speaker_colors_desc"),
                              isOn: settings.binding(\.useSyncCreatorSpeakerColors), identifier: "settings.toggle.setting.creator_speaker_colors")
                .settingsRow("setting.creator_speaker_colors")
            ForEach(Self.groups, id: \.self) { group in
                swatches(group)
                    .settingsRow(group == "normal" ? "speakers.palette" : "speakers.\(group)")
            }
            SettingsActionRow(title: settings.t("button.reset"), identifier: "settings.speakers.reset") {
                settings.resetSpeakerColors()
                model.showSavedToast(settings.t("toast.speaker_colors_reset"))
            }
        }
        .settingsSheet(item: $navigator.editedVoice) { SettingsSpeakerColorSheet(slot: $0) }
    }

    private func swatches(_ group: String) -> some View {
        let slots = AppSettings.speakerColorSlots.filter { $0.id.hasPrefix(group) }
        let colors = settings.speakerColorSettings()
        let row = HStack(spacing: 0) {
            ForEach(slots) { slot in
                Button { navigator.editedVoice = slot } label: {
                    Circle()
                        .fill(Color(hex: colors.hex(slot.id)))
                        .overlay(Circle().strokeBorder(Color.gray.opacity(0.35), lineWidth: 0.5))
                        .frame(width: 32, height: 32)
                        .frame(width: 46, height: 46)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Self.title(slot, settings))
                .accessibilityValue(colors.hex(slot.id).uppercased())
                .accessibilityIdentifier("settings.speaker.\(slot.id)")
            }
        }
        // The outermost circles end where the switch above ends.
        .padding(.trailing, -7)
        let name = SettingsRowText(title: settings.t("speaker_color.\(group)"))
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                ZStack(alignment: .leading) {
                    // As wide as the longest name with a full row of colours, so all rows look the same.
                    ForEach(Self.groups, id: \.self) { Text(settings.t("speaker_color.\($0)")).settingsText(.label).lineLimit(1).hidden() }
                    name
                }
                row.fixedSize().frame(minWidth: 46 * 5 - 7, alignment: .trailing)
            }
            VStack(alignment: .leading, spacing: 6) {
                name
                row.padding(.leading, -7)
            }
        }
        .settingsRowSurface()
    }

    static func title(_ slot: AppSettings.SpeakerColorSlot, _ settings: AppSettings) -> String {
        if slot.id == AppSettings.speakerColorNormal { return settings.t("speaker_color.normal") }
        let name = String(slot.id.prefix { !$0.isNumber })
        return "\(settings.t("speaker_color.\(name)")) \(slot.id.dropFirst(name.count))"
    }
}

private struct SettingsSpeakerColorSheet: View {
    @EnvironmentObject private var settings: AppSettings
    var slot: AppSettings.SpeakerColorSlot

    var body: some View {
        let _ = settings.speakerColorRevision
        let hex = settings.speakerColorSettings().hex(slot.id)
        let name = SettingsSpeakerColors.title(slot, settings)
        SettingsSheet(title: name, close: .leave) {
            VStack(spacing: 8) {
                // On the dark of the lyrics page, which is where the colour will be read.
                Text(SettingsPreviewSamples.tomorrow.original)
                    .font(.pretendard(24, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .foregroundStyle(Color(hex: hex))
                    .frame(maxWidth: .infinity, minHeight: 96)
                    .background(Color(hex: "#121316"), in: RoundedRectangle(cornerRadius: SettingsMetrics.controlRadius, style: .continuous))
                    .padding(.horizontal, 20)
                    .accessibilityHidden(true)
                SettingsColorRow(title: settings.t("speaker_color.hex_hint"), name: name, hexColor: Binding(
                    get: { settings.speakerColorSettings().hex(slot.id) },
                    set: { settings.setSpeakerColor(slotId: slot.id, color: $0) }
                ), fallback: slot.defaultColor, identifier: "settings.color.speaker")
                .padding(.horizontal, SettingsMetrics.sheetInset - SettingsMetrics.rowInset)
            }
        } buttons: {
            EmptyView()
        }
        // The settings show theirs below this sheet.
        .overlay(alignment: .bottom) { SettingsToast(announces: false) }
    }
}
