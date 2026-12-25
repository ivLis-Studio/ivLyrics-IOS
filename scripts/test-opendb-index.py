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


state = "".join(line + "\n" for line in repository.splitlines() if line.startswith("    private var openDb"))
production = state + "".join(section(repository, start, end) for start, end in [
    ("    private func availableSyncDataProviderIds(", "    private func canProviderParticipate("),
    ("    private func shouldRequestSyncDataFromOpenDb(", "    private func markSyncDataServerCacheBypass("),
    ("    private func markOpenDbUnavailable(", "    private func parseSyncDataResponse("),
    ("    private func isCancellationError(", "    private func postForm("),
    ("    private func jsonObject(", "    private func jsonArray("),
    ("    private func stringValue(", "    private func int64Value("),
    ("    private func nowMs(", "\n}\n"),
]).replace("private func", "func").replace("private struct", "struct")
fixtures = section(models, "struct TrackSnapshot:", "struct LyricsLine:") + '''
enum AppSettings {
    static func lyricsProviderById(_ id: String) -> String? { ["lrclib", "unison"].contains(id) ? id : nil }
}
actor Server {
    static let shared = Server()
    var requests: [String] = [], files: [String: String] = [:], failure: URLError?
    func publish(_ files: [String: String]) { self.files = files; requests = []; failure = nil }
    func fail(_ code: URLError.Code) { failure = URLError(code) }
    func answer(_ name: String) throws -> String {
        requests.append(name)
        if let failure { throw failure }
        return files[name]!
    }
}
final class Files: @unchecked Sendable {
    var values: [String: String] = [:]
    func get(_ key: String) -> String { values[key] ?? "" }
    func put(_ key: String, body: String) { values[key] = body }
}
actor Repository {
    let defaults: UserDefaults, syncDataResponseCache = Files()
    let lrclibProviderId = "lrclib", openDbOrigin = "https://fixture.test", openDbRoot = "https://fixture.test/opendb"
    let openDbUnavailableRetryMs: Int64 = 5 * 60 * 1000
    init(defaults: UserDefaults) { self.defaults = defaults }
    func get(_ url: String) async throws -> String {
        let name = URL(string: url)!.lastPathComponent
        let body = try await Server.shared.answer(name)
        try await Task.sleep(nanoseconds: 3_000_000)
        return body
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
    /// Song 0 is in the base, song n is added by delta n and song 100 is removed by delta 2.
    static func files(deltas: Int, current: Int, damaged: String = "") -> [String: String] {
        var files = ["base.json": json(["items": ["lrclib": [isrc(0), "us-aaa-00 00100"], "unison": [isrc(0)], "retired": [isrc(0)]]])]
        for day in 1...deltas {
            files["delta-\(day).json"] = json(["add": ["lrclib": [isrc(day)]], "remove": day == 2 ? ["lrclib": [isrc(100)]] : [:]])
        }
        files["delta-current.json"] = json(["add": ["lrclib": [isrc(current)]], "remove": [:]])
        func entry(_ name: String) -> [String: Any] { ["url": "data/\(name)", "sha256": name == damaged ? "0123abcd" : IvLyricsUtilities.sha256(files[name]!)] }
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

        // The next day the current delta has become a finished one, and later only the current delta changes.
        func expire() { UserDefaults(suiteName: suite)!.set(1.0, forKey: "sync_data_opendb_fetched_at_ms") }
        await server.publish(files(deltas: 22, current: 51))
        expire()
        listed = await providers(repository, isrc(51))
        requested = await requests()
        check(listed == ["lrclib"] && requested == ["manifest.json", "delta-22.json", "delta-current.json"], "A new day downloads only its own files: \(requested)")
        await server.publish(files(deltas: 22, current: 52))
        await repository.clearOpenDbCache()
        listed = await providers(repository, isrc(52))
        requested = await requests()
        check(listed == ["lrclib"] && requested == ["manifest.json", "delta-current.json"], "Reloading a song downloads only what may have changed: \(requested)")
        for (song, expected) in [(0, ["lrclib", "unison"]), (21, ["lrclib"]), (22, ["lrclib"]), (51, []), (100, [])] as [(Int, Set<String>)] {
            listed = await providers(repository, isrc(song))
            check(listed == expected, "Stored files give the same list for song \(song): \(listed)")
        }

        // A file that isn't the one the manifest describes is used but never stored.
        repository = Self.repository()
        await server.publish(files(deltas: 2, current: 50, damaged: "base.json"))
        _ = await providers(repository, isrc(0))
        await repository.clearOpenDbCache()
        listed = await providers(repository, isrc(0))
        requested = await requests()
        check(listed == ["lrclib", "unison"] && requested.filter { $0 == "base.json" }.count == 2 && requested.filter { $0 == "delta-1.json" }.count == 1,
              "Only a file with the expected hash is kept: \(requested)")

        // The song is skipped while the list is loading.
        await server.publish(files(deltas: 3, current: 50))
        repository = Self.repository()
        let skipped = Task { [repository] in await providers(repository, isrc(0)) }
        while await requests().count < 2 { await Task.yield() }
        skipped.cancel()
        _ = await skipped.value
        listed = await providers(repository, isrc(0))
        check(listed == ["lrclib", "unison"], "The next song still finds its community sync")
        requested = await requests()
        check(requested.count == 6, "The next song continues the download of the skipped one: \(requested)")

        // The current song and the next one in the queue.
        await server.publish(files(deltas: 3, current: 50))
        repository = Self.repository()
        async let first = providers(repository, isrc(1)), second = providers(repository, isrc(2))
        let both = await [first, second]
        requested = await requests()
        check(both == [["lrclib"], ["lrclib"]] && requested.count == 6, "Two songs share one download: \(requested)")

        // The cache is cleared while an older list is loading.
        await server.publish(files(deltas: 3, current: 50))
        repository = Self.repository()
        let older = Task { [repository] in await providers(repository, isrc(50)) }
        while await requests().count < 6 { await Task.yield() }
        await repository.clearOpenDbCache()
        await server.publish(files(deltas: 3, current: 60))
        listed = await providers(repository, isrc(60))
        check(listed == ["lrclib"], "Clearing the cache loads the new list")
        listed = await older.value
        check(listed == ["lrclib"], "The song that waited for the older list still gets it")
        listed = await providers(repository, isrc(60))
        check(listed == ["lrclib"], "The older list doesn't replace the new one")

        // Another window has refreshed the stored list.
        let window = Self.repository(keepingData: true)
        await server.publish(files(deltas: 3, current: 70))
        expire()
        listed = await providers(window, isrc(70))
        check(listed == ["lrclib"], "The other window has the new list")
        listed = await providers(repository, isrc(70))
        check(listed == ["lrclib"], "This window uses it")
        expire()
        let before = await requests().count
        listed = await providers(window, isrc(70))
        requested = await requests()
        check(listed == ["lrclib"] && requested.count == before + 1, "An unchanged manifest reuses the stored list")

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
