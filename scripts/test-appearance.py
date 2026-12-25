#!/usr/bin/env python3
"""Execute production appearance policies and settings with isolated preferences (no Xcode)."""
from pathlib import Path
import re
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "ivLyrics-IOS"
settings = (SRC / "AppSettings.swift").read_text()
view = (SRC / "ContentView.swift").read_text()
pages = "\n".join(path.read_text() for path in sorted(SRC.glob("Settings*Page*.swift")))
video = (SRC / "YouTubeBackdropView.swift").read_text()


def declaration(source, prefix):
    start = source.index(prefix)
    first = source.index("{", start)
    depth = 1
    end = first + 1
    while depth:
        depth += (source[end] == "{") - (source[end] == "}")
        end += 1
    return source[start:end].replace("private ", "")


# The moving title is measured with the font SwiftUI draws at the user's text size (macOS has no Dynamic Type to run).
title = declaration(view, "private struct AndroidSlidingMetadataText")
assert "return .custom(name, size: size)" in (SRC / "FontLoader.swift").read_text(), "The drawn font follows Dynamic Type"
assert "UIFontMetrics(forTextStyle: .body).scaledFont(" in declaration(title, "var measuredFont: UIFont")
assert ".dynamicTypeSize(textSize)" in title and "UIContentSizeCategory(textSize)" in title, "Drawn and measured at the same size"
assert "let font = measuredFont" in title and "max(font.lineHeight, unscaledFont.lineHeight)" in title

names = ["titleTapAction", "landscapeOriginalLyricsEnabled", "landscapeArtworkEnabled",
         "lyricsNotFoundNoticeEnabled", "backgroundVideoFallback", "backgroundVideoAspect", "backgroundVideoEdgeToEdge",
         "backgroundArtworkFixed"]
cloud_start = settings.index("    private static let cloudSettingKeys:")
cloud_end = settings.index("\n    ]", cloud_start) + len("\n    ]")
merge_start = settings.index("        for key in Self.cloudSettingKeys {", settings.index("    func importCloudSettings("))
merge_end = settings.index("\n\n        let loaded =", merge_start)
code = 'import Foundation\nextension String { var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) } }\n'
code += "final class AppSettings {\nlet defaults: UserDefaults\nvar isBootstrapping = true\nvar revisions = 0\nfunc bumpBackgroundRevisionIfNeeded() { revisions += 1 }\n"
code += settings[cloud_start:cloud_end] + "\n"
for constant in ["backgroundGradient", "backgroundBlurGradient", "backgroundVideo", "backgroundSolid"]:
    code += next(line for line in settings.splitlines() if line.strip().startswith(f"static let {constant} =")) + "\n"
for name in names:
    code += next(line for line in settings.splitlines() if line.strip().startswith(f"@Published var {name}:" )).replace("@Published ", "") + "\n"
code += "init(defaults: UserDefaults) { self.defaults = defaults\n"
for name in names:
    code += next(line for line in settings.splitlines() if line.strip().startswith(f"{name} = ") and "defaults." in line) + "\n"
code += "isBootstrapping = false\n}\n"
for prefix in ["private func set(_ key: String, _ value: String)", "private func set(_ key: String, _ value: Bool)",
               "func exportCloudSettings()", "static func normalizeVideoFallback(", "static func normalizeBackgroundMode(",
               "static func normalizeHexColor(", "static func clampBackgroundVideoScale(", "struct BackgroundSettings:",
               "private static func backgroundSettingsJson(", "private static func backgroundSettings(from"]:
    code += declaration(settings, prefix) + "\n"
code += "func importCloudSettings(_ values: [String: Any]) {\n" + settings[merge_start:merge_end] + "\nlet loaded = AppSettings(defaults: defaults)\n"
for name in names:
    assignment = f"{name} = loaded.{name}"
    assert assignment in settings
    code += assignment + "\n"
code += "}\n}\n"
checks = r'''
var count = 0
func check(_ value: @autoclosure () -> Bool, _ label: String) {
    count += 1; if !value() { fatalError(label) }
}
let suite = "ivlyrics-appearance-\(UUID().uuidString)"
let defaults = UserDefaults(suiteName: suite)!
defer { defaults.removePersistentDomain(forName: suite) }
let s = AppSettings(defaults: defaults)
check(s.titleTapAction == "track", "Preserve existing title navigation default")
check(s.landscapeOriginalLyricsEnabled && s.landscapeArtworkEnabled && s.lyricsNotFoundNoticeEnabled, "Existing visibility defaults")
check(s.backgroundVideoFallback == AppSettings.backgroundBlurGradient && s.backgroundVideoAspect == "fill" && s.backgroundVideoEdgeToEdge, "Preserve old video defaults")
check(!s.backgroundArtworkFixed, "Album art keeps drifting by default")
s.titleTapAction = "disabled"; s.landscapeOriginalLyricsEnabled = false; s.landscapeArtworkEnabled = false
s.lyricsNotFoundNoticeEnabled = false; s.backgroundVideoFallback = AppSettings.backgroundSolid
s.backgroundVideoAspect = "stretch"; s.backgroundVideoEdgeToEdge = false; s.backgroundArtworkFixed = true
let cloud = s.exportCloudSettings()
check(cloud.count == 8, "All new settings exported")
defaults.removePersistentDomain(forName: suite)
s.importCloudSettings(cloud.merging(["spotify_client_secret": "never sync"]) { a, _ in a })
let restored = AppSettings(defaults: defaults)
check(restored.titleTapAction == "disabled" && !s.landscapeOriginalLyricsEnabled && !s.landscapeArtworkEnabled && !s.lyricsNotFoundNoticeEnabled, "Cloud reload updates observed visibility")
check(restored.backgroundVideoAspect == "stretch" && !restored.backgroundVideoEdgeToEdge && restored.backgroundVideoFallback == AppSettings.backgroundSolid, "Video preferences survive restart/cloud sync")
check(restored.backgroundArtworkFixed, "Fixed album art survives restart/cloud sync")
check(defaults.string(forKey: "spotify_client_secret") == nil, "Cloud allowlist remains intact")
let background = AppSettings.BackgroundSettings(mode: AppSettings.backgroundVideo, brightness: 100, blur: 0, noise: false, reduceMotion: false, solidColor: "#123456", videoScale: 100, videoFallback: AppSettings.backgroundSolid, videoAspect: "fit", videoEdgeToEdge: false)
let json = AppSettings.backgroundSettingsJson(background)
check(AppSettings.backgroundSettings(from: json, fallback: background) == background, "Per-track background fields round-trip")
let legacy = AppSettings.backgroundSettings(from: ["mode": AppSettings.backgroundVideo], fallback: background)
check(legacy.videoAspect == "fit" && !legacy.videoEdgeToEdge, "Old track overrides inherit new global fields")
// Fixing the album art stills only an album-art background, as Reduce motion does.
for mode in [AppSettings.backgroundGradient, AppSettings.backgroundBlurGradient, AppSettings.backgroundSolid, AppSettings.backgroundVideo] {
    var moving = background
    moving.mode = mode
    check(AppearancePolicy.artworkFixed(moving, fixed: false) == moving, "Off leaves every background unchanged")
    let fixed = AppearancePolicy.artworkFixed(moving, fixed: true)
    check(fixed.reduceMotion == (mode == AppSettings.backgroundGradient), "Only album art holds still")
    var expected = moving
    expected.reduceMotion = fixed.reduceMotion
    check(fixed == expected, "Nothing else changes")
}
for aspect in ["fit", "fill", "stretch"] { check(AppearancePolicy.videoAspect(aspect) == aspect, "Supported aspect") }
check(AppearancePolicy.videoAspect("invalid") == "fill", "Invalid aspect fallback")
check(AppSettings.normalizeVideoFallback(AppSettings.backgroundVideo) == AppSettings.backgroundBlurGradient, "No recursive video fallback")
check(AppearancePolicy.videoDimOpacity(100) == 0 && AppearancePolicy.videoDimOpacity(0) == 1, "Native video brightness endpoints")
for value in -10...110 {
    check((0...1).contains(AppearancePolicy.videoDimOpacity(value)), "Dimming clamps")
    if value < 110 { check(AppearancePolicy.videoDimOpacity(value) >= AppearancePolicy.videoDimOpacity(value + 1), "Dimming is monotonic") }
}
check(AppearancePolicy.videoStageCSS("fit").contains("min(100vw"), "Fit preserves full 16:9 frame")
check(AppearancePolicy.videoStageCSS("fill").contains("min-width:"), "Fill covers viewport")
for landscape in [false, true] {
    for edges in [false, true] {
        check(AppearancePolicy.videoLeavesScreenUncovered(aspect: "fit", edgeToEdge: edges, landscape: landscape), "A fitted video leaves bands")
        for aspect in ["fill", "stretch", "invalid"] {
            check(AppearancePolicy.videoLeavesScreenUncovered(aspect: aspect, edgeToEdge: edges, landscape: landscape) == (landscape && !edges),
                  "A covering video leaves only the landscape safe area, and only without edge-to-edge")
        }
    }
}
for uri in ["spotify:album:abc123", "spotify:playlist:abc123", "spotify:artist:abc123", "spotify:track:abc123"] {
    let destination = AppearancePolicy.spotifyDestination(uri)!
    check(destination.app.absoluteString == uri && destination.web.host == "open.spotify.com", "Navigation only deep link")
}
for uri in ["", "javascript:alert(1)", "https://evil.test", "spotify:playlist:../bad", "spotify:playlist:", "spotify:local:a:b:c", "spotify:playlist:a?play=true"] {
    check(AppearancePolicy.spotifyDestination(uri) == nil, "Reject unsafe/absent context")
}
print("Appearance regression: \(count) checks passed")
'''

# Wiring checks complement the executed policies; they do not claim SwiftUI/WKWebView visual QA.
for name in names:
    assert f"settings.binding(\\.{name})" in pages or f"\\.{name})" in pages, name
assert view.count("model.handleTitleTap()") == 3
assert '.environment(\\.originalLyricsVisible, settings.landscapeOriginalLyricsEnabled)' in view
assert 'if originalLyricsVisible {' in view and 'if useVocalPartSupplements {' in view
assert 'scaleY(var(--stretch-y,1))' in video and "reportVideo('failed')" in video
assert 'videoVisible ? AppearancePolicy.videoDimOpacity' in view
# The player background reads the fixed-artwork choice; per-track overrides stay as stored.
assert "AppearancePolicy.artworkFixed(settings.effectiveBackgroundSettings(trackKey: model.currentTrackKey)," in view
# The system's Reduce Motion stops the drift the same way as the app's own option.
player_background = declaration(view, "struct PlayerBackgroundView: View")
assert "@Environment(\\.accessibilityReduceMotion) var accessibilityReduceMotion" in player_background
assert "if accessibilityReduceMotion { background.reduceMotion = true }" in declaration(player_background, "var effectiveBackground:")
assert "guard !background.reduceMotion else { return false }" in declaration(view, "func backgroundShouldAnimate(")
assert 'SettingsToggleRow(title: settings.t("setting.artwork_fixed"), isOn: settings.binding(\\.backgroundArtworkFixed)' in pages
# What the video leaves uncovered is black while it shows; a covering video keeps the old fade.
section = view[view.index("private struct YouTubeBackdropSection: View"):view.index("private func backgroundShouldAnimate(")]
assert section.index("if AppearancePolicy.videoLeavesScreenUncovered(") < section.index("Color.black\n                    .opacity(videoVisible ? 1 : 0)") \
    < section.index(".ignoresSafeArea()") < section.index("videoLayer\n")
assert ".ignoresSafeArea(.container, edges: background.videoEdgeToEdge || !isLandscape ? .all : .bottom)" in section
assert "func handleTitleTap()" in (SRC / "AppViewModel.swift").read_text()
with tempfile.TemporaryDirectory(prefix="ivlyrics-appearance-") as temp:
    path = Path(temp)
    (path / "main.swift").write_text(code + checks)
    subprocess.run(["xcrun", "swiftc", str(SRC / "AppearancePolicy.swift"), str(SRC / "LrclibEndpoint.swift"), str(path / "main.swift"), "-o", str(path / "checks")], check=True)
    subprocess.run([str(path / "checks")], check=True)
