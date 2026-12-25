#!/usr/bin/env python3
"""Count what the production playback clocks publish to views while the app is on screen and in the background."""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "ivLyrics-IOS"
model = (SRC / "AppViewModel.swift").read_text()


def declaration(marker):
    start = model.index(marker)
    cursor = model.index("{", start) + 1
    depth = 1
    while depth:
        depth += (model[cursor] == "{") - (model[cursor] == "}")
        cursor += 1
    return model[start:cursor].replace("fileprivate ", "")


# The app is visible in the inactive step on the way back from the background, not only once it is active.
background = declaration("    func appDidEnterBackground()")
assert background.index("publishViewClocks(false)") < background.index("guard spotifyLivePolling")
for name in ["appWillResignActive", "appDidBecomeActive"]:
    body = declaration(f"    func {name}()")
    assert body.index("publishViewClocks(true)") < body.index("pictureInPictureController."), name
content = (SRC / "ContentView.swift").read_text()
phases = content[content.index(".onChange(of: scenePhase)"):content.index("@unknown default:", content.index(".onChange(of: scenePhase)"))]
assert "case .inactive:\n                    model.appWillResignActive()" in phases

production = "import Combine\nimport Foundation\n"
production += declaration("final class PlaybackClock: ObservableObject") + "\n"
production += declaration("final class PlaybackProgressClock: ObservableObject") + "\n"
production += "@MainActor final class Model {\n    let playbackClock = PlaybackClock(), playbackProgress = PlaybackProgressClock(), durationMs: Int64 = 200_000\n"
production += "    var nowPositionMs: Int64 { playbackClock.nowPositionMs }\n"
production += "    func tick(_ position: Int64) { playbackClock.nowPositionMs = position; playbackProgress.update(positionMs: position, durationMs: durationMs) }\n"
production += declaration("    private func publishViewClocks(").replace("private ", "") + "\n}\n"
checks = r'''
import Combine
import Foundation
@main @MainActor struct Regression {
    static var count = 0
    static func check(_ value: Bool, _ message: String) {
        count += 1
        if !value { print("FAIL \(message)"); exit(1) }
    }
    static func main() {
        let model = Model()
        model.playbackProgress.setTrackPixelWidth(1_000, for: UUID())
        var frames = 0, progress = 0, position: Int64 = 0
        let subscriptions = [model.playbackClock.objectWillChange.sink { frames += 1 }, model.playbackProgress.objectWillChange.sink { progress += 1 }]
        func play(seconds: Int) {
            frames = 0
            progress = 0
            for _ in 0..<(seconds * 60) { position += 16; model.tick(position) }
        }
        play(seconds: 10)
        check(frames == 600 && progress > 10, "Every frame on screen is published: \(frames), \(progress)")
        model.publishViewClocks(false)
        play(seconds: 10)
        check(frames == 0 && progress == 0, "Nothing is published in the background: \(frames), \(progress)")
        check(model.nowPositionMs == position, "Picture in picture still reads the current position")
        model.publishViewClocks(true)
        check(frames == 1 && progress == 1, "Coming back publishes the current position once: \(frames), \(progress)")
        model.publishViewClocks(true)
        check(frames == 1 && progress == 1, "Becoming active after that publishes nothing more: \(frames), \(progress)")
        play(seconds: 10)
        check(frames == 600 && progress > 10, "Every frame is published again: \(frames), \(progress)")
        withExtendedLifetime(subscriptions) {}
        print("Background clock regression: \(count) checks passed")
    }
}
'''
with tempfile.TemporaryDirectory(prefix="ivlyrics-background-clocks-") as directory:
    directory = Path(directory)
    (directory / "Production.swift").write_text(production)
    (directory / "Regression.swift").write_text(checks)
    executable = directory / "regression"
    subprocess.run(["swiftc", str(directory / "Production.swift"), str(directory / "Regression.swift"), "-o", str(executable)], check=True)
    subprocess.run([str(executable)], check=True, timeout=30)
