#!/usr/bin/env python3
"""Run the production release ordering of the GitHub update check, without network or a device.

A GitHub IPA and an App Store build of one version can carry different build numbers, so the
version must decide and the build number may only order builds of the same version. Fixture runs
(UI tests, screenshots) must not start the automatic check: a newer release on GitHub would put
its dialog over the screen they verify.
"""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "ivLyrics-IOS"
checker = (SRC / "UpdateChecker.swift").read_text()
order = checker[checker.index("enum AppVersionOrder {"):checker.index("struct AppUpdateInfo:")]
assert "AppVersionOrder.isNewer(" in checker, "the update check no longer uses AppVersionOrder"

view_model = (SRC / "AppViewModel.swift").read_text()
automatic = view_model[view_model.index("    func maybeStartAutomaticUpdateCheck() {"):view_model.index("    func checkForUpdates(manual: Bool) {")]
fixture_guard = automatic.index("if DebugKaraokeFixture.isEnabled { return }")
assert fixture_guard < automatic.index("checkForUpdates(manual: false)"), "fixture runs must not start the automatic check"
assert automatic.rindex("#if DEBUG", 0, fixture_guard) < fixture_guard < automatic.index("#endif", fixture_guard), \
    "the fixture guard must stay inside #if DEBUG"

checks = r'''
var assertions = 0
func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    assertions += 1
    if !condition() { fatalError(message) }
}
check(AppVersionOrder.isNewer(latestName: "2.0.24", latestCode: 99, currentName: "2.0.24", currentCode: 98),
      "A higher build of the same version is an update")
check(!AppVersionOrder.isNewer(latestName: "2.0.24", latestCode: 99, currentName: "2.0.24", currentCode: 99),
      "The installed build is not an update")
check(!AppVersionOrder.isNewer(latestName: "2.0.24", latestCode: 101, currentName: "2.0.25", currentCode: 99),
      "An older version is never an update, whatever its build number")
check(AppVersionOrder.isNewer(latestName: "2.0.25", latestCode: 100, currentName: "2.0.24", currentCode: 101),
      "A newer version is an update even with a lower build number")
check(AppVersionOrder.isNewer(latestName: "2.0.10", latestCode: 50, currentName: "2.0.9", currentCode: 60),
      "Version parts compare as numbers")
check(AppVersionOrder.isNewer(latestName: "2.0.24", latestCode: -1, currentName: "2.0.23", currentCode: 97),
      "Without a version file the version still decides")
check(!AppVersionOrder.isNewer(latestName: "2.0.24", latestCode: -1, currentName: "2.0.24", currentCode: 98),
      "Without a build number the same version is not an update")
check(AppVersionOrder.isNewer(latestName: "", latestCode: 100, currentName: "2.0.24", currentCode: 99),
      "Without a version name the build number decides")
check(!AppVersionOrder.isNewer(latestName: "", latestCode: -1, currentName: "2.0.24", currentCode: 99),
      "Nothing known is not an update")
check(AppVersionOrder.compare("2.0", "2.0.0") == 0, "Missing parts count as zero")
check(AppVersionOrder.compare("2.1", "2.0.9") == 1 && AppVersionOrder.compare("1.9", "2") == -1, "Versions order part by part")
print("UPDATE_CHECKER_PASSED assertions=\(assertions)")
'''

with tempfile.TemporaryDirectory(prefix="ivlyrics-ios-update-") as directory:
    work = Path(directory)
    (work / "main.swift").write_text("import Foundation\n" + order + checks)
    subprocess.run(["xcrun", "swiftc", "-swift-version", "5", str(work / "main.swift"), "-o", str(work / "tests")], check=True)
    subprocess.run([str(work / "tests")], check=True, timeout=60)
