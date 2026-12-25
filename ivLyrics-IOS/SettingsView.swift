import SwiftUI
import UIKit

/// The settings: a short list of menus, one page per menu and one page per provider.
struct SettingsView: View {
    var close: @MainActor () -> Void
    /// Runs once the settings are gone, for player modes that take the settings' place.
    var openAfterClosing: (LyricsPlayerMode) -> Void = { _ in }

    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var model: AppViewModel
    @StateObject private var navigator = SettingsNavigator()

    var body: some View {
        NavigationStack(path: $navigator.path) {
            SettingsHomePage()
                .navigationDestination(for: SettingsRoute.self) { SettingsDestination(route: $0) }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
            if abs(height - navigator.screenHeight) > 0.5 { navigator.screenHeight = height }
        }
        .overlay(alignment: .bottom) { SettingsToast() }
        .environmentObject(navigator)
        .environment(\.settingsReveal, navigator.reveal)
        .environment(\.settingsSheetHost, navigator)
        .environment(\.settingsClose, { close() })
        .environment(\.settingsOpenMode, { mode in
            openAfterClosing(mode)
            close()
        })
        .settingsSurface(settings)
        .onChange(of: navigator.path) { _, _ in navigator.pathChanged() }
        .onChange(of: model.currentTrackKey) { _, key in navigator.songChanged(to: key) }
        .settingsSheet(item: sheet) { sheet in
            switch sheet {
            case .page(let request):
                request.content
            case .browser(let url):
                SettingsBrowserSheet(url: url)
            case .update:
                UpdateSheet()
            case .monthlyRequired:
                SettingsSheet(title: settings.t("cloud_sync.section"), detail: settings.t("cloud_sync.monthly_required")) {
                    EmptyView()
                } buttons: {
                    SettingsSheetButtons(primary: .init(title: settings.t("button.close"), kind: .primary) {
                        model.dismissCloudMonthlyRequiredAlert()
                    })
                }
            }
        }
        .onAppear {
#if DEBUG
            if navigator.path.isEmpty { navigator.path = SettingsRoute.debugPath }
            if !DebugSettingsUIHarness.enabled { model.prepareCreatorPrivacySettings() }
#else
            model.prepareCreatorPrivacySettings()
#endif
        }
    }

    /// What a page or the view model asks to show. The player presents the model's while the settings are closed.
    private enum ShownSheet: Identifiable {
        case page(SettingsSheetRequest), browser(URL), update, monthlyRequired

        var id: String {
            switch self {
            case .page(let request): return request.id.uuidString
            case .browser(let url): return url.absoluteString
            case .update: return "update"
            case .monthlyRequired: return "monthly"
            }
        }
    }

    private var sheet: Binding<ShownSheet?> {
        Binding(
            get: {
                if let request = navigator.sheet { return .page(request) }
                if let url = model.inAppBrowserURL { return .browser(url) }
                if model.updateDialogPresented { return .update }
                return model.cloudMonthlyRequiredAlertPresented ? .monthlyRequired : nil
            },
            set: { next in
                guard next == nil else { return }
                if navigator.sheet != nil { navigator.sheet = nil }
                else if model.inAppBrowserURL != nil { model.closeInAppBrowser() }
                else if model.updateDialogPresented { model.updateDialogPresented = false }
                else { model.dismissCloudMonthlyRequiredAlert() }
            }
        )
    }

#if DEBUG
    /// Metadata-only probe: never evaluates a view or reads an uninstalled environment object.
    static var debugMenuContentSize: Int { MemoryLayout<SettingsDestination>.size }
#endif
}

#if DEBUG
extension SettingsRoute {
    /// A page to open at launch: "ai", or "ai/gemini" for a page below it.
    static var debugPath: [SettingsRoute] {
        let parts = (ProcessInfo.processInfo.environment["IVLYRICS_DEBUG_SETTINGS_TAB"] ?? "").split(separator: "/").map(String.init)
        guard let menu = parts.first.flatMap(SettingsMenu.init(rawValue:)) else { return [] }
        guard parts.count > 1 else { return [.menu(menu)] }
        switch menu {
        case .providers: return [.menu(menu), .lyricsProvider(parts[1])]
        case .ai: return [.menu(menu), .aiProvider(parts[1])] + (parts.count > 2 ? [.openAIConnection(parts[2])] : [])
        default: return [.menu(menu), .log]
        }
    }
}
#endif

/// Only the route travels through the navigation builders. The page itself is built in this body, after
/// those have returned, so a large page never adds to the depth of the navigation's stack.
struct SettingsDestination: View {
    var route: SettingsRoute

    var body: some View {
        switch route {
        case .menu(let menu): SettingsMenuPage(menu: menu)
        case .lyricsProvider(let id): SettingsLyricsProviderPage(providerID: id)
        case .aiProvider(let id): SettingsAIProviderPage(providerID: id)
        case .openAIConnection(let id): SettingsOpenAIConnectionPage(connectionID: id)
        case .log: SettingsLogPage()
        }
    }
}

private struct SettingsMenuPage: View {
    var menu: SettingsMenu

    var body: some View {
        switch menu {
        case .currentTrack: SettingsTrackPage()
        case .general: SettingsGeneralPage()
        case .providers: SettingsLyricsProvidersPage()
        case .ai: SettingsAIPage()
        case .appearance: SettingsAppearancePage()
        case .lyrics: SettingsBehaviorPage()
        case .player: SettingsPlayerPage()
        case .vinyl: SettingsVinylPage()
        case .system: SettingsSystemPage()
        }
    }
}

// MARK: - Home

private struct SettingsHomePage: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var model: AppViewModel
    @EnvironmentObject private var navigator: SettingsNavigator
    @Environment(\.settingsPalette) private var palette
    @State private var query = ""
    @State private var searching = false
    @State private var titlePassed = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                SettingsHomeWordmark()
                    .padding(.horizontal, SettingsMetrics.rowInset)
                    .padding(.top, 10)
                SettingsSearchBox(prompt: settings.t("settings.search"), text: $query, isFocused: $searching,
                                  identifier: "settings.search", onPage: true)
                if query.trimmed.isEmpty {
                    menus
                } else {
                    SettingsSearchResults(query: query) { searching = false }
                }
            }
            .padding(.horizontal, SettingsMetrics.pageMargin)
            .padding(.bottom, 32)
            .frame(maxWidth: SettingsMetrics.pageWidth)
            .frame(maxWidth: .infinity)
            .background(SettingsScrollKeeper(key: "home", memory: navigator.scrollMemory, restores: true) { titlePassed = $0 })
        }
        .scrollDismissesKeyboard(.interactively)
        .accessibilityIdentifier("settings.home")
        .background(palette.background.ignoresSafeArea())
        .navigationTitle(settings.t("settings.title"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) { themeButton }
            ToolbarItem(placement: .principal) {
                Text(settings.t("settings.title"))
                    .settingsText(.labelStrong)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .foregroundStyle(palette.text)
                    .opacity(titlePassed ? 1 : 0)
                    .accessibilityHidden(!titlePassed)
            }
            ToolbarItem(placement: .topBarTrailing) { SettingsCloseButton() }
        }
        .toolbarBackground(palette.background, for: .navigationBar)
        .onDisappear { searching = false }
    }

    private var menus: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsGroup { trackRow }
            ForEach(Array(SettingsMenu.homeGroups.enumerated()), id: \.offset) { _, menus in
                SettingsGroup {
                    ForEach(menus) { menu in
                        homeRow(menu, summary: summary(menu)) {
                            Image(systemName: menu.symbol)
                                .font(.system(size: 20))
                                .foregroundStyle(palette.text2)
                                .frame(width: 26, height: 26)
                        }
                    }
                }
            }
            Text(verbatim: Self.version)
                .settingsText(.caption)
                .foregroundStyle(palette.text3)
                .frame(maxWidth: .infinity)
                .padding(.top, 4)
                .environment(\.layoutDirection, .leftToRight)
        }
    }

    private var trackRow: some View {
        let track = model.currentTrack?.hasUsableMetadata == true ? model.currentTrack : nil
        let names = track == nil ? "" : [model.titleText, model.artistText].filter { !$0.trimmed.isEmpty }.joined(separator: " · ")
        return homeRow(.currentTrack, summary: names.isEmpty ? settings.t("status.waiting_current_track") : names) {
            SettingsSongCover(url: track?.artworkURL)
        }
    }

    private func homeRow<Lead: View>(_ menu: SettingsMenu, summary: String, @ViewBuilder lead: @escaping () -> Lead) -> some View {
        NavigationLink(value: SettingsRoute.menu(menu)) {
            SettingsMenuRow(title: settings.t(menu.titleKey), summary: summary, lead: lead)
        }
        .buttonStyle(SettingsRowButtonStyle())
        .accessibilityIdentifier("settings.menu.\(menu.rawValue)")
    }

    /// What a menu holds; the provider menus name the providers in use instead.
    private func summary(_ menu: SettingsMenu) -> String {
        let parts: [String]
        switch menu {
        case .currentTrack: parts = []
        case .general: parts = ["section.language", "settings.section.lyrics_display"].map(settings.t)
        case .providers:
            parts = settings.lyricsProviderOrder.filter { settings.lyricsProviderEnabled[$0] ?? true }
                .compactMap { AppSettings.lyricsProviderById($0)?.name }
        case .ai:
            parts = settings.aiProviderOrder.filter { settings.aiProviderEnabled[$0] ?? false }
                .compactMap { AppSettings.aiProviderById($0)?.label }
        case .appearance: parts = ["section.background", "section.typography", "section.speaker_colors"].map(settings.t)
        case .lyrics: parts = ["settings.section.interlude", "settings.section.karaoke"].map(settings.t)
        case .player: parts = ["settings.section.landscape", "section.pip"].map(settings.t)
        case .vinyl: parts = ["vinyl.settings.record_size", "vinyl.settings.tonearm_title"].map(settings.t)
        case .system:
            let account = AppDistribution.isAppStore ? [] : ["cloud_sync.section"]
            parts = (account + ["section.spotify_api", "lyrics.tab.sync", "section.tools"]).map(settings.t)
        }
        return parts.isEmpty ? settings.t("label.off") : parts.joined(separator: " · ")
    }

    private var themeButton: some View {
        let next = palette.isDark ? SettingsTheme.light : SettingsTheme.dark
        return Button { settings.settingsTheme = next } label: {
            SettingsBarSymbol(name: palette.isDark ? "sun.max" : "moon")
        }
        .tint(palette.text)
        .accessibilityLabel(settings.t("settings.theme.\(next)"))
        .accessibilityIdentifier("settings.theme.\(next)")
    }

    private static let version: String = {
        let info = Bundle.main.infoDictionary
        let name = info?["CFBundleShortVersionString"] as? String ?? ""
        let build = info?["CFBundleVersion"] as? String ?? ""
        return build.isEmpty ? "ivLyrics \(name)" : "ivLyrics \(name) (\(build))"
    }()
}

/// Symbol or cover, name and contents of a menu.
private struct SettingsMenuRow<Lead: View>: View {
    @Environment(\.settingsPalette) private var palette
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    var title: String
    var summary: String
    var trailing: String = ""
    var summaryLines: Int? = 1
    @ViewBuilder var lead: () -> Lead

    var body: some View {
        let stacked = dynamicTypeSize.isAccessibilitySize
        SettingsRowLayout(spacing: 18) {
            lead()
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                SettingsWords(title, followedBy: stacked ? "chevron.forward" : "")
                    .settingsText(.label)
                    .foregroundStyle(palette.text)
                if stacked { value }
                SettingsWords(summary)
                    .settingsText(.detail)
                    .foregroundStyle(palette.text3)
                    // Larger text wraps instead of ending in dots.
                    .lineLimit(dynamicTypeSize > .large ? nil : summaryLines)
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            if !stacked {
                value
                    .lineLimit(2)
                    .multilineTextAlignment(.trailing)
                SettingsRowSymbol(name: "chevron.forward")
            }
        }
        .padding(.vertical, 5)
    }

    @ViewBuilder
    private var value: some View {
        if !trailing.isEmpty {
            Text(trailing)
                .settingsText(.value)
                .foregroundStyle(palette.accentText)
        }
    }
}

/// Cover of the current song. It comes from the player's own covers, so the settings load none twice.
struct SettingsSongCover: View {
    var url: URL?
    var size: CGFloat = 48

    var body: some View {
        ZStack {
            CoverPlaceholder(size: size * 2, cornerRadius: 12)
            CoverImage(url: url, contentMode: .fill)
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

// MARK: - Search results

private struct SettingsSearchResults: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var model: AppViewModel
    @EnvironmentObject private var navigator: SettingsNavigator
    @Environment(\.settingsPalette) private var palette
    var query: String
    var willOpen: () -> Void

    var body: some View {
        let results = SettingsSearch(settings: settings, model: model).results(query)
        if results.isEmpty {
            SettingsNoResults()
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Text(settings.tf("settings.search.results_format", results.count))
                    .settingsText(.detail)
                    .foregroundStyle(palette.text3)
                    .padding(.horizontal, SettingsMetrics.rowInset)
                    .accessibilityIdentifier("settings.results.count")
                SettingsGroup {
                    ForEach(results) { entry in
                        Button { open(entry) } label: {
                            SettingsMenuRow(title: entry.label, summary: entry.place(settings), trailing: entry.value, summaryLines: nil) {
                                Image(systemName: entry.menu.symbol)
                                    .font(.system(size: 20))
                                    .foregroundStyle(palette.text2)
                                    .frame(width: 26, height: 26)
                            }
                        }
                        .buttonStyle(SettingsRowButtonStyle())
                        .accessibilityIdentifier("settings.result.\(entry.id)")
                    }
                }
            }
        }
    }

    private func open(_ entry: SettingsSearch.Entry) {
        willOpen()
        switch entry.preparation {
        case .none:
            break
        case .typography(let group, let slot):
            navigator.typographyGroup = group
            navigator.openTypographySlot = slot
        case .cultural(let column):
            navigator.culturalColumn = column
        case .trackTab(let tab):
            navigator.trackTab = tab
        }
        navigator.open(entry.path, rowID: entry.id, conditional: entry.conditional)
    }
}
