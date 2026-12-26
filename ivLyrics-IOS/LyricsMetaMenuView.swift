import Combine
import SwiftUI
import UniformTypeIdentifiers

enum LyricsMetaMenuTab: String, CaseIterable, Identifiable {
    case language
    case sync
    case video
    case background
    case lrclib

    var id: String { rawValue }

    var titleKey: String {
        self == .lrclib ? "section.lyrics_providers" : "lyrics.tab.\(rawValue)"
    }
}

/// What the player can turn into from the menu of the current song.
enum LyricsPlayerMode: String {
    case pictureInPicture, vinyl, motion
}

private struct SettingsOpenModeKey: EnvironmentKey {
    static let defaultValue: @MainActor (LyricsPlayerMode) -> Void = { _ in }
}

extension EnvironmentValues {
    /// Closes the settings and opens a player mode in their place.
    var settingsOpenMode: @MainActor (LyricsPlayerMode) -> Void {
        get { self[SettingsOpenModeKey.self] }
        set { self[SettingsOpenModeKey.self] = newValue }
    }
}

// MARK: - Page and popup

/// The current song as a page of the settings.
struct SettingsTrackPage: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var model: AppViewModel
    @EnvironmentObject private var navigator: SettingsNavigator
    @Environment(\.settingsOpenMode) private var openMode

    var body: some View {
        let names = [model.titleText, model.artistText].filter { !$0.trimmed.isEmpty }.joined(separator: " · ")
        let playing = !model.currentTrackKey.isEmpty
        SettingsPage(.menu(.currentTrack), title: settings.t("tab.current_track"),
                     subtitle: playing ? names : settings.t("status.waiting_current_track")) {
            LyricsTrackPanel(tab: $navigator.trackTab, openMode: openMode, needsSong: true)
                .padding(.top, 18)
                .settingsRow("tab.current_track")
        }
    }
}

/// The same panel over the player, opened with a long press on the title or from the lyrics page.
struct LyricsTrackSheet: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var model: AppViewModel
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Binding var tab: LyricsMetaMenuTab
    var openMode: (LyricsPlayerMode) -> Void
    var close: () -> Void
    /// An action closed the menu; a second tap must not run it again while the sheet slides away.
    @State private var closing = false

    var body: some View {
        VStack(spacing: 0) {
            SettingsSheetHeader(title: model.titleText.trimmed.isEmpty ? settings.t("label.no_current_track") : model.titleText,
                                detail: model.artistText.trimmed, closeIdentifier: "lyrics.menu.close", close: .with(close), pinned: true)
                .frame(maxWidth: SettingsMetrics.pageWidth)
            ScrollView {
                LyricsTrackPanel(tab: $tab, openMode: openMode, finish: {
                    closing = true
                    close()
                })
                    .allowsHitTesting(!closing)
                    .padding(.horizontal, SettingsMetrics.pageMargin)
                    .padding(.top, 4)
                    .padding(.bottom, 24)
                    .frame(maxWidth: SettingsMetrics.pageWidth)
                    .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .accessibilityIdentifier("lyrics.menu.scroll")
        }
        .overlay(alignment: .bottom) { SettingsToast() }
        .settingsSheetSurface(settings, raised: false)
        .environment(\.settingsAlwaysDark, true)
        .presentationDetents(dynamicTypeSize.isAccessibilitySize ? [.large] : [.medium, .large])
        .presentationContentInteraction(.scrolls)
    }
}

/// Everything that belongs to the current song. The next song starts afresh. Only a file that is being chosen and a
/// question that names its song stay, and both still count for the song they were begun with.
struct LyricsTrackPanel: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var model: AppViewModel
    @Binding var tab: LyricsMetaMenuTab
    var openMode: (LyricsPlayerMode) -> Void
    /// The popup closes when an action changes the lyrics behind it.
    var finish: () -> Void = {}
    /// The page in the settings is empty without a song.
    var needsSong = false
    @State private var importing = false
    @State private var importTrack: TrackSnapshot?
    @State private var question: SettingsConfirmation?

    var body: some View {
        let song = model.currentTrackKey
        VStack(alignment: .leading, spacing: 0) {
            if !needsSong || !song.isEmpty {
                LyricsTrackSections(tab: $tab, openMode: openMode, finish: finish, importLyrics: importLyrics, removeLyrics: removeLyrics)
                    .id(song)
                    .environment(\.settingsSong, song)
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item], allowsMultipleSelection: false) { result in
            defer { importTrack = nil }
            if case .success(let urls) = result, let url = urls.first, let track = importTrack {
                model.importLocalLyrics(from: url, for: track)
            } else if case .failure(let error) = result, (error as NSError).code != NSUserCancelledError {
                model.showSavedToast(settings.t("lyrics.local.error"))
            }
        }
        .settingsSheet(item: $question) { SettingsConfirmationSheet(question: $0) }
    }

    private func importLyrics() {
        importTrack = model.currentTrack
        importing = true
    }

    private func removeLyrics() {
        guard let track = model.currentTrack else { return }
        question = SettingsConfirmation(title: settings.t("lyrics.local.remove"), message: "\(track.title) · \(track.artist)",
                                        confirm: settings.t("lyrics.local.remove"), destructive: true) { model.removeLocalLyrics(for: track) }
    }
}

private struct LyricsTrackSections: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var model: AppViewModel
    @Environment(\.settingsPalette) private var palette
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.legibilityWeight) private var legibilityWeight
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var tab: LyricsMetaMenuTab
    var openMode: (LyricsPlayerMode) -> Void
    var finish: () -> Void
    var importLyrics: () -> Void
    var removeLyrics: () -> Void
    @StateObject private var video = TrackVideoState()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            modes
            tabs
            VStack(alignment: .leading, spacing: 10) {
                switch tab {
                case .language: TrackLanguageTab(finish: finish)
                case .sync: TrackSyncTab()
                case .video: TrackVideoTab(state: video)
                case .background: TrackBackgroundTab()
                case .lrclib: TrackProviderTab(finish: finish, importLyrics: importLyrics, removeLyrics: removeLyrics)
                }
            }
        }
        .onDisappear { video.cancel() }
    }

    private var modes: some View {
        let playing = model.currentTrack?.hasUsableMetadata == true
        let vinyl = settings.t("vinyl.mode"), motion = settings.t("motion.mode")
        let word = SettingsTextRole.caption.widestWord([vinyl, motion], dynamicTypeSize, bold: legibilityWeight == .bold)
        return SettingsTilesLayout(minimum: word + 12, spacing: 8, lineSpacing: 8) {
            modeTile(.pictureInPicture, title: "PiP", spoken: settings.t("pip.open_lyrics"), symbol: "pip", ready: true)
            modeTile(.vinyl, title: vinyl, symbol: "opticaldisc", ready: playing)
            // Reduce Motion leaves motion lyrics out.
            if !reduceMotion {
                modeTile(.motion, title: motion, symbol: "wand.and.stars", ready: playing && MotionLyricsSong.canPlay(model.lyricsResult))
            }
        }
    }

    /// A mode that cannot open now is dimmed; tapping it says why.
    private func modeTile(_ mode: LyricsPlayerMode, title: String, spoken: String? = nil, symbol: String, ready: Bool) -> some View {
        Button { openMode(mode) } label: {
            VStack(spacing: 7) {
                Image(systemName: symbol)
                    .font(.system(size: 21))
                    .frame(height: 24)
                Text(title)
                    .settingsText(.caption)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(palette.text)
            .opacity(ready ? 1 : 0.45)
            .padding(.horizontal, 5)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 76, maxHeight: .infinity)
        }
        .buttonStyle(TrackTileStyle())
        .accessibilityLabel(spoken ?? title)
        .accessibilityIdentifier("lyrics.menu.\(mode == .pictureInPicture ? "pip" : mode.rawValue)")
    }

    @ViewBuilder
    private var tabs: some View {
        if dynamicTypeSize.isAccessibilitySize {
            SettingsGroup {
                SettingsChoiceRow(title: settings.t("tab.current_track"),
                                  options: LyricsMetaMenuTab.allCases.map { SettingsChoice(value: $0.rawValue, title: settings.t($0.titleKey)) },
                                  selection: Binding(get: { tab.rawValue }, set: { tab = LyricsMetaMenuTab(rawValue: $0) ?? tab }),
                                  identifier: "lyrics.menu.sections")
            }
        } else {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(LyricsMetaMenuTab.allCases) { item in
                            Button { tab = item } label: {
                                Text(settings.t(item.titleKey))
                                    .settingsText(.section)
                                    .lineLimit(1)
                                    .foregroundStyle(tab == item ? palette.inkText : palette.text2)
                                    .padding(.horizontal, 17)
                                    .frame(minHeight: SettingsMetrics.touch)
                                    .background(tab == item ? palette.ink : palette.surface,
                                                in: RoundedRectangle(cornerRadius: SettingsMetrics.controlRadius, style: .continuous))
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(tab == item ? .isSelected : [])
                            .accessibilityIdentifier("lyrics.menu.tab.\(item.rawValue)")
                            .id(item)
                        }
                    }
                }
                .scrollClipDisabled()
                .onAppear { proxy.scrollTo(tab, anchor: .center) }
                .onChange(of: tab) { _, tab in
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { proxy.scrollTo(tab, anchor: .center) }
                }
            }
        }
    }
}

private struct TrackTileStyle: ButtonStyle {
    @Environment(\.settingsPalette) private var palette

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? palette.surface2 : palette.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .contentShape(Rectangle())
    }
}

// MARK: - Language

private struct TrackLanguageTab: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var model: AppViewModel
    @Environment(\.settingsPalette) private var palette
    var finish: () -> Void

    var body: some View {
        SettingsGroup {
            SettingsChoiceRow(
                title: settings.t("lyrics.rule.track_language"),
                options: [SettingsChoice(value: "auto", title: settings.autoSourceLanguageLabel(model.effectiveDetectedLyricsSourceLang))] + SettingsLanguage.all(settings),
                selection: Binding(get: { model.selectedRuleSourceLang }, set: { model.setSelectedRuleSourceLang($0) }),
                valueText: SettingsLanguage.songLanguage(settings, model),
                identifier: "lyrics.menu.language"
            )
            .settingsRow("lyrics.rule.track_language")
            SettingsToggleRow(title: settings.t("lyrics.translation"), isOn: rule(translation: true), identifier: "lyrics.menu.toggle.translation")
            SettingsToggleRow(title: settings.t("lyrics.pronunciation"), isOn: rule(translation: false), identifier: "lyrics.menu.toggle.pronunciation")
        }
        SettingsWords(settings.t("lyrics.rule.save_target") + " · " + SettingsLanguage.target(settings, model))
            .settingsText(.detail)
            .foregroundStyle(palette.text3)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, SettingsMetrics.rowInset)
            .padding(.bottom, 4)
        SettingsGroup {
            SettingsActionRow(title: settings.t("lyrics.regenerate_supplements"), busy: model.lyricsGenerationLoadingText != nil,
                              identifier: "lyrics.menu.regenerate") {
                model.saveAiSettingsAndRegenerate()
                finish()
            }
            .disabled(model.lyricsResult.lines.isEmpty || model.lyricsGenerationLoadingText != nil)
            .settingsRow("lyrics.regenerate_supplements")
            if settings.culturalAnnotationsEnabled {
                SettingsActionRow(title: settings.t("button.regenerate_cultural_annotations"), busy: model.culturalAnnotationsLoading,
                                  identifier: "lyrics.menu.regenerate_cultural") {
                    model.regenerateCulturalAnnotations()
                    finish()
                }
                .disabled(model.culturalAnnotationsLoading)
            }
        }
    }

    /// The rule of the song's language, so it applies to every song in that language.
    private func rule(translation: Bool) -> Binding<Bool> {
        let language = model.effectiveSelectedRuleSourceLang
        return Binding(
            get: {
                _ = settings.languageRulesRevision
                let rule = settings.languageRule(for: language)
                return translation ? rule.translationEnabled : rule.pronunciationEnabled
            },
            set: { enabled in
                let rule = settings.languageRule(for: language)
                settings.setLanguageRule(
                    sourceLang: language,
                    translationEnabled: translation ? enabled : rule.translationEnabled,
                    pronunciationEnabled: translation ? rule.pronunciationEnabled : enabled,
                    targetLang: settings.outputLang
                )
                model.reloadLyrics(bypassCache: true)
            }
        )
    }
}

// MARK: - Sync

/// One timing offset: its value with a way back to zero, the steps like a number line, and what it applies to.
struct SettingsOffsetRow: View {
    @Environment(\.settingsPalette) private var palette
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.legibilityWeight) private var legibilityWeight
    var identifier: String
    var title: String
    var detail: String
    var value: Int
    var resetTitle: String
    var available = true
    var set: (Int) -> Void

    var body: some View {
        let font = SettingsTextRole.section.uiFont(dynamicTypeSize, bold: legibilityWeight == .bold)
        let widest = SettingsOffset.steps.map { (SettingsOffset.number($0) as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        VStack(alignment: .leading, spacing: 10) {
            SettingsRowLayout(spacing: 4, spacingBelow: 4) {
                SettingsRowText(title: title).accessibilityHidden(true)
                HStack(spacing: 0) {
                    Text(available ? SettingsOffset.text(value) : "–")
                        .settingsText(.labelStrong)
                        .monospacedDigit()
                        .foregroundStyle(palette.accentText)
                        .accessibilityLabel("\(title), \(SettingsOffset.text(value))")
                        .accessibilityIdentifier("lyrics.menu.offset.\(identifier).value")
                    if available && value != 0 {
                        SettingsIconButton(systemImage: "arrow.counterclockwise", label: resetTitle) { set(0) }
                            .accessibilityIdentifier("lyrics.menu.offset.\(identifier).reset")
                            .padding(.trailing, -14)
                    }
                }
                .frame(minHeight: SettingsMetrics.touch)
            }
            // Wide enough for a finger, also on a narrow phone.
            SettingsTilesLayout(minimum: max(SettingsMetrics.touch, widest * 0.7 + 6), spacing: 6, lineSpacing: 6) {
                ForEach(SettingsOffset.steps, id: \.self) { step in
                    Button { set(value + step) } label: {
                        Text(SettingsOffset.number(step))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .buttonStyle(OffsetStepStyle())
                    .accessibilityLabel("\(title), \(SettingsOffset.text(step))")
                    .accessibilityIdentifier("lyrics.menu.offset.\(identifier).delta.\(step)")
                }
            }
            .environment(\.layoutDirection, .leftToRight)
            if !detail.isEmpty {
                SettingsWords(detail)
                    .settingsText(.detail)
                    .foregroundStyle(palette.text3)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
            }
        }
        .padding(.top, -4)
        .padding(.bottom, 4)
        .settingsRowSurface()
        .disabled(!available)
    }
}

private struct OffsetStepStyle: ButtonStyle {
    @Environment(\.settingsPalette) private var palette
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .settingsText(.section)
            .foregroundStyle(palette.text)
            .frame(maxWidth: .infinity, minHeight: SettingsMetrics.touch)
            .background(configuration.isPressed ? palette.surface4 : palette.surface2, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .opacity(isEnabled ? 1 : 0.4)
            .contentShape(Rectangle())
    }
}

/// The offset of every song and the one of the connected Bluetooth device.
struct SettingsSharedOffsetRows: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var model: AppViewModel

    var body: some View {
        SettingsOffsetRow(identifier: "global", title: settings.t("lyrics.global_sync.title"), detail: settings.t("lyrics.global_sync.help"),
                          value: model.globalOffsetMs, resetTitle: settings.t("lyrics.global_sync.reset")) { model.setGlobalOffsetMs($0, notify: false) }
            .settingsRow("lyrics.global_sync.title")
        SettingsOffsetRow(identifier: "bluetooth", title: settings.t("lyrics.bluetooth_sync.title"),
                          detail: (model.hasBluetoothAudioDevice
                                   ? settings.tf("lyrics.bluetooth_sync.device_scope", model.bluetoothAudioDeviceName)
                                   : settings.t("lyrics.bluetooth_sync.no_device")) + "\n" + settings.t("lyrics.bluetooth_sync.help"),
                          value: model.bluetoothOffsetMs, resetTitle: settings.t("lyrics.bluetooth_sync.reset"),
                          available: model.hasBluetoothAudioDevice) { model.setBluetoothOffsetMs($0, notify: false) }
            .settingsRow("lyrics.bluetooth_sync.title")
    }
}

private struct TrackSyncTab: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var model: AppViewModel

    var body: some View {
        let playing = !model.currentTrackKey.isEmpty
        let parts = [model.trackOffsetMs, model.globalOffsetMs, model.bluetoothOffsetMs].filter { $0 != 0 }
        SettingsGroup {
            SettingsOffsetRow(
                identifier: "track", title: settings.t("lyrics.sync.title"),
                detail: (playing ? settings.tf("lyrics.sync.track_scope", model.titleText) : settings.t("lyrics.sync.no_track"))
                    + "\n" + settings.t("lyrics.sync.help"),
                value: model.trackOffsetMs, resetTitle: settings.t("lyrics.sync.reset"), available: playing
            ) { model.setTrackOffsetMs($0, notify: false) }
            .settingsRow("lyrics.sync.title")
            SettingsSharedOffsetRows()
            if parts.count > 1 {
                // What the lyrics use in the end.
                SettingsStatusRow(text: parts.map(SettingsOffset.number).joined(separator: "  ") + "  =  " + SettingsOffset.text(parts.reduce(0, +)),
                                  identifier: "lyrics.menu.offset.total")
            }
        }
    }
}

// MARK: - Video

/// What was typed and loaded for the video of one song. A look at another tab keeps it.
@MainActor
private final class TrackVideoState: ObservableObject {
    @Published var address = ""
    @Published var addressInvalid = false
    @Published var community: [YouTubeVideoInfo] = []
    @Published var communityNote = ""
    @Published var communityLoading = false
    @Published var selecting = false
    var communityTask: Task<Void, Never>?
    var selectionTask: Task<Void, Never>?

    func cancel() {
        communityTask?.cancel()
        selectionTask?.cancel()
        communityLoading = false
        selecting = false
    }
}

private struct TrackVideoTab: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var model: AppViewModel
    @Environment(\.settingsPalette) private var palette
    @ObservedObject var state: TrackVideoState

    var body: some View {
        SettingsGroup {
            SettingsRowText(title: settings.t("video.choose"), value: currentTitle)
                .settingsRowSurface()
                .accessibilityElement(children: .combine)
                .settingsRow("video.choose")
            VStack(alignment: .leading, spacing: 10) {
                SettingsTextField(title: settings.t("video.url"), prompt: settings.t("video.url"), text: $state.address, kind: .address,
                                  identifier: "lyrics.menu.video.url", invalid: state.addressInvalid)
                if state.addressInvalid {
                    Text(settings.t("video.invalid")).settingsText(.detail).foregroundStyle(palette.danger)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !state.address.trimmed.isEmpty {
                    Button(action: applyAddress) { SettingsButtonLabel(title: settings.t("button.done"), busy: state.selecting) }
                        .buttonStyle(SettingsButtonStyle(kind: .primary, fullWidth: true))
                        .disabled(state.selecting)
                        .accessibilityIdentifier("lyrics.menu.video.apply")
                }
            }
            .settingsRowSurface()
            SettingsActionRow(title: settings.t("label.auto"), identifier: "lyrics.menu.video.auto") {
                state.address = ""
                state.addressInvalid = false
                select(nil)
            }
            .disabled(state.selecting)
            SettingsActionRow(title: settings.t("video.community"), busy: state.communityLoading, identifier: "lyrics.menu.video.community", action: loadCommunity)
                .disabled(state.communityLoading || state.selecting)
                .settingsRow("video.community")
            if !state.communityNote.isEmpty { SettingsStatusRow(text: state.communityNote) }
        }
        .disabled(model.currentTrackKey.isEmpty)
        if !state.community.isEmpty {
            SettingsGroup {
                ForEach(state.community, id: \.youtubeVideoId) { video in
                    let chosen = video.youtubeVideoId == model.youtubeInfo?.youtubeVideoId
                    Button { select(video) } label: {
                        HStack(spacing: 12) {
                            SettingsRowText(title: name(video))
                            Image(systemName: "checkmark")
                                .font(.system(.callout, weight: .semibold))
                                .foregroundStyle(palette.accentText)
                                .opacity(chosen ? 1 : 0)
                                .accessibilityHidden(true)
                        }
                    }
                    .buttonStyle(SettingsRowButtonStyle())
                    .disabled(state.selecting)
                    .accessibilityAddTraits(chosen ? .isSelected : [])
                }
            }
        }
        SettingsGroup {
            SettingsOffsetRow(
                identifier: "video", title: settings.t("lyrics.video_sync.title"),
                detail: settings.tf("lyrics.video_sync.track_scope", model.titleText) + "\n" + settings.t("lyrics.video_sync.help"),
                value: model.videoOffsetMs, resetTitle: settings.t("lyrics.video_sync.reset"), available: !model.currentTrackKey.isEmpty
            ) { model.setVideoOffsetMs($0, notify: false) }
            .settingsRow("lyrics.video_sync.title")
            SettingsActionRow(title: settings.t("video.share"), detail: settings.t("video.share_desc"), busy: model.videoTimingShareInFlight,
                              identifier: "lyrics.menu.video.share") {
                Task { await model.shareCurrentVideoTiming() }
            }
            .disabled(state.selecting || model.videoTimingShareInFlight || model.currentVideoTimingSubmission == nil)
            // Sharing needs the Discord account, which the App Store build leaves out.
            .omittedFromAppStoreBuild()
        }
    }

    private var currentTitle: String { model.youtubeInfo.map(name) ?? settings.t("label.auto") }

    private func name(_ video: YouTubeVideoInfo) -> String {
        video.youtubeTitle.trimmed.isEmpty ? video.youtubeVideoId : video.youtubeTitle
    }

    private func applyAddress() {
        guard !state.address.trimmed.isEmpty else { state.addressInvalid = false; return }
        guard let id = YouTubeVideoSelection.extractId(state.address), let track = model.currentTrack else { state.addressInvalid = true; return }
        state.addressInvalid = false
        select(YouTubeVideoInfo(isrc: track.isrc, spotifyTrackId: track.trackId, youtubeVideoId: id, youtubeTitle: "",
                                hasCaptionStartTime: false, captionStartTimeSeconds: 0, autoGenerated: false, submitterId: ""))
    }

    private func select(_ video: YouTubeVideoInfo?) {
        let key = model.currentTrackKey
        state.selectionTask?.cancel()
        state.selecting = true
        state.selectionTask = Task {
            guard !Task.isCancelled, key == model.currentTrackKey else { return }
            await model.selectTrackVideo(video, trackKey: key)
            guard !Task.isCancelled else { return }
            state.selecting = false
        }
    }

    private func loadCommunity() {
        let key = model.currentTrackKey
        state.communityTask?.cancel()
        state.communityLoading = true
        state.communityNote = ""
        state.community = []
        state.communityTask = Task {
            let videos = try? await model.communityVideosForCurrentTrack()
            guard !Task.isCancelled, key == model.currentTrackKey else { return }
            state.communityLoading = false
            state.community = videos ?? []
            state.communityNote = videos == nil ? settings.t("video.failed") : (state.community.isEmpty ? settings.t("video.empty") : "")
        }
    }
}

// MARK: - Background

/// Without a background of its own the song follows the settings, so there is nothing to adjust.
private struct TrackBackgroundTab: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var model: AppViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var own: AppSettings.BackgroundSettings? {
        _ = settings.backgroundSettingsRevision
        return settings.trackBackgroundSettings(model.currentTrackKey)
    }

    private var current: AppSettings.BackgroundSettings { settings.effectiveBackgroundSettings(trackKey: model.currentTrackKey) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SettingsGroup {
                SettingsToggleRow(title: settings.t("lyrics.background.override"), isOn: Binding(get: { own != nil }, set: { enabled in
                    guard !model.currentTrackKey.isEmpty else { return }
                    if enabled {
                        settings.setTrackBackgroundSettings(model.currentTrackKey, settings.globalBackgroundSettings)
                    } else {
                        settings.clearTrackBackgroundSettings(model.currentTrackKey)
                        settings.clearTrackBackgroundSettings(model.lyricsTrackKey)
                    }
                    model.refreshBackgroundForCurrentTrack()
                }), identifier: "settings.toggle.track_background")
                .disabled(model.currentTrackKey.isEmpty)
                .settingsRow("lyrics.background.override")
            }
            if own != nil {
                details.transition(.opacity)
            }
        }
        .animation(SettingsMotion.change(reduceMotion), value: own != nil)
        .animation(SettingsMotion.change(reduceMotion), value: current.mode)
        .animation(SettingsMotion.change(reduceMotion), value: current.videoFallback)
    }

    private var details: some View {
        let video = current.mode == AppSettings.backgroundVideo
        let solid = current.mode == AppSettings.backgroundSolid || (video && current.videoFallback == AppSettings.backgroundSolid)
        return SettingsGroup {
            SettingsPictureTiles(
                title: settings.t("setting.background_mode"), options: SettingsOptions.backgroundModes(settings),
                selection: Binding(get: { current.mode }, set: { mode in
                    guard current.mode != mode else { return }
                    edit { $0.mode = mode }
                    model.refreshBackgroundForCurrentTrack()
                })
            ) { SettingsBackgroundPicture(mode: $0.value, solidColor: current.solidColor) }
            SettingsVideoRows(
                shown: video, prefix: "track.",
                fallback: Binding(get: { current.videoFallback }, set: { value in edit { $0.videoFallback = AppSettings.normalizeVideoFallback(value) } }),
                aspect: Binding(get: { current.videoAspect }, set: { value in edit { $0.videoAspect = AppearancePolicy.videoAspect(value) } }),
                edgeToEdge: Binding(get: { current.videoEdgeToEdge }, set: { value in edit { $0.videoEdgeToEdge = value } }),
                scale: Binding(get: { Double(current.videoScale) }, set: { value in
                    edit { $0.videoScale = AppSettings.clampBackgroundVideoScale(Int(value.rounded())) }
                })
            )
            if solid {
                SettingsColorRow(title: settings.t("field.solid_color"),
                                 hexColor: Binding(get: { current.solidColor }, set: { value in edit { $0.solidColor = value } }),
                                 fallback: "#1e3a8a", identifier: "settings.color.track")
                    .transition(.opacity)
            }
            SettingsSliderRow(title: settings.t("setting.brightness"),
                              value: Binding(get: { Double(current.brightness) }, set: { value in edit { $0.brightness = Int(value.rounded()) } }),
                              range: 0...100, standard: 30, identifier: "lyrics.menu.background.brightness")
            SettingsSliderRow(title: settings.t("setting.blur"),
                              value: Binding(get: { Double(current.blur) }, set: { value in edit { $0.blur = Int(value.rounded()) } }),
                              range: 0...100, standard: 20, identifier: "lyrics.menu.background.blur")
            SettingsToggleRow(title: settings.t("setting.noise"),
                              isOn: Binding(get: { current.noise }, set: { value in edit { $0.noise = value } }),
                              identifier: "settings.toggle.track.noise")
            SettingsToggleRow(title: settings.t("setting.reduce_motion"), detail: settings.t("setting.reduce_motion_desc"),
                              isOn: Binding(get: { current.reduceMotion }, set: { value in edit { $0.reduceMotion = value } }),
                              identifier: "settings.toggle.track.reduce_motion")
        }
    }

    private func edit(_ change: (inout AppSettings.BackgroundSettings) -> Void) {
        guard !model.currentTrackKey.isEmpty, var next = own else { return }
        change(&next)
        settings.setTrackBackgroundSettings(model.currentTrackKey, next)
    }
}

// MARK: - Provider, local lyrics and manual search

private struct TrackProviderTab: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var model: AppViewModel
    @Environment(\.settingsPalette) private var palette
    var finish: () -> Void
    var importLyrics: () -> Void
    var removeLyrics: () -> Void

    var body: some View {
        SettingsGroup {
            SettingsChoiceRow(
                title: settings.t("section.lyrics_providers"),
                options: [SettingsChoice(value: "", title: settings.t("label.auto"))]
                    + AppSettings.lyricsProviders.map { SettingsChoice(value: $0.id, title: $0.name) },
                selection: Binding(get: { settings.selectedLyricsProvider(trackKey: model.currentTrackKey) }, set: { value in
                    if value != settings.selectedLyricsProvider(trackKey: model.currentTrackKey) { model.selectTrackLyricsProvider(value) }
                }),
                identifier: "lyrics.menu.provider"
            )
            .disabled(model.currentTrackKey.isEmpty)
            SettingsActionRow(title: settings.t("lyrics.local.import"), detail: settings.t("lyrics.local.description"), identifier: "lyrics.local.import",
                              action: importLyrics)
                .disabled(model.currentTrack == nil)
                .settingsRow("lyrics.local.import")
            SettingsActionRow(title: settings.t("lyrics.local.remove"), role: .danger, identifier: "lyrics.local.remove", action: removeLyrics)
                .disabled(model.currentTrack == nil)
                .settingsRow("lyrics.local.remove")
        }
        SettingsSection(settings.t("lyrics.lrclib_search.title"), detail: settings.t("lyrics.lrclib_search.desc")) {
            search
            if !model.manualCandidates.isEmpty { results }
        }
        .settingsRow("lyrics.lrclib_search.title")
    }

    private var search: some View {
        SettingsGroup {
            VStack(alignment: .leading, spacing: 10) {
                SettingsTextField(title: settings.t("lyrics.lrclib_search.field_title"), prompt: settings.t("lyrics.lrclib_search.title_hint"),
                                  text: $model.inputTitle, identifier: "lyrics.menu.search.title")
                SettingsTextField(title: settings.t("lyrics.lrclib_search.field_artist"), prompt: settings.t("lyrics.lrclib_search.artist_hint"),
                                  text: $model.inputArtist, identifier: "lyrics.menu.search.artist")
                Button { model.searchManualCandidates() } label: {
                    SettingsButtonLabel(title: settings.t("lyrics.lrclib_search.button"), busy: model.searchingManualCandidates)
                }
                .buttonStyle(SettingsButtonStyle(kind: .primary, fullWidth: true))
                .disabled(model.searchingManualCandidates || model.inputTitle.trimmed.isEmpty)
                .accessibilityIdentifier("lyrics.menu.search.submit")
            }
            .padding(.vertical, 6)
            .settingsRowSurface()
            if !model.manualLrclibStatus.trimmed.isEmpty {
                SettingsStatusRow(text: model.manualLrclibStatus, identifier: "lyrics.menu.search.status")
            }
        }
    }

    private var results: some View {
        SettingsGroup {
            ForEach(model.manualCandidates) { candidate in
                Button {
                    model.applyManualCandidate(candidate)
                    finish()
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(candidate.trackName.trimmed.isEmpty ? "LRCLIB #\(candidate.id)" : candidate.trackName)
                            .settingsText(.label)
                            .foregroundStyle(palette.text)
                        let names = [candidate.artistName, candidate.albumName].filter { !$0.trimmed.isEmpty }.joined(separator: " · ")
                        if !names.isEmpty {
                            Text(names).settingsText(.detail).foregroundStyle(palette.text2)
                        }
                        Text(facts(candidate)).settingsText(.detail).monospacedDigit().foregroundStyle(palette.text3)
                    }
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(SettingsRowButtonStyle())
            }
        }
    }

    private func facts(_ candidate: ManualLrclibCandidate) -> String {
        var facts = [settings.t(candidate.instrumental ? "lyrics.lrclib_search.instrumental"
                                : (candidate.synced ? "lyrics.lrclib_search.synced" : "lyrics.lrclib_search.plain"))]
        if candidate.durationSeconds > 0 {
            let seconds = max(0, Int((candidate.durationSeconds * 1000).rounded()) / 1000)
            facts.append(String(format: "%d:%02d", seconds / 60, seconds % 60))
        }
        if !candidate.isrc.trimmed.isEmpty { facts.append(candidate.isrc) }
        if candidate.id > 0 { facts.append("#\(candidate.id)") }
        return facts.joined(separator: " · ")
    }
}
