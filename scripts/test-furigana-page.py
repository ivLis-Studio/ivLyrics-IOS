#!/usr/bin/env python3
"""Drive the production furigana repository with a scripted page in place of WebKit.

The page's own script is not run here; the fixture answers for it: a dictionary that did not download, a page whose
process iOS ended, and normal answers.
"""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "ivLyrics-IOS"
repository = (SRC / "FuriganaRepository.swift").read_text().replace("import WebKit\nimport UIKit\n", "import CoreGraphics\n")
models = (SRC / "Models.swift").read_text()
fixtures = r'''
import CoreGraphics
import Foundation
enum UIApplication { static let didReceiveMemoryWarningNotification = Notification.Name("ivlyrics.fixture.memory") }
final class WKNavigation {}
struct WKWebsiteDataStore { static func `default`() -> Self { .init() } }
struct WKScriptMessage { var name: String, body: Any }
@MainActor protocol WKNavigationDelegate: AnyObject {
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!)
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView)
}
extension WKNavigationDelegate { func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {} }
@MainActor protocol WKScriptMessageHandler: AnyObject {
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage)
}
@MainActor final class WKUserContentController {
    var handlers: [String: WKScriptMessageHandler] = [:]
    func add(_ handler: WKScriptMessageHandler, name: String) { handlers[name] = handler }
    func removeAllScriptMessageHandlers() { handlers = [:] }
}
@MainActor final class WKWebViewConfiguration {
    var userContentController = WKUserContentController()
    var websiteDataStore = WKWebsiteDataStore.default()
}
@MainActor final class WKWebView {
    static var pages: [WKWebView] = []
    let configuration: WKWebViewConfiguration
    weak var navigationDelegate: WKNavigationDelegate?
    var isHidden = false, scripts: [String] = []
    init(frame: CGRect, configuration: WKWebViewConfiguration) {
        self.configuration = configuration
        Self.pages.append(self)
    }
    func loadHTMLString(_ html: String, baseURL: URL?) {}
    func evaluateJavaScript(_ script: String) { scripts.append(script) }
    func stopLoading() {}
    /// The page has loaded, whether or not its library did.
    func finishLoading() { navigationDelegate?.webView(self, didFinish: WKNavigation()) }
    func answer(_ payload: [String: Any]) {
        let id = scripts.last!.components(separatedBy: "\"").first { $0.hasPrefix("f") && Int($0.dropFirst()) != nil }!
        let controller = configuration.userContentController
        controller.handlers["furiganaResult"]?.userContentController(controller, didReceive: .init(name: "furiganaResult", body: ["requestId": id, "payload": payload]))
    }
}
'''
checks = r'''
import Foundation
@main @MainActor struct Regression {
    static var count = 0
    static func check(_ value: Bool, _ message: String) {
        count += 1
        if !value { print("FAIL \(message)"); exit(1) }
    }
    static let good: [String: Any] = ["ok": true, "lines": ["<ruby>猫<rt>ねこ</rt></ruby>"]]
    static var page: WKWebView { WKWebView.pages.last! }
    static func main() async {
        let repository = FuriganaRepository()
        var answered: [String: FuriganaRepository.Response] = [:]
        func ask(_ song: String) async {
            let lyrics = LyricsResult(lines: [LyricsLine(startTimeMs: 0, endTimeMs: 1, text: "猫")], providerLabel: "", detail: "", karaoke: false)
            let requests = WKWebView.pages.last?.scripts.count ?? 0, pages = WKWebView.pages.count
            Task { answered[song] = await repository.loadFurigana(track: TrackSnapshot(title: song, artist: "Artist"), baseResult: lyrics, bypassCache: true) }
            for _ in 0..<200 where WKWebView.pages.count == pages && (WKWebView.pages.last?.scripts.count ?? 0) == requests { await Task.yield() }
        }
        func answer(_ song: String) async -> FuriganaRepository.Response? {
            for _ in 0..<200 where answered[song] == nil { await Task.yield() }
            return answered[song]
        }

        // The app starts offline: the page loads without its library.
        await ask("offline")
        page.finishLoading()
        page.answer(["ok": false, "error": "Kuromoji library not loaded"])
        var response = await answer("offline")
        check(response?.hadError == true && response?.logs.last == "Kuromoji library not loaded", "The failure is reported")
        await ask("online")
        check(WKWebView.pages.count == 2, "The next song loads the page again")
        page.finishLoading()
        page.answer(good)
        response = await answer("online")
        check(response?.hadError == false && response?.result.lines[0].furiganaText == "<ruby>猫<rt>ねこ</rt></ruby>", "Furigana works once the library loads")
        await ask("next")
        page.answer(good)
        response = await answer("next")
        check(response?.hadError == false && WKWebView.pages.count == 2, "A working page is kept")

        // iOS ends the page's process in the background, or while it works.
        await ask("interrupted")
        let ended = page
        repository.webViewWebContentProcessDidTerminate(ended)
        response = await answer("interrupted")
        check(response?.hadError == true, "The waiting song is answered at once")
        await ask("after")
        check(WKWebView.pages.count == 3, "The next song loads a new page")
        repository.webViewWebContentProcessDidTerminate(ended)
        page.finishLoading()
        page.answer(good)
        response = await answer("after")
        check(response?.hadError == false, "A late report about the old page doesn't stop the new one")
        print("Furigana page regression: \(count) checks passed")
    }
}
'''
with tempfile.TemporaryDirectory(prefix="ivlyrics-furigana-") as directory:
    directory = Path(directory)
    for name, source in [("Repository", repository), ("Models", models[:models.index("enum AppStatus:")]), ("Fixtures", fixtures), ("Regression", checks)]:
        (directory / f"{name}.swift").write_text(source)
    executable = directory / "regression"
    subprocess.run(["swiftc", *(str(directory / f"{name}.swift") for name in ["Repository", "Models", "Fixtures", "Regression"]),
                    *(str(SRC / f"{name}.swift") for name in ["Utilities", "TinySegmenter", "BoundedLRUCache", "DiskCaches"]), "-o", str(executable)], check=True)
    subprocess.run([str(executable)], check=True, timeout=30)
