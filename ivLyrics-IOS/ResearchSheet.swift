import SwiftUI

/// Research uses many tokens, so the first one asks.
struct ResearchConsentSheet: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var model: AppViewModel

    var body: some View {
        SettingsSheet(title: settings.t("research.token_consent_title"), detail: settings.t("research.token_consent_body")) {
            SettingsNote(text: settings.t("research.token_consent_note"))
                .padding(.horizontal, 20)
                .padding(.top, 4)
        } buttons: {
            SettingsSheetButtons(
                secondary: .init(title: settings.t("button.close"), identifier: "research.consent.cancel") { model.dismissResearchTokenConsent() },
                primary: .init(title: settings.t("research.token_consent_agree"), kind: .primary, identifier: "research.consent.agree") {
                    guard model.researchTokenConsentPresented else { return }
                    model.acceptResearchTokenConsent()
                }
            )
        }
    }
}

/// The research on the current song as a page to read. While it is being written, grey lines stand where
/// the text will be; the first part fades in there once and later parts are added below.
struct ResearchSheet: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var model: AppViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Kept while the app runs, like the reader left it.
    private static var lastScale: CGFloat = 1
    @State private var scale: CGFloat = ResearchSheet.lastScale
    @State private var arrived = false

    private var palette: SettingsPalette { SettingsTheme.palette(settings.settingsTheme) }
    private var track: TrackSnapshot? { model.tmiTrack ?? model.currentTrack }
    private var info: AiLyricsRepository.TmiInfo? { model.tmiInfo.flatMap { $0.hasContent ? $0 : nil } }

    var body: some View {
        ScrollViewReader { proxy in
            VStack(alignment: .leading, spacing: 0) {
                header
                if let research = info?.research { ResearchContents(research: research, proxy: proxy) }
                ScrollView {
                    page
                        .padding(.horizontal, SettingsMetrics.sheetInset)
                        .padding(.top, 4)
                        .padding(.bottom, 28)
                        .frame(maxWidth: SettingsMetrics.pageWidth, alignment: .leading)
                        .frame(maxWidth: .infinity)
                }
                .accessibilityIdentifier("research.scroll")
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { actions }
        .environment(\.researchTextScale, scale)
        .settingsSheetSurface(settings)
        .presentationDetents([.large])
        .onAppear { arrived = info != nil }
        .onChange(of: info != nil) { _, present in
            guard present else { arrived = false; return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.3)) { arrived = true }
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            SettingsSongCover(url: track?.artworkURL)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(track?.title.trimmed.isEmpty == false ? track!.title : settings.t("label.no_current_track"))
                    .settingsText(.labelStrong)
                    .foregroundStyle(palette.text)
                    .accessibilityAddTraits(.isHeader)
                if let artist = track?.artist.trimmed, !artist.isEmpty {
                    Text(artist).settingsText(.value).foregroundStyle(palette.text2)
                }
            }
            .lineLimit(1)
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            .frame(maxWidth: .infinity, alignment: .leading)
            SettingsIconButton(systemImage: "xmark", label: settings.t("button.close")) { model.tmiPresented = false }
                .accessibilityIdentifier("research.close")
                .padding(.trailing, -12)
        }
        .padding(.horizontal, SettingsMetrics.sheetInset)
        .padding(.top, 26)
        .padding(.bottom, 14)
    }

    @ViewBuilder
    private var page: some View {
        if let info {
            VStack(alignment: .leading, spacing: 0) {
                ResearchText(settings.t("tmi.disclaimer"), size: 13, color: palette.text3)
                if model.tmiWebSearchFallback || info.webSearchFallback == true {
                    SettingsNote(text: settings.t("research.web_fallback_warning")).padding(.top, 14)
                }
                if let research = info.research {
                    ResearchArticle(research: research)
                } else {
                    ResearchFacts(info: info)
                }
                if model.tmiLoading {
                    ResearchBusyLine(text: settings.t("research.generating_more")).padding(.top, 24)
                }
            }
            .opacity(arrived ? 1 : 0)
        } else if model.tmiLoading {
            VStack(alignment: .leading, spacing: 0) {
                ResearchBusyLine(text: model.tmiLoadingText)
                if model.tmiWebSearchFallback {
                    SettingsNote(text: settings.t("research.web_fallback_warning")).padding(.top, 14)
                }
                ResearchPlaceholder().padding(.top, 24)
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                if !model.tmiError.trimmed.isEmpty {
                    SettingsWords(settings.t("tmi.error_fetch"))
                        .settingsText(.labelStrong)
                        .foregroundStyle(palette.text)
                        .lineSpacing(5)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ResearchText(model.tmiError.trimmed.isEmpty ? settings.t("tmi.no_data") : model.tmiError, size: 15, color: palette.text2)
                    .textSelection(.enabled)
            }
            .padding(.top, 6)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("research.error")
        }
    }

    private var actions: some View {
        SettingsRowLayout(spacing: 6, spacingBelow: 6) {
            HStack(spacing: 6) {
                sizeButton("A−", size: 14, label: "research.font_decrease", step: -0.1)
                    .disabled(scale <= 0.8)
                sizeButton("A+", size: 18, label: "research.font_increase", step: 0.1)
                    .disabled(scale >= 1.4)
            }
            Button { model.regenerateTmiForCurrentTrack() } label: {
                SettingsButtonLabel(title: settings.t("tmi.regenerate"), systemImage: "arrow.counterclockwise")
            }
            .buttonStyle(SettingsButtonStyle(fullWidth: true))
            .disabled(model.tmiLoading)
            .accessibilityIdentifier("research.regenerate")
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .background(palette.surface)
    }

    private func sizeButton(_ title: String, size: CGFloat, label: String, step: CGFloat) -> some View {
        Button {
            scale = min(1.4, max(0.8, ((scale + step) * 10).rounded() / 10))
            Self.lastScale = scale
        } label: {
            Text(title).font(.custom("Pretendard-SemiBold", fixedSize: size)).fixedSize().frame(width: 16)
        }
        .buttonStyle(SettingsButtonStyle())
        .accessibilityLabel(settings.t(label))
    }
}

// MARK: - Reading

private struct ResearchTextScaleKey: EnvironmentKey {
    static let defaultValue: CGFloat = 1
}

private extension EnvironmentValues {
    var researchTextScale: CGFloat {
        get { self[ResearchTextScaleKey.self] }
        set { self[ResearchTextScaleKey.self] = newValue }
    }
}

private struct ResearchText: View {
    @Environment(\.researchTextScale) private var scale
    @Environment(\.settingsPalette) private var palette
    var text: String
    var size: CGFloat
    var weight: Font.Weight
    var color: Color?

    init(_ text: String, size: CGFloat, weight: Font.Weight = .regular, color: Color? = nil) {
        self.text = text
        self.size = size
        self.weight = weight
        self.color = color
    }

    var body: some View {
        let name = weight == .bold ? "Pretendard-Bold" : (weight == .semibold ? "Pretendard-SemiBold" : "Pretendard-Regular")
        Text(text)
            .font(.custom(name, size: size * scale, relativeTo: size > 18 ? .title3 : .callout))
            .foregroundStyle(color ?? palette.text)
            .lineSpacing(size * 0.34)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ResearchBullet: View {
    @Environment(\.settingsPalette) private var palette
    var text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Circle().fill(palette.text3).frame(width: 5, height: 5)
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 }
                .accessibilityHidden(true)
            ResearchText(text, size: 15.5)
        }
    }
}

private struct ResearchBusyLine: View {
    @Environment(\.settingsPalette) private var palette
    var text: String

    var body: some View {
        HStack(spacing: 12) {
            ProgressView().controlSize(.small)
            Text(text)
                .settingsText(.value)
                .foregroundStyle(palette.text2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
        .accessibilityIdentifier("research.loading")
    }
}

/// Grey lines as long as text usually is. They stand still.
private struct ResearchPlaceholder: View {
    @Environment(\.settingsPalette) private var palette
    private let blocks: [[CGFloat]] = [[0.46], [1, 0.94, 0.98, 0.62], [0.38], [0.97, 1, 0.9, 0.96, 0.4]]

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, lines in
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, width in
                        GeometryReader { geometry in
                            Capsule().fill(palette.surface3).frame(width: geometry.size.width * width)
                        }
                        .frame(height: 13)
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// Jumps to the parts of a long article.
private struct ResearchContents: View {
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.settingsPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var research: ResearchDocument
    var proxy: ScrollViewProxy

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if !research.thesis.isEmpty || !research.thesisExpanded.isEmpty { chip(settings.t("research.thesis"), "thesis") }
                ForEach(research.sections) { chip(ResearchArticle.name($0, settings), $0.id) }
                if !research.funFacts.isEmpty { chip(settings.t("research.fun_facts"), "fun_facts") }
                if !research.timeline.isEmpty { chip(settings.t("research.timeline"), "timeline") }
                if !research.sources.isEmpty { chip(settings.t("research.sources"), "sources") }
            }
            .padding(.horizontal, 20)
        }
        .padding(.bottom, 12)
    }

    private func chip(_ title: String, _ id: String) -> some View {
        Button {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) { proxy.scrollTo("research-\(id)", anchor: .top) }
        } label: {
            Text(title)
                .settingsText(.detail)
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .lineLimit(1)
                .foregroundStyle(palette.text2)
                .padding(.horizontal, 14)
                .frame(minHeight: 36)
                .background(palette.surface2, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .frame(minHeight: SettingsMetrics.touch)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("research.contents.\(id)")
    }
}

private struct ResearchArticle: View {
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.settingsPalette) private var palette
    var research: ResearchDocument

    static func name(_ section: ResearchDocument.Section, _ settings: AppSettings) -> String {
        let key = "research.section.\(section.id)"
        let localized = settings.t(key)
        if localized != key { return localized }
        return section.headline.isEmpty ? settings.t("research.section.overview") : section.headline
    }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            if !research.hook.isEmpty { ResearchText(research.hook, size: 20, weight: .bold).padding(.top, 20) }
            thesis
            ForEach(research.mediaGallery ?? []) { ResearchPicture(media: $0) }
            ForEach(research.sections) { section($0) }
            if !research.pullQuote.isEmpty {
                ResearchText("“\(research.pullQuote)”", size: 20, weight: .semibold).padding(.top, 36)
            }
            if !research.funFacts.isEmpty {
                heading(settings.t("research.fun_facts")).id("research-fun_facts")
                ForEach(research.funFacts) { fact($0) }
            }
            if !research.timeline.isEmpty {
                heading(settings.t("research.timeline")).id("research-timeline")
                ForEach(research.timeline) { event($0) }
            }
            if !research.sources.isEmpty {
                heading(settings.t("research.sources")).id("research-sources")
                ForEach(research.sources) { ResearchSource(title: $0.displayTitle, address: $0.url) }
            }
        }
    }

    @ViewBuilder
    private var thesis: some View {
        if !research.thesis.isEmpty || !research.thesisExpanded.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                ResearchText(settings.t("research.thesis"), size: 13.5, weight: .semibold, color: palette.text3)
                if !research.thesis.isEmpty { ResearchText(research.thesis, size: 16.5, weight: .semibold) }
                if !research.thesisExpanded.isEmpty { ResearchText(research.thesisExpanded, size: 15.5) }
            }
            .padding(.top, 24)
            .id("research-thesis")
        }
    }

    private func section(_ section: ResearchDocument.Section) -> some View {
        let name = Self.name(section, settings)
        let titled = !section.headline.isEmpty && section.headline != name
        return VStack(alignment: .leading, spacing: 12) {
            if titled {
                ResearchText(name, size: 13.5, weight: .semibold, color: palette.text3).padding(.bottom, -4)
            }
            ResearchText(titled ? section.headline : name, size: 19, weight: .bold).accessibilityAddTraits(.isHeader)
            ForEach(Array(section.paragraphs.enumerated()), id: \.offset) { ResearchText($1, size: 15.5) }
            ForEach(Array(section.details.enumerated()), id: \.offset) { ResearchBullet(text: $1) }
        }
        .padding(.top, 36)
        .id("research-\(section.id)")
    }

    private func heading(_ title: String) -> some View {
        ResearchText(title, size: 19, weight: .bold)
            .accessibilityAddTraits(.isHeader)
            .padding(.top, 36)
    }

    private func fact(_ fact: ResearchDocument.Fact) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if !fact.title.isEmpty { ResearchText(fact.title, size: 16, weight: .semibold) }
            if !fact.body.isEmpty { ResearchText(fact.body, size: 15.5) }
            if !fact.whyInteresting.isEmpty { ResearchText(fact.whyInteresting, size: 15, color: palette.text2) }
            ResearchFootnote(address: fact.sourceURL)
        }
        .padding(.top, 18)
    }

    private func event(_ event: ResearchDocument.TimelineEvent) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            if !event.date.isEmpty { ResearchText(event.date, size: 13.5, weight: .semibold, color: palette.accentText) }
            if !event.event.isEmpty { ResearchText(event.event, size: 15.5) }
            if !event.whyItMatters.isEmpty { ResearchText(event.whyItMatters, size: 15, color: palette.text2) }
            ResearchFootnote(address: event.sourceURL)
        }
        .padding(.top, 18)
    }
}

private struct ResearchPicture: View {
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.settingsPalette) private var palette
    @Environment(\.openURL) private var openURL
    var media: ResearchDocument.MediaItem

    var body: some View {
        if let picture = URL(string: media.displayImageURL), !media.displayImageURL.isEmpty {
            let target = URL(string: media.url.isEmpty ? media.sourceURL : media.url)
            VStack(alignment: .leading, spacing: 10) {
                Button { if let target { openURL(target) } } label: {
                    palette.surface2
                        .frame(height: 190)
                        .overlay {
                            AsyncImage(url: picture, transaction: Transaction(animation: .easeOut(duration: 0.25))) { phase in
                                if let image = phase.image { image.resizable().scaledToFill().transition(.opacity) }
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(target == nil)
                .accessibilityLabel(media.title.isEmpty ? settings.t("research.source_note") : media.title)
                if !media.title.isEmpty { ResearchText(media.title, size: 13, color: palette.text3) }
            }
            .padding(.top, 28)
        }
    }
}

/// A small link to where one statement comes from.
private struct ResearchFootnote: View {
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.settingsPalette) private var palette
    var address: String

    var body: some View {
        if !address.isEmpty, let url = URL(string: address) {
            Link(destination: url) {
                Text(settings.t("research.source_note"))
                    .settingsText(.section)
                    .foregroundStyle(palette.accentText)
                    .frame(minHeight: SettingsMetrics.touch)
                    .contentShape(Rectangle())
            }
            .padding(.vertical, -8)
        }
    }
}

private struct ResearchSource: View {
    @Environment(\.settingsPalette) private var palette
    var title: String
    var address: String

    var body: some View {
        if let url = URL(string: address) {
            let site = (url.host ?? "").replacingOccurrences(of: "www.", with: "")
            Link(destination: url) {
                HStack(spacing: 12) {
                    SettingsRowText(title: title, detail: site == title ? "" : site, tint: palette.accentText)
                    SettingsRowSymbol(name: "arrow.up.forward")
                }
                .padding(.vertical, 12)
                .contentShape(Rectangle())
            }
        }
    }
}

/// Answers saved before research became an article.
private struct ResearchFacts: View {
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.settingsPalette) private var palette
    var info: AiLyricsRepository.TmiInfo

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !info.description.isEmpty { ResearchText(info.description, size: 15.5).padding(.top, 18) }
            if !info.trivia.isEmpty {
                heading(settings.t("tmi.did_you_know"))
                ForEach(Array(info.trivia.enumerated()), id: \.offset) { ResearchBullet(text: $1).padding(.top, 12) }
            }
            if !info.confidence.isEmpty {
                ResearchText(settings.tf("tmi.confidence_format", info.confidence), size: 13, color: palette.text3).padding(.top, 20)
            }
            sources(settings.t("tmi.verified_sources"), info.verifiedSources)
            sources(settings.t("tmi.related_sources"), info.relatedSources)
            sources(settings.t("tmi.other_sources"), info.otherSources)
        }
    }

    private func heading(_ title: String) -> some View {
        ResearchText(title, size: 19, weight: .bold).accessibilityAddTraits(.isHeader).padding(.top, 36)
    }

    @ViewBuilder
    private func sources(_ title: String, _ sources: [AiLyricsRepository.TmiSource]) -> some View {
        if !sources.isEmpty {
            heading(title)
            ForEach(sources, id: \.self) { ResearchSource(title: $0.displayTitle, address: $0.url) }
        }
    }
}
