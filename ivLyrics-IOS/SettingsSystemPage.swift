import SwiftUI
import UIKit

/// Accounts, connections, shared timing, updates and tools.
struct SettingsSystemPage: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var model: AppViewModel
    @EnvironmentObject private var navigator: SettingsNavigator
    @State private var question: SettingsConfirmation?

    var body: some View {
        SettingsPage(.menu(.system), title: settings.t("tab.system"), changes: [
            model.creatorAccountConnected, settings.spotifyWebAPIEnabled, model.spotifyWebAPIAuthorizationStored, model.spotifyValidationStatus
        ]) {
            SettingsSection(settings.t("section.account")) { account }
                .omittedFromAppStoreBuild()
            SettingsSection(settings.t("cloud_sync.section"), detail: settings.t("cloud_sync.section_desc")) { cloud }
                .settingsRow("cloud_sync.section")
                .omittedFromAppStoreBuild()
            SettingsSection(settings.t("section.spotify_api"), detail: settings.firstSentence("section.spotify_api_option_desc")) { spotify }
            SettingsSection(settings.t("lyrics.tab.sync")) { SettingsGroup { SettingsSharedOffsetRows() } }
            SettingsSection(settings.t("section.update")) { update }
                .omittedFromAppStoreBuild()
            SettingsSection(settings.t("section.tools")) { toolRows }
        }
        .settingsSheet(item: $question) { SettingsConfirmationSheet(question: $0) }
    }

    // MARK: Account and cloud

    private var account: some View {
        SettingsGroup {
            SettingsStatusRow(text: model.creatorPrivacyStatusText, busy: model.creatorPrivacyRequestInFlight, identifier: "settings.account.status")
                .settingsRow("account.discord")
            if model.creatorAccountConnected {
                SettingsToggleRow(title: settings.t("creator_privacy.private_title"), detail: settings.t("creator_privacy.private_desc"),
                                  isOn: Binding(get: { model.creatorPrivacyIsPrivate }, set: { model.setCreatorPrivacy($0) }),
                                  identifier: "settings.toggle.creator_privacy")
                    .disabled(!model.creatorPrivacyCanEdit)
                    .settingsRow("account.private")
                    .transition(.opacity)
                SettingsActionRow(title: settings.t("creator_privacy.refresh"), identifier: "settings.account.refresh") { model.refreshCreatorPrivacy() }
                    .disabled(model.creatorPrivacyRequestInFlight)
                    .transition(.opacity)
                SettingsActionRow(title: settings.t("creator_privacy.disconnect"), role: .danger, identifier: "settings.account.sign_out") {
                    model.disconnectCreatorAccount()
                }
                .disabled(model.creatorPrivacyRequestInFlight)
                .transition(.opacity)
            } else {
                SettingsActionRow(title: settings.t("creator_privacy.login"), busy: model.creatorPrivacyLoginInProgress, identifier: "settings.account.sign_in") {
                    model.startCreatorAccountLogin()
                }
                .disabled(model.creatorPrivacyRequestInFlight || model.creatorPrivacyLoginInProgress)
                .settingsRow("account.private")
                .transition(.opacity)
            }
        }
    }

    @ViewBuilder
    private var cloud: some View {
        SettingsGroup {
            SettingsStatusRow(text: model.cloudSettingsStatusText, tone: model.cloudSettingsSupportBlocked ? .warn : .plain,
                              busy: model.cloudSettingsRequestInFlight, identifier: "settings.cloud.status")
            if model.creatorAccountConnected {
                SettingsActionRow(title: settings.t("cloud_sync.refresh"), identifier: "settings.cloud.refresh") { model.refreshCloudSettings() }
                    .disabled(!model.cloudSettingsActionsEnabled)
                    .settingsRow("cloud_sync.refresh")
                    .transition(.opacity)
                SettingsActionRow(title: settings.t("cloud_sync.upload"), identifier: "settings.cloud.upload") { model.uploadCloudSettings() }
                    .disabled(!model.cloudSettingsActionsEnabled)
                    .settingsRow("cloud_sync.upload")
                    .transition(.opacity)
                SettingsActionRow(title: settings.t("cloud_sync.apply"), identifier: "settings.cloud.apply") {
                    question = SettingsConfirmation(title: settings.t("cloud_sync.apply"), message: settings.t("cloud_sync.confirm_apply"),
                                                    confirm: settings.t("cloud_sync.apply")) { model.applyCloudSettings() }
                }
                .disabled(!model.cloudSettingsCanApply)
                .settingsRow("cloud_sync.apply")
                .transition(.opacity)
            }
        }
        if model.creatorAccountConnected {
            // Deleting the cloud copy sits apart from the everyday actions.
            SettingsGroup {
                SettingsActionRow(title: settings.t("cloud_sync.delete"), role: .danger, identifier: "settings.cloud.delete") {
                    question = SettingsConfirmation(title: settings.t("cloud_sync.delete"), message: settings.t("cloud_sync.confirm_delete"),
                                                    confirm: settings.t("cloud_sync.delete"), destructive: true) { model.deleteCloudSettings() }
                }
                .disabled(!model.cloudSettingsActionsEnabled)
                .settingsRow("cloud_sync.delete")
            }
            .transition(.opacity)
        }
    }

    // MARK: Spotify

    @ViewBuilder
    private var spotify: some View {
        SettingsGroup {
            SettingsRowText(title: settings.t("field.live_source"), value: liveSource)
                .settingsRowSurface()
                .accessibilityElement(children: .combine)
                .settingsRow("field.live_source")
            SettingsActionRow(title: settings.t(model.spotifyLivePolling ? "spotify.live.stop" : "spotify.live.connect"), identifier: "settings.spotify.live") {
                model.spotifyLivePolling ? model.stopSpotifyLivePolling() : model.connectSpotifyUserAndStartPolling()
            }
        }
        SettingsGroup {
            SpotifyGuideRow()
                .settingsRow("spotify.setup.guide")
            SettingsStackRow(title: settings.t("field.spotify_client_id")) {
                SettingsTextField(title: settings.t("field.spotify_client_id"), text: settings.binding(\.spotifyClientId), kind: .address,
                                  identifier: "settings.spotify.client_id")
            }
            .settingsRow("field.spotify_client_id")
            SettingsStackRow(title: settings.t("field.spotify_client_secret"), detail: settings.t("field.spotify_client_secret_role")) {
                SettingsTextField(title: settings.t("field.spotify_client_secret"), text: settings.binding(\.spotifyClientSecret), kind: .secret,
                                  identifier: "settings.spotify.client_secret")
            }
            .settingsRow("field.spotify_client_secret")
            SettingsCopyRow(title: settings.t("field.redirect_uri"), value: SpotifyRedirectConfiguration.uri)
                .settingsRow("field.redirect_uri")
            if !model.spotifyValidationStatus.trimmed.isEmpty {
                SettingsStatusRow(text: model.spotifyValidationStatus, tone: model.spotifyCredentialsValidationFailed ? .danger : .plain,
                                  identifier: "settings.spotify.status")
                    .transition(.opacity)
            }
            SettingsActionRow(title: settings.t(model.spotifyCredentialsValidationInFlight ? "spotify.validate_checking" : "button.spotify_save"),
                              busy: model.spotifyCredentialsValidationInFlight, identifier: "settings.spotify.save") {
                model.validateSpotifyApiCredentials(reloadOnChange: true)
            }
            .disabled(model.spotifyCredentialsValidationInFlight)
            .settingsRow("button.spotify_save")
        }
        SettingsGroup {
            SettingsToggleRow(title: settings.t("setting.spotify_web_api"), detail: settings.t("setting.spotify_web_api_desc"),
                              isOn: Binding(get: { settings.spotifyWebAPIEnabled }, set: { model.setSpotifyWebAPIEnabled($0) }),
                              identifier: "settings.toggle.spotify_web_api")
                .settingsRow("setting.spotify_web_api")
            if settings.spotifyWebAPIEnabled {
                SettingsStatusRow(text: settings.t(model.spotifyWebAPIConnected ? "setting.spotify_web_api_status_connected"
                                                   : "setting.spotify_web_api_status_pending"),
                                  tone: model.spotifyWebAPIConnected ? .ok : .warn, identifier: "settings.spotify.web_api.status")
                    .transition(.opacity)
            }
            if model.spotifyWebAPIAuthorizationStored {
                SettingsActionRow(title: settings.t("spotify.disconnect_oauth"), detail: settings.t("spotify.disconnect_oauth_desc"), role: .danger,
                                  identifier: "settings.spotify.disconnect") { model.disconnectSpotifyUser() }
                    .settingsRow("spotify.disconnect_oauth")
                    .transition(.opacity)
            }
        }
    }

    private var liveSource: String {
        settings.t(model.spotifyAppRemoteConnected ? "spotify.source.app_remote"
                   : (model.spotifyLivePolling ? "spotify.source.web_api" : "spotify.source.off"))
    }

    // MARK: Update and tools

    private var update: some View {
        SettingsGroup {
            SettingsStatusRow(text: model.updateStatus.trimmed.isEmpty ? settings.t("update.status_idle") : model.updateStatus,
                              busy: model.updateCheckInFlight, identifier: "settings.update.status")
            SettingsActionRow(title: settings.t("update.check"), identifier: "settings.update.check") { model.checkForUpdates(manual: true) }
                .disabled(model.updateCheckInFlight)
                .settingsRow("update.check")
            SettingsActionRow(title: settings.t("button.open_release"), role: .link, identifier: "settings.update.release") { model.openUpdateReleasePage() }
                .settingsRow("update.release")
        }
    }

    @ViewBuilder
    private var toolRows: some View {
        SettingsGroup {
            SettingsActionRow(title: settings.t("button.reload_current"), identifier: "settings.tools.reload") { model.reloadLyrics(bypassCache: true) }
                .settingsRow("button.reload_current")
            NavigationLink(value: SettingsRoute.log) {
                SettingsTapRowLabel(text: SettingsRowText(title: settings.t("button.debug_log")), symbol: "chevron.forward")
            }
            .buttonStyle(SettingsRowButtonStyle())
            .accessibilityIdentifier("settings.tools.log")
            .settingsRow("button.debug_log")
            SettingsActionRow(title: settings.t("button.ai_cache_clear"), identifier: "settings.tools.clear_ai") {
                question = SettingsConfirmation(title: settings.t("button.ai_cache_clear"), message: settings.t("settings.confirm.irreversible"),
                                                confirm: settings.t("button.ai_cache_clear"), destructive: true) { model.clearAiCaches() }
            }
            .settingsRow("button.ai_cache_clear")
        }
        // Data-deleting actions sit in their own block, away from everyday tools.
        SettingsGroup {
            SettingsActionRow(title: settings.t("button.clear_current"), role: .danger, identifier: "settings.tools.clear_current") {
                model.clearCachesForCurrentTrack()
            }
            .settingsRow("button.clear_current")
            SettingsActionRow(title: settings.t("button.clear_all"), role: .danger, identifier: "settings.tools.clear_all") {
                question = SettingsConfirmation(title: settings.t("button.clear_all"), message: settings.t("settings.confirm.irreversible"),
                                                confirm: settings.t("button.clear_all"), destructive: true) { model.clearAllCaches() }
            }
            .settingsRow("button.clear_all")
        }
    }
}

// MARK: - Spotify setup guide

/// A value to paste elsewhere. A tap anywhere on it copies it, and the symbol confirms that.
struct SettingsCopyRow: View {
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.settingsPalette) private var palette
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    var title: String
    var value: String
    /// In the guide the value is a field of its own; in a group it is a row.
    var boxed = false
    @State private var copied = false

    var body: some View {
        let label = HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .settingsText(boxed ? .caption : .label)
                    .foregroundStyle(boxed ? palette.text3 : palette.text)
                Text(verbatim: value)
                    .settingsText(.value)
                    // An address reads best in one piece; larger text wraps.
                    .lineLimit(dynamicTypeSize > .large ? nil : 1)
                    .minimumScaleFactor(0.8)
                    .foregroundStyle(boxed ? palette.text : palette.accentText)
                    .environment(\.layoutDirection, .leftToRight)
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .font(.system(.subheadline))
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .foregroundStyle(copied ? palette.ok : palette.text3)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 24)
        }
        Group {
            if boxed {
                Button(action: copy) {
                    label
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .background(palette.surface2, in: RoundedRectangle(cornerRadius: SettingsMetrics.controlRadius, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                Button(action: copy) { label }.buttonStyle(SettingsRowButtonStyle())
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(settings.t("button.copy")), \(title)")
        .accessibilityValue(value)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, copy)
        .accessibilityIdentifier("settings.copy.\(value)")
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(2))
            withAnimation { copied = false }
        }
    }

    private func copy() {
        UIPasteboard.general.string = value
        withAnimation { copied = true }
        UIAccessibility.post(notification: .announcement, argument: settings.tf("toast.copied_format", value))
    }
}

/// Opens the guide; used by the settings and by the setup.
struct SpotifyGuideRow: View {
    @EnvironmentObject private var settings: AppSettings
    var identifier = "spotify.setup.open"
    @State private var reading = false

    var body: some View {
        SettingsActionRow(title: settings.t("spotify.setup.guide"), identifier: identifier) { reading = true }
            .settingsSheet(isPresented: $reading) { SpotifyGuideSheet() }
    }
}

/// How to register an app on Spotify's dashboard: numbered steps with the values to copy.
struct SpotifyGuideSheet: View {
    static let dashboardURL = "https://developer.spotify.com/dashboard"

    @EnvironmentObject private var settings: AppSettings
    @Environment(\.openURL) private var openURL

    private var values: [(title: String, value: String)?] {
        [
            (settings.t("spotify.copy.dashboard_url"), Self.dashboardURL),
            (settings.t("spotify.copy.app_name"), "trackinfo"),
            (settings.t("spotify.copy.app_description"), "trackinfo"),
            (settings.t("spotify.copy.redirect_uri"), SpotifyRedirectConfiguration.uri),
            nil,
            nil
        ]
    }

    var body: some View {
        SettingsGuideFrame(title: settings.t("spotify.setup.guide")) {
            ForEach(Array(values.enumerated()), id: \.offset) { index, value in
                SettingsGuideStep(number: index + 1, title: settings.t("spotify.step\(index).title"), text: settings.t("spotify.step\(index).desc")) {
                    if let value { SettingsCopyRow(title: value.title, value: value.value, boxed: true) }
                }
            }
        } footer: {
            Button { if let url = URL(string: Self.dashboardURL) { openURL(url) } } label: {
                SettingsButtonLabel(title: settings.t("button.open_browser"))
            }
            .buttonStyle(SettingsButtonStyle(kind: .primary, fullWidth: true))
            .accessibilityIdentifier("spotify.setup.dashboard")
        }
    }
}

/// A tall sheet with a list to read and one button that stays in reach.
private struct SettingsGuideFrame<Content: View, Footer: View>: View {
    @EnvironmentObject private var settings: AppSettings
    var title: String
    @ViewBuilder var content: () -> Content
    @ViewBuilder var footer: () -> Footer

    var body: some View {
        let palette = SettingsTheme.palette(settings.settingsTheme)
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                SettingsSheetHeader(title: title, closeIdentifier: "spotify.setup.close", close: .leave)
                    .padding(.horizontal, -SettingsMetrics.sheetInset)
                    .padding(.bottom, -12)
                content()
            }
            .padding(.horizontal, SettingsMetrics.sheetInset)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityIdentifier("spotify.setup.scroll")
        .safeAreaInset(edge: .bottom, spacing: 0) {
            footer()
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .background(palette.surface)
        }
        .settingsSheetSurface(settings)
        .presentationDetents([.large])
    }
}

private struct SettingsGuideStep<Extra: View>: View {
    @Environment(\.settingsPalette) private var palette
    var number: Int
    var title: String
    var text: String
    @ViewBuilder var extra: () -> Extra

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text("\(number)")
                .settingsText(.labelStrong)
                .monospacedDigit()
                .foregroundStyle(palette.accentText)
            VStack(alignment: .leading, spacing: 6) {
                SettingsWords(title)
                    .settingsText(.labelStrong)
                    .foregroundStyle(palette.text)
                    .accessibilityAddTraits(.isHeader)
                SettingsWords(text)
                    .settingsText(.value)
                    .foregroundStyle(palette.text2)
                    .lineSpacing(3)
                extra().padding(.top, 4)
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("spotify.setup.step.\(number)")
    }
}

// MARK: - Browser

/// Pages of the ivLyrics account over the settings, such as the Discord sign-in.
struct SettingsBrowserSheet: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var model: AppViewModel
    var url: URL
    @State private var loading = true

    var body: some View {
        let palette = SettingsTheme.palette(settings.settingsTheme)
        VStack(spacing: 0) {
            HStack {
                Spacer()
                SettingsIconButton(systemImage: "xmark", label: settings.t("button.close")) { model.closeInAppBrowser() }
                    .accessibilityIdentifier("settings.browser.close")
            }
            .padding(.horizontal, 10)
            .padding(.top, 14)
            InAppBrowserWebView(initialURL: url, colorScheme: palette.colorScheme, loading: $loading,
                                onCreatorAuthRedirect: { model.handleCreatorAuthRedirect($0) })
                .overlay { if loading { InAppBrowserLoadingView().transition(.opacity) } }
                .ignoresSafeArea(edges: .bottom)
        }
        .settingsSheetSurface(settings)
        .presentationDetents([.large])
    }
}

// MARK: - Log

/// Playback state, transport and the log, for reports.
struct SettingsLogPage: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var model: AppViewModel
    @Environment(\.settingsPalette) private var palette

    var body: some View {
        SettingsPage(.log, title: settings.t("debug.title")) {
            SettingsSection {
                SettingsGroup {
                    VStack(alignment: .leading, spacing: 6) {
                        SettingsRowText(title: source, detail: status)
                        SettingsLogClock()
                    }
                    .settingsRowSurface()
                    if !model.spotifyAppRemoteConnected && !model.spotifyLivePolling {
                        SettingsActionRow(title: settings.t("debug.permission")) { model.connectSpotifyUserAndStartPolling() }
                    }
                    HStack(spacing: 10) {
                        transport("debug.previous", "backward.end.fill") { model.skipToPreviousTrack() }
                        transport("debug.play_pause", "playpause.fill") { model.togglePlayback() }
                        transport("debug.next", "forward.end.fill") { model.skipToNextTrack() }
                    }
                    .environment(\.layoutDirection, .leftToRight)
                    .settingsRowSurface()
                    SettingsActionRow(title: settings.t("debug.refresh")) {
                        if model.spotifyAppRemoteConnected || model.spotifyLivePolling {
                            Task { await model.refreshSpotifyPlayback(loadLyricsIfNeeded: true) }
                        } else {
                            model.reloadLyrics(bypassCache: true)
                        }
                    }
                }
            }
            SettingsSection(settings.t("debug.log")) {
                SettingsGroup {
                    Text(verbatim: model.logs.isEmpty ? settings.t("debug.log_waiting") : model.logs.joined(separator: "\n"))
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(palette.text2)
                        .lineSpacing(3)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .settingsRowSurface()
                        .accessibilityIdentifier("settings.log.text")
                }
                .environment(\.layoutDirection, .leftToRight)
            }
        }
    }

    private func transport(_ key: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol) }
            .buttonStyle(SettingsButtonStyle(fullWidth: true))
            .accessibilityLabel(settings.t(key))
    }

    private var source: String {
        if model.spotifyAppRemoteConnected { return "Spotify App Remote" }
        if model.spotifyLivePolling { return "Spotify Web API" }
        return model.currentTrack != nil ? "Track metadata" : settings.t("status.waiting_current_track")
    }

    private var status: String {
        let detail = model.lyricsResult.detail.trimmed
        return detail.isEmpty ? model.status.text(settings: settings) : detail
    }
}

/// The only part of the log page that follows the playback clock.
private struct SettingsLogClock: View {
    @EnvironmentObject private var model: AppViewModel
    @EnvironmentObject private var playbackClock: PlaybackClock
    @Environment(\.settingsPalette) private var palette

    var body: some View {
        Text(verbatim: "\(text(model.nowPositionMs)) / \(text(model.durationMs))")
            .settingsText(.value)
            .monospacedDigit()
            .foregroundStyle(palette.accentText)
            .environment(\.layoutDirection, .leftToRight)
    }

    private func text(_ milliseconds: Int64) -> String {
        let seconds = max(0, milliseconds) / 1000
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

/// The log over the player, for launches that ask for it.
struct LogsView: View {
    @EnvironmentObject private var settings: AppSettings
    @StateObject private var navigator = SettingsNavigator()
    @Binding var visible: Bool

    var body: some View {
        NavigationStack { SettingsLogPage() }
            .environmentObject(navigator)
            .environment(\.settingsClose, { visible = false })
            .settingsSurface(settings)
    }
}
