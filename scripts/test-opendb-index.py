#!/usr/bin/env python3
"""Run the production OpenDB lookup of LyricsRepository against a scripted OpenDB server.

OpenDB lists the songs that have community sync. The fixture publishes a manifest, a base, daily deltas and the
current delta like the real one, and counts what is requested. Nothing uses the network.
"""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "ivLyrics-IOS"
repository = (SRC / "LyricsRepository.swift").read_text()
models = (SRC / "Models.swift").read_text()


def section(source, start, end):
    first = source.index(start)
    return source[first:source.index(end, first + len(start))]


production = "".join(section(repository, start, end) for start, end in [
    ("    private func availableSyncDataProviderIds(", "    private func canProviderParticipate("),
    ("    private func shouldRequestSyncDataFromOpenDb(", "    private func markSyncDataServerCacheBypass("),
    ("    private func markOpenDbUnavailable(", "    private func parseSyncDataResponse("),
    ("    private func isCancellationError(", "    private func postForm("),
    ("    private func jsonObject(", "    private func jsonArray("),
    ("    private func stringValue(", "    private func int64Value("),
    ("    private func nowMs(", "\n}\n"),
]).replace("private func", "func")
fixtures = section(models, "struct TrackSnapshot:", "struct LyricsLine:") + '''
enum AppSettings {
    static func lyricsProviderById(_ id: String) -> String? { ["lrclib", "unison"].contains(id) ? id : nil }
}
actor Server {
    static let shared = Server()
    var requests: [String] = [], files: [String: String] = [:], failure: URLError?
    func publish(_ files: [String: String]) { self.files = files; requests = []; failure = nil }
    func fail(_ code: URLError.Code) { failure = URLError(code) }
    func log(_ name: String) { requests.append(name) }
}
actor Repository {
    let defaults: UserDefaults
    let lrclibProviderId = "lrclib", openDbOrigin = "https://fixture.test", openDbRoot = "https://fixture.test/opendb"
    let openDbUnavailableRetryMs: Int64 = 5 * 60 * 1000
    init(defaults: UserDefaults) { self.defaults = defaults }
    func get(_ url: String) async throws -> String {
        let name = URL(string: url)!.lastPathComponent
        await Server.shared.log(name)
        try await Task.sleep(nanoseconds: 3_000_000)
        if let failure = await Server.shared.failure { throw failure }
        return await Server.shared.files[name]!
    }
// PRODUCTION
}
'''.replace("// PRODUCTION", production)
checks = r'''
import Foundation
@main struct Regression {
    nonisolated(unsafe) static var count = 0
    static let suite = "ivlyrics.opendb-regression"
    static func check(_ value: Bool, _ message: String) {
        count += 1
        if !value { print("FAIL \(message)"); exit(1) }
    }
    static func isrc(_ index: Int) -> String { String(format: "USAAA%07d", index) }
    static func json(_ object: Any) -> String { String(decoding: try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]), as: UTF8.self) + "\n" }
    /// Song 0 is in the base, song n is added by delta n and song 100 is removed by the last delta.
    static func files(deltas: Int, current: Int) -> [String: String] {
        var files = ["base.json": json(["items": ["lrclib": [isrc(0), "us-aaa-00 00100"], "unison": [isrc(0)], "retired": [isrc(0)]]])]
        for day in 1...deltas {
            files["delta-\(day).json"] = json(["add": ["lrclib": [isrc(day)]], "remove": day == deltas ? ["lrclib": [isrc(100)]] : [:]])
        }
        files["delta-current.json"] = json(["add": ["lrclib": [isrc(current)]], "remove": [:]])
        func entry(_ name: String) -> [String: Any] { ["url": "data/\(name)", "sha256": IvLyricsUtilities.sha256(files[name]!)] }
        files["manifest.json"] = json(["schema": 1, "base": entry("base.json"), "deltas": (1...deltas).map { entry("delta-\($0).json") }, "current": entry("delta-current.json")])
        return files
    }
    static func repository(keepingData: Bool = false) -> Repository {
        if !keepingData { UserDefaults.standard.removePersistentDomain(forName: suite) }
        return Repository(defaults: UserDefaults(suiteName: suite)!)
    }
    static func providers(_ repository: Repository, _ isrc: String) async -> Set<String> {
        await repository.availableSyncDataProviderIds(isrc: isrc, log: { _ in })
    }
    static func requests() async -> [String] { await Server.shared.requests }
    static func main() async {
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let server = Server.shared
        await server.publish(files(deltas: 21, current: 50))
        var repository = repository()
        var listed = await providers(repository, isrc(0))
        check(listed == ["lrclib", "unison"], "Every known provider that lists the song, not \(listed)")
        listed = await providers(repository, isrc(21))
        check(listed == ["lrclib"], "A song added by a delta")
        listed = await providers(repository, isrc(50))
        check(listed == ["lrclib"], "A song added by the current delta")
        listed = await providers(repository, isrc(100))
        check(listed.isEmpty, "A song removed by a delta")
        var wanted = await repository.shouldRequestSyncDataFromOpenDb(isrc: "us-aaa-00-00021", provider: " LRCLIB ", log: { _ in })
        check(wanted, "Spelling of the ISRC and provider doesn't matter")
        wanted = await repository.shouldRequestSyncDataFromOpenDb(isrc: isrc(21), provider: "unison", log: { _ in })
        check(!wanted, "Another provider isn't listed")
        var requested = await requests()
        check(requested.count == 24, "First use downloads the manifest and 23 files, then reuses them for six hours: \(requested.count)")

        // The song is skipped while the list is loading.
        await server.publish(files(deltas: 3, current: 50))
        repository = Self.repository()
        let skipped = Task { [repository] in await providers(repository, isrc(0)) }
        while await requests().count < 2 { await Task.yield() }
        skipped.cancel()
        _ = await skipped.value
        listed = await providers(repository, isrc(0))
        check(listed == ["lrclib", "unison"], "The next song still finds its community sync")

        // A server that really fails is left alone for five minutes.
        await server.publish(files(deltas: 3, current: 50))
        await server.fail(.timedOut)
        repository = Self.repository()
        for _ in 0..<3 {
            listed = await providers(repository, isrc(0))
            check(listed.isEmpty, "Without the list no provider is preferred")
        }
        requested = await requests()
        check(requested == ["manifest.json"], "A failing server isn't asked for every song: \(requested)")
        print("OpenDB index regression: \(count) checks passed")
    }
}
'''
with tempfile.TemporaryDirectory(prefix="ivlyrics-opendb-") as directory:
    directory = Path(directory)
    (directory / "Fixtures.swift").write_text("import Foundation\n" + fixtures)
    (directory / "Regression.swift").write_text(checks)
    executable = directory / "regression"
    subprocess.run(["swiftc", str(directory / "Fixtures.swift"), str(directory / "Regression.swift"),
                    *(str(SRC / f"{name}.swift") for name in ["Utilities", "OpenDBRefreshPolicy"]), "-o", str(executable)], check=True)
    subprocess.run([str(executable)], check=True, timeout=60)
