#!/usr/bin/env python3
"""Run the settings' own rules: dragging into an order, moving a provider, search text, reading direction and
the release notes shown before an update. Also check that nothing opens unseen below the settings."""
from pathlib import Path
import json
import re
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "ivLyrics-IOS"
settings = (SRC / "AppSettings.swift").read_text()
content = (SRC / "ContentView.swift").read_text()
root = (SRC / "SettingsView.swift").read_text()


def declaration(source, prefix):
    start = source.index(prefix)
    end = source.index("{", start) + 1
    depth = 1
    while depth:
        depth += (source[end] == "{") - (source[end] == "}")
        end += 1
    return source[start:end]


# The settings cover the whole player. The sign-in page and the update found by a manual check used to open
# below that cover, where nobody saw them; the settings present both themselves.
requests = declaration(root, "private var sheet: Binding<ShownSheet?>")
for request in ["model.inAppBrowserURL", "model.updateDialogPresented", "model.cloudMonthlyRequiredAlertPresented"]:
    assert request in requests, request
presented = root[root.index(".settingsSheet(item: sheet)"):]
for view in ["SettingsBrowserSheet(url: url)", "UpdateSheet()"]:
    assert view in presented, view
player_sheets = declaration(content, "private var requestedSheets: [PlayerSheet]")
assert "guard !coverOnScreen, !showingSettings, !model.initialSetupPresented else { return [] }" in player_sheets
assert "if let browserURL = model.inAppBrowserURL, !showingSettings {" in content, "the sign-in page loads once"
assert content.count("UpdateSheet()") == 1 and content.count("InAppBrowserOverlay(") == 1

# A sheet is given the app's objects by name. One that has to find them by itself ends the app when it opens.
sheets = (SRC / "SettingsSheets.swift").read_text()
opener = re.compile(r"\.(?:sheet|popover|fullScreenCover)\(")
openers = {path.name: len(opener.findall(path.read_text())) for path in SRC.glob("*.swift") if not path.name.startswith("Debug")}
assert {name: count for name, count in openers.items() if count} == {"ContentView.swift": 3, "SettingsSheets.swift": 1}, openers
presenter = declaration(sheets, "private struct SettingsSheetPresenter")
complete = declaration(presenter, "private func complete(")
for handed in [complete, *(declaration(content[found.start():], "") for found in opener.finditer(content))]:
    assert ".environmentObject(settings)" in handed and ".environmentObject(model)" in handed, handed
assert ".environment(\\.settingsAlwaysDark, alwaysDark)" in complete
# A page of the navigation stack leaves its sheets to the settings screen. Presented by the page itself, a sheet can stay
# open after a choice was made or its close button was tapped.
assert presenter.index("if let host {") < presenter.index("host.sheet = SettingsSheetRequest(") < presenter.index("content.sheet(item: $item) { complete($0) }")
settings_body = declaration(root, "struct SettingsView: View")
assert settings_body.index("NavigationStack(") < settings_body.index(".environment(\\.settingsSheetHost, navigator)") < settings_body.index(".settingsSheet(item: sheet)")
# One sheet at a time, and whoever asked for it hears once that it is gone.
assert "navigator.sheet = nil" in requests and "closed()" not in requests
assert ".onChange(of: model.currentTrackKey) { _, key in navigator.songChanged(to: key) }" in settings_body

# A sheet takes one answer, also while it slides away.
answer = declaration(sheets, "    private func answer(_ item: Item)")
assert answer.index("guard !answered else { return }") < answer.index("answered = true") < answer.index("dismiss()") < answer.index("item.action()")
assert declaration(sheets, "struct SettingsConfirmationSheet").count("leaves: true") == 2
option = declaration(sheets, "private struct SettingsChoiceList")
assert option.index("guard !chosen else { return }") < option.index("chosen = true") < option.index("onSelect(option.value)") < option.index("dismiss()")
menu = (SRC / "LyricsMetaMenuView.swift").read_text()
# Every list of languages has the names of the app's language, and its search knows the English ones too.
assert "keywords: $0.name" in declaration((SRC / "SettingsOptions.swift").read_text(), "enum SettingsLanguage")
assert "[$0.title, $0.value, $0.keywords]" in declaration(sheets, "    private var filtered: [SettingsChoice]")
# A list that finds nothing says so and stays as high as it was.
assert "if options.isEmpty { SettingsNoResults() }" in option
assert "guard !long, contentHeight > 0 else { return [.medium, .large] }" in declaration(sheets, "    private var detents: Set<PresentationDetent>")
popup = declaration(menu, "struct LyricsTrackSheet:")
assert "closing = true" in popup and ".allowsHitTesting(!closing)" in popup
# The song and the way out stay in sight while its settings scroll.
assert popup.count("SettingsSheetHeader(") == 1 and popup.index("pinned: true") < popup.index("ScrollView {") < popup.index("LyricsTrackPanel(")
# What was begun for one song counts for that song: lists close with it, and a file or a question about it outlives it.
panel = declaration(menu, "struct LyricsTrackPanel: View")
sections = declaration(panel, "if !needsSong || !song.isEmpty")
assert ".id(song)" in sections and ".environment(\\.settingsSong, song)" in sections
for lasting in [".fileImporter(", ".settingsSheet(item: $question)"]:
    assert lasting not in sections and panel.count(lasting) == 1 and menu.count(lasting) == 1, lasting
assert "songLanguage.environment(\\.settingsSong, model.currentTrackKey)" in (SRC / "SettingsAIPages.swift").read_text()
assert "coordinator.picker?.dismiss" in (SRC / "SettingsFields.swift").read_text()
# A look at another tab keeps the typed address and the loaded videos, which would have to be asked for again.
assert "@StateObject private var video = TrackVideoState()" in declaration(menu, "private struct LyricsTrackSections: View")
assert "@State" not in declaration(menu, "private struct TrackVideoTab: View")
# A colour that is none is said on the sheet where it was typed.
assert "SettingsToast(announces: false)" in declaration((SRC / "SettingsAppearancePage.swift").read_text(), "private struct SettingsSpeakerColorSheet")
# A button that is tapped twice while its page slides away leaves that page alone.
removal = declaration((SRC / "SettingsAIProviderPage.swift").read_text(), "struct SettingsOpenAIConnectionPage: View")
assert removal.index("guard navigator.path.last == .openAIConnection(connectionID)") < removal.index("navigator.path.removeLast()")
# A preview at the top of a page shows all of its content, however small the phone and large the text.
previews = (SRC / "SettingsPreviews.swift").read_text()
assert ".environment(\\.settingsPreviewLimit, previewLimit)" in (SRC / "SettingsPage.swift").read_text()
for name in ["SettingsLyricsPreview", "SettingsMainScreenPreview", "SettingsVinylPreview"]:
    preview = declaration(previews, f"struct {name}: View")
    assert ".modifier(SettingsPreviewFit(anchor: " in preview and "minHeight: min(limit, " in preview, name
# Going to another page and back keeps what was typed but not saved.
assert "onAppear" not in (SRC / "LrclibEndpointSettingsView.swift").read_text()
assert "!(push < 0 ? progress.first : progress.last)" in declaration((SRC / "SettingsReorder.swift").read_text(), "func scrollAtEdge(")
# An identifier around a sheet would take the place of those of its buttons.
update = (SRC / "UpdateSheet.swift").read_text()
assert update.index('.accessibilityIdentifier("update.sheet")') < update.index(".safeAreaInset(")
# The row of a provider stays the link it is; replacing its element would take its action away.
link = declaration((SRC / "SettingsLyricsProviderPages.swift").read_text(), "    private func link(")
assert "NavigationLink(value: route)" in link and "accessibilityElement" not in link
# The menu over the player is dark whatever the settings look like, and so is what it opens.
assert ".environment(\\.settingsAlwaysDark, true)" in popup and menu.count("settingsAlwaysDark") == 1
for name, modifier in [("SettingsDesign.swift", "private struct SettingsSurfaceEnvironment"), ("SettingsSheets.swift", "private struct SettingsSheetSurface")]:
    assert "alwaysDark ? .dark : SettingsTheme.palette(settings.settingsTheme)" in declaration((SRC / name).read_text(), modifier), name
assert "picker.overrideUserInterfaceStyle = style" in (SRC / "SettingsFields.swift").read_text()

# A word only gets places to break when it is wider than its column; otherwise the text stands as it is.
components = (SRC / "SettingsComponents.swift").read_text()
shown = declaration(components, "struct SettingsWords: View")
assert shown.index("ViewThatFits(in: .horizontal) {") < shown.index("line(shown, symbol)", shown.index("ViewThatFits")) < shown.index("line(Self.breakable(shown, in: locale), symbol)")

# Looking at a provider leaves the choice for research alone, and tests ask the provider on screen.
provider = (SRC / "SettingsAIProviderPage.swift").read_text()
callers = [path.name for path in sorted(SRC.glob("*.swift")) if re.search(r"settings\.setProvider\(", path.read_text())]
assert callers == ["SettingsAIPages.swift"], callers
assert "model.testAIConnection(provider.id)" in provider and "settings.setAIProviderProfile(provider.id, draft)" in provider
assert not re.search(r"settings\.(apiKeys|baseUrl|model|maxTokens|temperature|providerId)\b", provider)
view_model = (SRC / "AppViewModel.swift").read_text()
assert 'settings.aiProviderProfiles["pollinations"]?.apiKeys' in declaration(view_model, "private func firstPollinationsAuthToken()")
for user in ["var motionDirector:", "func requestMotionDirection(", "func showTmiForCurrentTrack(", "private func loadCulturalAnnotationsIfNeeded(", "var tmiLoadingText:",
             "private func requestPronunciationTiming("]:
    assert "settings.snapshot.forResearch" in declaration(view_model, user), user

# What a description says beyond its title can at least be found: every one is on a page or in the search.
bundle = json.loads((SRC / "Resources/AppI18nStrings.json").read_text())["ko"]
views = "\n".join(path.read_text() for path in [*SRC.glob("Settings*.swift"), SRC / "LyricsMetaMenuView.swift"])
search = (SRC / "SettingsSearch.swift").read_text()
for key in sorted(bundle):
    if not key.endswith("_desc") or not re.match(r"(setting|vinyl\.settings|creator_privacy|cloud_sync|lyrics\.local)\.", key): continue
    title = key.removesuffix("_desc")
    if f'"{title}"' not in views: continue  # A setting this app does not have.
    by_title = re.search(r'(toggle|size)\("' + re.escape(title) + '"', search)
    assert f'"{key}"' in views or by_title, key
assert '"creator_privacy.private_desc"' in (SRC / "SettingsSystemPage.swift").read_text()
assert 'detail: settings.t("setting.cultural_annotations_desc")' in (SRC / "SettingsAIPages.swift").read_text()

# The AI page has switches for every language and for the one of the song; both parts say which they are.
ai_page = (SRC / "SettingsAIPages.swift").read_text()
assert 'settings.t("section.ai_lyrics") + " · " + settings.t("settings.rules.default")' in ai_page
assert "detail: settings.sequence([own, SettingsLanguage.target(settings, model)])" in ai_page
# The number that counts the providers in use says what it counts.
assert 'settings.t("section.provider")' in declaration((SRC / "SettingsLyricsProviderPages.swift").read_text(), "struct SettingsProviderUseGroup: View")
# A row that a search opened although another setting hides it says so right above itself, wherever it stands on the page.
conditional = declaration(ai_page, "struct SettingsConditionalRow")
assert conditional.index("SettingsConditionNote(controller: controller)") < conditional.index("row()")
notes = "\n".join(path.read_text() for path in SRC.glob("Settings*.swift"))
assert notes.count("SettingsConditionNote(controller:") == 2, "one in the row above and one for the rows of the cultural notes"
for hidden in ["setting.video_scale", "field.solid_color", "setting.karaoke_motion_style", "setting.pronunciation_karaoke_fill"]:
    assert re.search(r'(?:SettingsConditionalRow\(id: |row\()"' + re.escape(hidden) + '"', notes), hidden
# The record in the preview of LP mode only turns while it can be seen.
assert "scenePhase == .active" in declaration((SRC / "SettingsPreviews.swift").read_text(), "struct SettingsVinylPreview: View")

# Opening a page asks no server: models are listed on a tap, and covers come from what the player has loaded.
assert provider.count("AIProviderModels.fetch(") == 1 and "Button { Task { await load() } } label:" in provider
for path in sorted(SRC.glob("Settings*.swift")):
    source = path.read_text()
    for appearing in re.findall(r"\.(?:onAppear|task)(?:\([^)]*\))? \{(?:[^{}]|\{[^{}]*\})*\}", source):
        assert not re.search(r"AIProviderModels|reloadLyrics|refreshCreatorPrivacy|refreshCloudSettings|checkForUpdates", appearing), path.name

code = "import Combine\nimport SwiftUI\n"
code += declaration((SRC / "SettingsReorder.swift").read_text(), "struct SettingsReorderPlaces") + "\n"
code += declaration((SRC / "SettingsReorder.swift").read_text(), "struct SettingsReorderDrag") + "\n"
code += declaration((SRC / "SettingsComponents.swift").read_text(), "enum SettingsSearchText") + "\n"
page = (SRC / "SettingsPage.swift").read_text()
code += declaration(components, "struct SettingsReveal: Equatable") + "\n" + declaration(menu, "enum LyricsMetaMenuTab") + "\n"
code += "class UIResponder: NSObject { @objc func resignFirstResponder() {} }\n"
code += "final class UIApplication { static let shared = UIApplication(); var ended = 0\n"
code += "    func sendAction(_ action: Selector, to: Any?, from: Any?, for event: Any?) { ended += 1 } }\n"
code += "final class SettingsScrollMemory {}\n" + declaration(sheets, "struct SettingsSheetRequest") + "\n"
code += "".join(declaration(page, part) + "\n" for part in ["enum SettingsMenu", "enum SettingsRoute", "@MainActor\nfinal class SettingsNavigator"])
words = declaration((SRC / "SettingsComponents.swift").read_text(), "struct SettingsWords: View")
fitting = words.index("    private static let fitting")
code += "enum Words {\n" + "\n".join([declaration(words, "    static func whole("), declaration(words, "    static func long("),
                                      words[fitting:words.index("\n    ]", fitting) + 6]]) + "\n}\n"
code += "enum Numbers {\n" + "\n".join(declaration((SRC / "SettingsSlider.swift").read_text(), f"    static func {name}(") for name in ["format", "typed"]) + "\n}\n"
code += "extension String {\n" + declaration((SRC / "Utilities.swift").read_text(), "    var trimmed: String") + "\n}\n"
code += "final class AppSettings {\n    struct SpeakerColorSlot {}\n    var lyricsProviderOrder: [String] = []\n    var uiLang = \"en\"\n"
code += "    static let strings = try! JSONDecoder().decode([String: [String: String]].self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2])))\n"
code += "    func t(_ key: String) -> String { Self.strings[uiLang]![key]! }\n"
code += settings[settings.index("    static let languages: [Language] = ["):settings.index("    static let typographySlots")]
code += "\n".join(declaration(settings, part) for part in ["    struct Language: Identifiable", "    func languageDisplayName(",
                                                          "    static func normalizeLanguageCode(", "    func moveLyricsProvider(_ providerId: String, relativeTo"]) + "\n}\n"
code += declaration((SRC / "SettingsDesign.swift").read_text(), "extension AppSettings") + "\n"
code += (SRC / "ReleaseNotes.swift").read_text().replace("import Foundation", "")
checks = r'''
var count = 0
func check(_ value: @autoclosure () -> Bool, _ message: String) {
    count += 1
    if !value() { fatalError(message) }
}

// Every row reaches every place, also when all rows are equally tall and stay inside the list.
for heights in [[66.0, 66, 66, 66], [66, 84, 102, 66, 84], [200, 60], [60, 200], [66]] as [[CGFloat]] {
    let places = SettingsReorderPlaces(heights: heights)
    for index in heights.indices {
        let limits = places.limits(of: index)
        check(places.place(of: index, moved: limits.lowerBound) == 0, "A row can be dragged to the first place")
        check(places.place(of: index, moved: limits.upperBound) == heights.count - 1, "A row can be dragged to the last place")
        check(places.place(of: index, moved: 0) == index, "A touch alone moves nothing")
        for destination in heights.indices {
            let distance = places.distance(from: index, to: destination)
            check(limits.contains(distance), "The resting place lies inside the list")
            check(places.place(of: index, moved: distance) == destination, "The resting place is the chosen place")
        }
    }
}
let equal = SettingsReorderPlaces(heights: [60, 60, 60])
check(equal.place(of: 1, moved: 30) == 1 && equal.place(of: 1, moved: 31) == 2, "Down: half of the neighbour is covered")
check(equal.place(of: 1, moved: -30) == 1 && equal.place(of: 1, moved: -31) == 0, "Up: half of the neighbour is covered")

// A second handle, and rows that come or go under the finger.
var drag = SettingsReorderDrag()
check(drag.begin("a", at: 0) && !drag.begin("b", at: 1) && drag.id == "a", "One row at a time")
check(drag.step("b", at: 1, by: 40, in: equal) == nil && drag.drop("b", at: 1, in: equal) == nil, "The second finger moves nothing")
let step = drag.step("a", at: 0, by: 500, in: equal)!
check(step.offset == 120 && step.target == 2, "The row stops at the end of the list")
// At the edge of the screen the page scrolls along, but only while the row can still go that way.
check(step.last && !step.first, "Nothing is left below the last place")
let between = drag.step("a", at: 0, by: 119, in: equal)!, back = drag.step("a", at: 0, by: -1, in: equal)!
check(!between.last && !between.first && back.first && !back.last, "Between the ends the page may scroll both ways")
let only = SettingsReorderPlaces(heights: [60])
check(drag.step("a", at: 0, by: 0, in: only)!.first && drag.step("a", at: 0, by: 0, in: only)!.last, "A single row has nowhere to go")
drag.makeRoom(at: step.target)
check(drag.listChanged() && drag.id == nil, "A switch turned off meanwhile ends the drag")
check(drag.step("a", at: 0, by: 60, in: equal) == nil && drag.drop("a", at: 0, in: equal) == nil, "The finger that is still down moves nothing")
check(drag.begin("a", at: 0), "The next drag begins again")
drag.makeRoom(at: 2)
check(drag.drop("a", at: 0, in: SettingsReorderPlaces(heights: [60, 60])) == nil && drag.id == nil, "A place that is gone is not used")
check(drag.begin("a", at: 0), "And again")
drag.makeRoom(at: 1)
check(drag.drop("a", at: 0, in: equal) == 1 && drag.settling, "Dropped at its place")
check(drag.drop("a", at: 0, in: equal) == nil && !drag.listChanged(), "Dropped once; its own move does not end it")
check(drag.begin("c", at: 2), "The next row need not wait for the last one to glide home")
drag.settled("a")
check(drag.id == "c" && !drag.settling, "The end of that glide leaves the new drag alone")

// Providers that are off keep their place in the stored order.
let settings = AppSettings()
func moved(_ id: String, _ target: String, after: Bool) -> [String] {
    settings.lyricsProviderOrder = ["a", "off", "b", "c"]
    settings.moveLyricsProvider(id, relativeTo: target, after: after)
    return settings.lyricsProviderOrder
}
check(moved("a", "b", after: true) == ["off", "b", "a", "c"], "Down past the next provider in use")
check(moved("c", "a", after: false) == ["c", "a", "off", "b"], "Up to the first place")
check(moved("a", "c", after: true) == ["off", "b", "c", "a"], "Down to the last place")
check(moved("a", "a", after: true) == ["a", "off", "b", "c"], "Onto itself")
check(moved("a", "unknown", after: true) == ["a", "off", "b", "c"], "Next to an unknown provider")

MainActor.assumeIsolated {
    let navigator = SettingsNavigator()
    var closed: [String] = []
    func request(_ name: String, song: String? = nil) -> SettingsSheetRequest {
        SettingsSheetRequest(id: UUID(), song: song, content: AnyView(EmptyView()), closed: { closed.append(name) })
    }
    navigator.sheet = request("first")
    navigator.sheet = request("second")
    check(closed == ["first"], "A row whose sheet was replaced can open it again")
    navigator.sheet = nil
    check(closed == ["first", "second"], "A closed sheet says so once")
    navigator.sheet = request("every song")
    navigator.songChanged(to: "next")
    check(navigator.sheet != nil && closed.count == 2, "The next song leaves a sheet about every song open")
    navigator.sheet = request("one song", song: "next")
    navigator.songChanged(to: "next")
    check(navigator.sheet != nil, "News about the same song leaves its sheet open")
    navigator.songChanged(to: "")
    check(navigator.sheet == nil && closed == ["first", "second", "every song", "one song"], "A sheet about one song closes with it")

    navigator.path = [.menu(.ai), .aiProvider("gemini")]
    check(navigator.path.count == 2, "A page below another one")
    navigator.path.append(.aiProvider("claude"))
    check(navigator.path == [.menu(.ai), .aiProvider("gemini")], "A quick second tap opens nothing on top")
    let typing = UIApplication.shared.ended
    navigator.path.removeLast()
    check(UIApplication.shared.ended == typing + 1, "Going back ends typing, which saves a number or colour")
    navigator.path.append(.aiProvider("claude"))
    check(UIApplication.shared.ended == typing + 1, "Going on leaves the keyboard alone")
}

check(SettingsSearchText.normalized(" Über  ÄB ") == "uberab", "Search ignores case, spaces and accents")
check(SettingsSearchText.initialConsonants("밝기") == "ㅂㄱ" && SettingsSearchText.isInitialConsonantQuery("ㅂㄱ"), "Initial consonants")
check(!SettingsSearchText.isInitialConsonantQuery("밝ㄱ") && !SettingsSearchText.isInitialConsonantQuery(""), "Only consonants")

check(Words.whole("3.5초 이상 ivLyrics처럼") == "3.5\u{2060}초 이상 ivLyrics\u{2060}처럼", "Korean endings stay with a number or a Latin name")
check(Words.whole("+값은 일찍, -값은 늦게") == "+값은 일찍, -\u{2060}값은 늦게", "A sign stays with its word")
check(Words.whole("API 키 (기본)") == "API 키 (기본)" && Words.whole("Größe 120 px") == "Größe 120 px", "Other text is left alone")

// Only a word that may be too wide is measured, together with everything that cannot leave its line.
check(Words.long(in: "Verlaufshintergrundbewegung", at: .large).isEmpty, "Nothing is measured at the usual text size")
check(Words.long(in: "Pronunciation Lab", at: .xxxLarge) == ["Pronunciation"], "One long word")
check(Words.long(in: "Album-/Verlaufshintergrundbewegung.", at: .xxxLarge) == ["Verlaufshintergrundbewegung."], "A line can end after a hyphen or slash")
check(Words.long(in: "Zwischenspielmarkierungen\u{00A0}· Text", at: .accessibility3) == ["Zwischenspielmarkierungen\u{00A0}·"], "A separator stays with its word")
check(Words.long(in: "Text eins\nzwei", at: .accessibility5).isEmpty, "Short words")

// The number of a slider can be typed.
func typed(_ text: String, instead value: Double, _ range: ClosedRange<Double> = 0...100, step: Double = 1, decimals: Int = 0) -> Double? {
    Numbers.typed(text, instead: value, range: range, step: step, decimals: decimals)
}
check(typed("55", instead: 30) == 55 && abs(typed(" 0,35 ", instead: 0.3, 0...2, step: 0.05, decimals: 2)! - 0.35) < 1e-9, "A number")
check(typed("500", instead: 30) == 100 && typed("-5", instead: 30) == 0, "Kept within the scale")
check(typed("1000", instead: 512, 256...65536, step: 256) == 1024, "Moved to the nearest step")
check(typed("1000", instead: 1000, 256...65536, step: 256) == nil, "A number between two steps that was only looked at stays")
check(typed("", instead: 30) == nil && typed("abc", instead: 30) == nil && typed("30", instead: 30) == nil, "Nothing new")

check(settings.sequence(["1", "2"]) == "1  →  2", "Left to right")
settings.uiLang = "ar"
check(settings.sequence(["1", "2"]).contains("←") && AppSettings.readsRightToLeft("fa") && !AppSettings.readsRightToLeft("ko"), "Right to left")

// Languages are listed in their own words and in those of the app.
func listed(_ uiLang: String) -> [String: String] {
    settings.uiLang = uiLang
    return Dictionary(uniqueKeysWithValues: AppSettings.languages.map { ($0.code, settings.listName($0)) })
}
let inKorean = listed("ko"), inEnglish = listed("en"), inGerman = listed("de")
check(inKorean["ja"] == "日本語 · 일본어" && inKorean["en"] == "English · 영어" && inKorean["zh-CN"] == "简体中文 · 중국어 간체", "Korean list")
check(inEnglish["ja"] == "日本語 · Japanese" && inEnglish["en"] == "English" && inEnglish["zh-TW"] == "繁體中文 · Traditional Chinese", "English list")
check(inGerman["zh-CN"] == "简体中文 · Vereinfachtes Chinesisch" && listed("fr")["ko"] == "한국어 · Coréen" && listed("tr")["en"] == "English · İngilizce", "A capital first letter")
check(listed("ar")["ja"] == "\u{200F}日本語 · اليابانية" && inGerman["ar"] == "\u{200E}العربية · Arabisch", "The own name is read first")
for language in AppSettings.languages {
    let names = listed(language.code)
    check(names[language.code] == language.nativeName, "The language of the app is named once: \(names[language.code]!)")
    for other in AppSettings.languages where other != language {
        check(names[other.code]!.contains(other.nativeName + " · ") && !names[other.code]!.contains("("), "\(other.code) in \(language.code): \(names[other.code]!)")
    }
}

// The template every release is written from, with something in each part.
var notes = try! String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8)
for (key, value) in ["ko_summary": "한국어 요약.", "en_summary": "English summary.",
                     "ko_sections": "### 가사\n- **새 기능**: 설명 [링크](https://example.com)\n\n### 빈 제목",
                     "en_sections": "### Lyrics\n- **New**: Text with \u{60}code\u{60}\n- Plain item"] {
    notes = notes.replacingOccurrences(of: "{\(key)}", with: value)
}
let korean = ReleaseNotes.parse(notes, language: "ko")
check(korean == [.init(kind: .text, text: "한국어 요약."), .init(kind: .heading, text: "가사"),
                 .init(kind: .item, title: "새 기능", text: "설명 링크")], "Korean notes: \(korean)")
let english = ReleaseNotes.parse(notes, language: "de")
check(english == [.init(kind: .text, text: "English summary."), .init(kind: .heading, text: "Lyrics"),
                  .init(kind: .item, title: "New", text: "Text with code"), .init(kind: .item, text: "Plain item")], "English notes: \(english)")
check(!ReleaseNotes.parse("- Fixed a crash", language: "ko").isEmpty, "Notes without the template are shown as they are")
check(ReleaseNotes.parse("", language: "ko").isEmpty, "No notes")
print("Settings logic: \(count) checks passed")
'''
with tempfile.TemporaryDirectory(prefix="ivlyrics-settings-logic-") as temp:
    path = Path(temp)
    (path / "main.swift").write_text(code + checks)
    subprocess.run(["xcrun", "swiftc", str(path / "main.swift"), "-o", str(path / "checks")], check=True)
    subprocess.run([str(path / "checks"), str(ROOT / ".github/release-notes-template.md"), str(SRC / "Resources/AppI18nStrings.json")], check=True)
