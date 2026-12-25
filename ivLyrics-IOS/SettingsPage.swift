import Combine
import SwiftUI
import UIKit

// MARK: - Where the settings are

enum SettingsMenu: String, CaseIterable, Identifiable, Hashable {
    case currentTrack = "current_track"
    case general
    case providers
    case ai
    case appearance
    case lyrics
    case player
    case vinyl
    case system

    var id: String { rawValue }
    var titleKey: String { self == .vinyl ? "vinyl.mode" : "tab.\(rawValue)" }

    var symbol: String {
        switch self {
        case .currentTrack: return "music.note"
        case .general: return "slider.horizontal.3"
        case .providers: return "music.note.list"
        case .ai: return "character.bubble"
        case .appearance: return "paintpalette"
        case .lyrics: return "music.mic"
        case .player: return "play.rectangle"
        case .vinyl: return "opticaldisc"
        case .system: return "gearshape"
        }
    }

    /// The home page below the current song.
    static let homeGroups: [[SettingsMenu]] = [
        [.general, .providers, .ai],
        [.appearance, .lyrics, .player, .vinyl],
        [.system]
    ]
}

enum SettingsRoute: Hashable {
    case menu(SettingsMenu)
    case lyricsProvider(String)
    case aiProvider(String)
    case openAIConnection(String)
    case log

    /// The place of a page below the home page; there is only one for each.
    var depth: Int {
        switch self {
        case .menu: return 1
        case .lyricsProvider, .aiProvider, .log: return 2
        case .openAIConnection: return 3
        }
    }
}

/// Position in the settings, and the parts of a page that a search result has to open first.
@MainActor
final class SettingsNavigator: ObservableObject {
    struct Jump: Equatable {
        let route: SettingsRoute
        let rowID: String
        let token = UUID()
    }

    @Published var path: [SettingsRoute] = [] {
        didSet {
            // A quick second tap on the page that is leaving opens nothing on top of the new one.
            if let last = path.last, last.depth != path.count { path.removeLast() }
            // A number or colour is saved when its field gives the keyboard back, and a page that is gone does not hear of that.
            if path.count < oldValue.count {
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            }
        }
    }
    @Published var reveal = SettingsReveal()
    @Published private(set) var jump: Jump?
    @Published var typographyGroup = "main"
    @Published var openTypographySlot: String?
    @Published var editedVoice: AppSettings.SpeakerColorSlot?
    @Published var culturalColumn = "normal"
    @Published var trackTab: LyricsMetaMenuTab = .language
    /// Asked for by a row of a page and shown by the settings screen. The row hears of it when its sheet is gone, also
    /// when the one of another row took its place.
    @Published var sheet: SettingsSheetRequest? {
        didSet { if let oldValue, oldValue.id != sheet?.id { oldValue.closed() } }
    }
    /// Height of the settings screen; a preview only stays pinned while there is room for a page below it.
    @Published var screenHeight: CGFloat = 0
    let scrollMemory = SettingsScrollMemory()

    func open(_ path: [SettingsRoute], rowID: String, conditional: Bool) {
        guard let route = path.last else { return }
        reveal = SettingsReveal(flashing: nil, revealed: conditional ? rowID : nil)
        jump = Jump(route: route, rowID: rowID)
        if self.path != path { self.path = path }
    }

    /// A choice for the last song must not be made for the next one.
    func songChanged(to key: String) {
        if let song = sheet?.song, song != key { sheet = nil }
    }

    /// Leaving the page a search opened also ends what the search revealed there.
    func pathChanged() {
        guard path.last != jump?.route else { return }
        jump = nil
        if reveal != SettingsReveal() { reveal = SettingsReveal() }
    }
}

private struct SettingsCloseKey: EnvironmentKey {
    static let defaultValue: @MainActor () -> Void = {}
}

extension EnvironmentValues {
    /// Closes the whole settings screen; the system's dismiss action would only leave the current page.
    var settingsClose: @MainActor () -> Void {
        get { self[SettingsCloseKey.self] }
        set { self[SettingsCloseKey.self] = newValue }
    }
}

// MARK: - Page

/// Frame of every settings page: title, content, the close button, the remembered scroll position and
/// the jump to a search result. Pages that change how the player looks add a preview.
struct SettingsPage<Preview: View, Content: View>: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var navigator: SettingsNavigator
    @Environment(\.settingsPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    private let route: SettingsRoute
    private let title: String
    private let subtitle: String
    private let changes: [AnyHashable]
    private let preview: ((_ section: String) -> Preview)?
    private let content: () -> Content
    @State private var titlePassed = false
    @State private var previewOpen = true
    @State private var previewSection = ""

    /// Rows come and go with a short animation whenever one of the values in changes does.
    init(_ route: SettingsRoute, title: String, subtitle: String = "", changes: [AnyHashable] = [],
         @ViewBuilder preview: @escaping (_ section: String) -> Preview, @ViewBuilder content: @escaping () -> Content) {
        self.route = route
        self.title = title
        self.subtitle = subtitle
        self.changes = changes
        self.preview = preview
        self.content = content
    }

    private var pinned: Bool {
        let room = navigator.screenHeight == 0 || navigator.screenHeight >= 620
        return preview != nil && room && verticalSizeClass != .compact && !dynamicTypeSize.isAccessibilitySize
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if !pinned { header }
                    if preview != nil && !pinned { previewPanel.padding(.top, 14) }
                    content()
                }
                .animation(SettingsMotion.change(reduceMotion), value: changes)
                .padding(.horizontal, SettingsMetrics.pageMargin)
                .padding(.bottom, 40)
                .frame(maxWidth: SettingsMetrics.pageWidth)
                .frame(maxWidth: .infinity)
                .background(SettingsScrollKeeper(key: String(describing: route), memory: navigator.scrollMemory,
                                                 restores: navigator.jump?.route != route) { titlePassed = $0 })
            }
            // Identify the scroll view itself; set after the inset it would also rename the preview's button.
            .accessibilityIdentifier("settings.scroll")
            .coordinateSpace(.named(SettingsPreviewSection.space))
            .safeAreaInset(edge: .top, spacing: 0) {
                if pinned {
                    previewPanel
                        .padding(.horizontal, SettingsMetrics.pageMargin)
                        .padding(.top, 4)
                        .padding(.bottom, 10)
                        .frame(maxWidth: SettingsMetrics.pageWidth)
                        .frame(maxWidth: .infinity)
                        .background(palette.background)
                }
            }
            .onPreferenceChange(SettingsPreviewSection.Offsets.self) { offsets in
                let passed = offsets.filter { $0.value <= 340 }.max { $0.value < $1.value }?.key ?? ""
                if passed != previewSection { previewSection = passed }
            }
            .scrollDismissesKeyboard(.interactively)
            .task(id: navigator.jump?.token) { await showJump(proxy) }
        }
        .background(palette.background.ignoresSafeArea())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                // The large title is part of the page; the bar repeats it once that has scrolled away.
                Text(title)
                    .settingsText(.labelStrong)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .foregroundStyle(palette.text)
                    .lineLimit(1)
                    .opacity(pinned || titlePassed ? 1 : 0)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: titlePassed)
                    .accessibilityHidden(!pinned && !titlePassed)
            }
            ToolbarItem(placement: .topBarTrailing) { SettingsCloseButton() }
        }
        .toolbarBackground(palette.background, for: .navigationBar)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            SettingsWords(title)
                .settingsText(.pageTitle)
                .foregroundStyle(palette.text)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("settings.page.title")
            if !subtitle.isEmpty {
                SettingsWords(subtitle)
                    .settingsText(.value)
                    .foregroundStyle(palette.text3)
                    .lineSpacing(2)
            }
        }
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, SettingsMetrics.rowInset)
        .padding(.top, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Never much more than a third of the screen, so the setting being changed stays in view.
    private var previewLimit: CGFloat {
        pinned && navigator.screenHeight > 0 ? max(170, navigator.screenHeight * 0.32) : .infinity
    }

    @ViewBuilder
    private var previewPanel: some View {
        if previewOpen {
            SettingsNaturalHeightLayout(maxHeight: previewLimit) { preview?(previewSection) }
                .environment(\.settingsPreviewLimit, previewLimit)
                .clipShape(RoundedRectangle(cornerRadius: SettingsMetrics.groupRadius, style: .continuous))
                // The corner that no preview uses: titles stand on the left, lyrics below.
                .overlay(alignment: .topTrailing) {
                    Button { fold(false) } label: {
                        Image(systemName: "chevron.up")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color.white)
                            .frame(width: 32, height: 32)
                            .background(Color.black.opacity(0.42), in: Circle())
                            .frame(width: 48, height: 48)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(settings.t("settings.preview"))
                    .accessibilityValue(settings.t("label.on"))
                    .accessibilityIdentifier("settings.preview.toggle")
                }
                // The player is laid out the same way round in every language.
                .environment(\.layoutDirection, .leftToRight)
                .transition(.opacity)
        } else {
            Button { fold(true) } label: {
                HStack(spacing: 12) {
                    Text(settings.t("settings.preview"))
                        .settingsText(.section)
                        .foregroundStyle(palette.text2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    SettingsRowSymbol(name: "chevron.down")
                }
                .padding(.horizontal, SettingsMetrics.rowInset)
                .frame(minHeight: 44)
                .background(palette.surface, in: RoundedRectangle(cornerRadius: SettingsMetrics.groupRadius, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(settings.t("settings.preview"))
            .accessibilityValue(settings.t("label.off"))
            .accessibilityIdentifier("settings.preview.toggle")
            .transition(.opacity)
        }
    }

    private func fold(_ open: Bool) {
        withAnimation(SettingsMotion.change(reduceMotion)) { previewOpen = open }
    }

    @MainActor
    private func showJump(_ proxy: ScrollViewProxy) async {
        guard let jump = navigator.jump, jump.route == route else { return }
        // The page is still sliding in.
        try? await Task.sleep(for: .milliseconds(450))
        guard !Task.isCancelled, navigator.jump == jump else { return }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.3)) {
            proxy.scrollTo(jump.rowID, anchor: .center)
        }
        navigator.reveal.flashing = jump.rowID
        try? await Task.sleep(for: .milliseconds(1600))
        if navigator.reveal.flashing == jump.rowID {
            withAnimation(.easeOut(duration: 0.35)) { navigator.reveal.flashing = nil }
        }
    }
}

extension SettingsPage where Preview == EmptyView {
    init(_ route: SettingsRoute, title: String, subtitle: String = "", changes: [AnyHashable] = [],
         @ViewBuilder content: @escaping () -> Content) {
        self.route = route
        self.title = title
        self.subtitle = subtitle
        self.changes = changes
        self.preview = nil
        self.content = content
    }
}

/// Parts of a page the pinned preview follows: it shows what the part under it changes.
enum SettingsPreviewSection {
    static let space = "settings.page"

    struct Offsets: PreferenceKey {
        static let defaultValue: [String: CGFloat] = [:]
        static func reduce(value: inout [String: CGFloat], nextValue: () -> [String: CGFloat]) {
            value.merge(nextValue()) { $1 }
        }
    }
}

extension View {
    func settingsPreviewSection(_ id: String) -> some View {
        background {
            GeometryReader { geometry in
                Color.clear.preference(key: SettingsPreviewSection.Offsets.self,
                                       value: [id: geometry.frame(in: .named(SettingsPreviewSection.space)).minY])
            }
        }
    }
}

/// Symbol of a bar button in the neutral label colour, like the system's back button: blue means a value or
/// something that is on.
struct SettingsBarSymbol: View {
    var name: String

    var body: some View {
        Image(systemName: name)
            .font(.system(size: 16, weight: .medium))
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
    }
}

struct SettingsCloseButton: View {
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.settingsPalette) private var palette
    @Environment(\.settingsClose) private var close

    var body: some View {
        Button { close() } label: {
            SettingsBarSymbol(name: "xmark")
        }
        .tint(palette.text)
        .accessibilityLabel(settings.t("button.close"))
        .accessibilityIdentifier("settings.close")
    }
}

/// Toasts are drawn by the player screen, which the settings cover; show them here too, and on a sheet that asks for them.
struct SettingsToast: View {
    @EnvironmentObject private var model: AppViewModel
    @Environment(\.settingsPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// VoiceOver says a message once, however many places show it.
    var announces = true

    var body: some View {
        let message = model.toastMessage.trimmed
        ZStack {
            if !message.isEmpty {
                Text(message)
                    .settingsText(.section)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                    .foregroundStyle(palette.inkText)
                    .multilineTextAlignment(.center)
                    .lineLimit(4)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 13)
                    .background(palette.ink, in: RoundedRectangle(cornerRadius: SettingsMetrics.controlRadius, style: .continuous))
                    .padding(.horizontal, 20)
                    .padding(.bottom, 20)
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: message)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onChange(of: model.toastMessage) { _, message in
            let text = message.trimmed
            if announces, !text.isEmpty { UIAccessibility.post(notification: .announcement, argument: text) }
        }
    }
}

// MARK: - Scroll position

/// Remembers each settings page's scroll offset while the settings stay open.
final class SettingsScrollMemory {
    var offsets: [String: CGFloat] = [:]
}

/// Placed in a ScrollView's content: finds the backing UIScrollView, restores the remembered
/// offset once, keeps recording it and tells when the page title has scrolled out of view.
struct SettingsScrollKeeper: UIViewRepresentable {
    var key: String
    var memory: SettingsScrollMemory
    var restores: Bool
    var titlePassed: (Bool) -> Void

    func makeUIView(context: Context) -> KeeperView {
        let view = KeeperView()
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        return view
    }

    func updateUIView(_ view: KeeperView, context: Context) {
        view.key = key
        view.memory = memory
        view.restores = restores
        view.titlePassed = titlePassed
    }

    static func dismantleUIView(_ view: KeeperView, coordinator: ()) {
        view.stop()
    }

    final class KeeperView: UIView {
        var key = ""
        weak var memory: SettingsScrollMemory?
        var restores = true
        var titlePassed: (Bool) -> Void = { _ in }
        private var passed = false
        private var observation: NSKeyValueObservation?
        private var attached = false

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil, !attached else { return }
            var candidate = superview
            while let view = candidate, !(view is UIScrollView) { candidate = view.superview }
            guard let scrollView = candidate as? UIScrollView else { return }
            attached = true
            let saved = restores ? (memory?.offsets[key] ?? 0) : 0
            if saved > 1 { restore(saved, in: scrollView, attempt: 0) }
            observation = scrollView.observe(\.contentOffset, options: [.new]) { [weak self] scrollView, _ in
                let offset = scrollView.contentOffset.y + scrollView.adjustedContentInset.top
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.memory?.offsets[self.key] = max(0, offset)
                    let passed = offset > 44
                    guard passed != self.passed else { return }
                    self.passed = passed
                    self.titlePassed(passed)
                }
            }
        }

        func stop() {
            observation?.invalidate()
            observation = nil
        }

        private func restore(_ offset: CGFloat, in scrollView: UIScrollView, attempt: Int) {
            DispatchQueue.main.asyncAfter(deadline: .now() + (attempt == 0 ? 0 : 0.06)) { [weak scrollView] in
                guard let scrollView else { return }
                let inset = scrollView.adjustedContentInset
                let maximum = scrollView.contentSize.height + inset.bottom - scrollView.bounds.height
                if maximum + inset.top < offset - 1 && attempt < 6 {
                    self.restore(offset, in: scrollView, attempt: attempt + 1)
                    return
                }
                let target = min(max(-inset.top, offset - inset.top), max(-inset.top, maximum))
                scrollView.setContentOffset(CGPoint(x: scrollView.contentOffset.x, y: target), animated: false)
            }
        }
    }
}
