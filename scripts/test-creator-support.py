#!/usr/bin/env python3
"""Look up the supporter tiers of a song's creators with the production client and fixture HTTP, and count requests."""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "ivLyrics-IOS"
models = (SRC / "Models.swift").read_text()
checks = r'''
import Foundation
final class Discord: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var requests: [String] = []
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let user = request.url!.lastPathComponent
        DispatchQueue.main.async { [self] in
            Self.requests.append(user)
            let role = user.hasSuffix("1") ? "1530978173590966282" : "1530978124073013478"
            // Answers arrive one after another, as they do from a server.
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(Self.requests.count) * 0.03) { [self] in
                client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: Data(#"{"data":{"roles":[{"id":"\#(role)"}]}}"#.utf8))
                client?.urlProtocolDidFinishLoading(self)
            }
        }
    }
    override func stopLoading() {}
}
@main struct Regression {
    static func check(_ value: Bool, _ message: String) { if !value { print("FAIL \(message)"); exit(1) } }
    static func main() async throws {
        URLProtocol.registerClass(Discord.self)
        let suite = "ivlyrics.creator-support-regression"
        UserDefaults.standard.removePersistentDomain(forName: suite)
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let creators = (1...3).map { "10000000000000000\($0)" }
        let decoration = LyricsResult.SyncContributor.Decoration(mode: "solid", solidColor: "#112233", gradientStartColor: "", gradientEndColor: "", gradientAngle: 0)
        let contributors = creators.map { LyricsResult.SyncContributor(name: "Creator", userHash: $0, profileAvailable: true, anonymous: false, isPrivate: false, decoration: decoration) }
        var tiers: [[String: String]] = []
        for _ in 0..<3 {
            // Each play of the song within the hour.
            let client = CreatorSupportClient(defaults: UserDefaults(suiteName: suite)!)
            tiers.append(await client.load(contributors: contributors).mapValues(\.tier))
        }
        check(tiers.allSatisfy { $0 == [creators[0]: "monthly", creators[1]: "supporter", creators[2]: "supporter"] }, "Tiers \(tiers)")
        check(Discord.requests.sorted() == creators, "Three creators are looked up once in three plays, not \(Discord.requests.count) times")
        let refreshed = try await CreatorSupportClient(defaults: UserDefaults(suiteName: suite)!).tier(userHash: creators[0], forceRefresh: true)
        check(refreshed == "monthly" && Discord.requests.count == 4, "The user's own tier can still be refreshed")
        print("Creator support regression: \(Discord.requests.count) requests checked")
    }
}
'''
with tempfile.TemporaryDirectory(prefix="ivlyrics-creator-support-") as directory:
    directory = Path(directory)
    (directory / "Models.swift").write_text(models[:models.index("enum AppStatus:")])
    (directory / "Regression.swift").write_text(checks)
    executable = directory / "regression"
    subprocess.run(["swiftc", str(directory / "Models.swift"), str(directory / "Regression.swift"),
                    *(str(SRC / f"{name}.swift") for name in ["CreatorSupportClient", "Utilities", "TinySegmenter"]), "-o", str(executable)], check=True)
    subprocess.run([str(executable)], check=True, timeout=30)
