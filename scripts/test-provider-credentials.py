#!/usr/bin/env python3
"""Send production requests that carry keys or tokens to a local HTTP server and check where those end up.

Compiles the HTTP helpers of AiLyricsRepository.swift, the model list request, the Pollinations client and the
Spotify token and song requests in a Foundation fixture. 127.0.0.1 and localhost are the same server under two host
names, so a redirect between them leaves the host. The shared URLCache writes to a temporary directory, which must
not contain a key afterwards. Answers about songs are still kept for as long as Spotify allows, in memory.
"""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import re
import sqlite3
import subprocess
import tempfile
import threading
import time

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "ivLyrics-IOS"
repository = (SRC / "AiLyricsRepository.swift").read_text()
utilities = (SRC / "Utilities.swift").read_text()
spotify = (SRC / "SpotifyUserPlaybackService.swift").read_text()
lyrics = (SRC / "LyricsRepository.swift").read_text()
pollinations = (SRC / "PollinationsAuthClient.swift").read_text()


def section(source, start, end):
    first = source.index(start)
    return source[first:source.index(end, first + len(start))]


# Requests that are not run here: one that sets a credential header has to stay out of the cache as well.
for file in sorted(SRC.glob("*.swift")):
    for request in file.read_text().split(" URLRequest(url:")[1:]:
        request = request[:max(0, request.find("(for: request"))]
        if '"Authorization"' in request or "-api-key" in request:
            assert "keepOutOfURLCache()" in request or "no-store" in request, f"{file.name} caches a request with credentials"

fixtures = r'''import Foundation
extension String { var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) } }
enum IvLyricsUtilities {
    static func compactBody(_ body: String) -> String { body }
    static func encodeParams(_ params: [String: String]) -> String { params.map { $0.key + "=" + $0.value }.joined(separator: "&") }
}
// STATUS
actor AiLyricsRepository {
// PRODUCTION
}
struct SpotifyTokens {
    var tokenEndpoint: String
    let networkRequestTimeout: TimeInterval = 5
    func failure(_ domain: String, code: Int, _ key: String) -> NSError { NSError(domain: domain, code: code) }
// SPOTIFY
}
actor SpotifyLookups {
    let networkRequestTimeout: TimeInterval = 5
    private var spotifyAnswers = BoundedLRUCache<String, (expiresAtMs: Int64, body: String)>(capacity: 32)
    private func nowMs() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }
// LOOKUPS
}
'''
for marker, value in [
    ("STATUS", utilities[utilities.index("struct HTTPStatusError:"):]),
    ("PRODUCTION", "".join(section(repository, start, end) for start, end in [
        ("    private func postJson(", "    private func parseJsonObjectResponse("),
        ("    private func extractProviderErrorMessage(", "    private func parseStringArray("),
        ("    private func stringValue(", "    private func intValue("),
    ])),
    ("SPOTIFY", section(spotify, "    private func postTokenRequest(", "    private func saveTokenResponse(")
     + section(lyrics, "    private func postForm(", "    private func jsonObject(")),
    ("LOOKUPS", section(lyrics, "    private func get(", "    private func isCancellationError(")),
]:
    fixtures = fixtures.replace("// " + marker, value.replace("private func", "func"))
api = 'static let apiBaseURL = "https://gen.pollinations.ai"'
assert api in pollinations
pollinations = pollinations.replace(api, "nonisolated(unsafe) static var apiBaseURL = CommandLine.arguments[1]")
checks = r'''
import Foundation
@main struct Regression {
    static func main() async throws {
        let server = CommandLine.arguments[1]
        URLCache.shared = URLCache(memoryCapacity: 0, diskCapacity: 20_000_000, directory: URL(fileURLWithPath: CommandLine.arguments[2]))
        let repository = AiLyricsRepository()
        let claude = ["x-api-key": "SECRET-claude"], gemini = ["x-goog-api-key": "SECRET-gemini"]

        // What an earlier version stored goes away with the next request to the same address.
        for method in ["GET", "POST"] {
            var earlier = URLRequest(url: URL(string: "\(server)/api/earlier-\(method)")!)
            earlier.httpMethod = method
            earlier.setValue("SECRET-earlier-\(method)", forHTTPHeaderField: "x-api-key")
            _ = try await URLSession.shared.data(for: earlier)
        }
        print("stored")
        fflush(stdout)
        _ = readLine()
        _ = try await repository.getText("\(server)/api/earlier-GET", headers: claude)
        _ = try await repository.postJson("\(server)/api/earlier-POST", body: [:], headers: claude)

        for host in ["127.0.0.1", "localhost"] {
            let redirect = "\(server)/redirect/\(host)"
            _ = try await repository.postJson("\(redirect)/post", body: ["model": "test"], headers: claude)
            _ = try await repository.postJsonSse("\(redirect)/stream", body: ["model": "test"], headers: claude) { _, data in data }
            _ = try await repository.getText("\(redirect)/get", headers: gemini)
            for provider in ["claude", "gemini"] {
                _ = try await AIProviderModels.fetch(.init(provider: provider, baseURL: "\(redirect)/\(provider)",
                                                           apiKeys: "SECRET-\(provider)", pollinationsAccessToken: ""))
            }
        }

        let bearer = ["Authorization": "Bearer SECRET-bearer"]
        _ = try await repository.postJson("\(server)/api/post", body: ["model": "test"], headers: bearer)
        _ = try await repository.postJsonSse("\(server)/api/stream", body: ["model": "test"], headers: bearer) { _, data in data }
        _ = try await repository.getText("\(server)/api/models?key=SECRET-query", headers: [:])
        _ = try await AIProviderModels.fetch(.init(provider: "groq", baseURL: "\(server)/api", apiKeys: "SECRET-groq", pollinationsAccessToken: ""))
        _ = try await PollinationsAuthClient().fetchKeyInfo(accessToken: "SECRET-login")
        let spotify = SpotifyTokens(tokenEndpoint: "\(server)/api/token")
        _ = try await spotify.postTokenRequest(["refresh_token": "SECRET-refresh"])
        _ = try await spotify.postForm("\(server)/api/client", params: [:], headers: ["Authorization": "Basic SECRET-client"])
        let lookups = SpotifyLookups()
        for answer in ["kept", "kept", "once", "once"] {
            _ = try await lookups.get("\(server)/songs/\(answer)", headers: ["Authorization": "Bearer SECRET-song"])
        }
        _ = try await lookups.get("\(server)/songs/kept", headers: ["Authorization": "Bearer SECRET-song", "Accept-Language": "en"])

        // Stored after everything above, so once this is on disk the rest would be as well.
        _ = try await URLSession.shared.data(from: URL(string: "\(server)/api/without-credentials")!)
        _ = readLine()
    }
}
'''
received = []


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *arguments):
        pass

    def reply(self):
        self.rfile.read(int(self.headers.get("Content-Length") or 0))
        received.append((self.headers["Host"].split(":")[0], self.path.split("?")[0], "SECRET" in str(self.headers)))
        if self.path.startswith("/redirect/"):
            target, path = self.path.removeprefix("/redirect/").split("/", 1)
            self.send_response(307)
            self.send_header("Location", f"http://{target}:{server.server_port}/redirected/{path}")
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        body = b"data: text\n\n" if self.path.endswith("/stream") else b'{"data": [], "models": []}'
        self.send_response(200)
        self.send_header("Content-Length", str(len(body)))
        if self.path.startswith("/songs/"):
            self.send_header("Cache-Control", "public, max-age=600" if self.path == "/songs/kept" else "private, max-age=0")
        self.end_headers()
        self.wfile.write(body)

    do_GET = do_POST = reply


with tempfile.TemporaryDirectory(prefix="ivlyrics-credentials-", ignore_cleanup_errors=True) as directory:
    directory = Path(directory)
    cache = directory / "cache"
    cache.mkdir()
    (directory / "Fixtures.swift").write_text(fixtures)
    (directory / "PollinationsAuthClient.swift").write_text(pollinations)
    (directory / "Regression.swift").write_text(checks)
    executable = directory / "regression"
    subprocess.run(["swiftc", str(directory / "Fixtures.swift"), str(SRC / "BoundedLRUCache.swift"), str(SRC / "AIProviderModels.swift"),
                    str(SRC / "PerplexityAgentAPI.swift"), str(directory / "PollinationsAuthClient.swift"),
                    str(directory / "Regression.swift"), "-o", str(executable)], check=True)
    server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    process = subprocess.Popen([str(executable), f"http://127.0.0.1:{server.server_port}", str(cache)],
                               stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)

    def cached_bytes(marker):
        while True:
            stored = b"".join(file.read_bytes() for file in cache.rglob("*") if file.is_file())
            if marker in stored:
                return stored
            assert process.poll() is None, f"The requests failed (exit {process.returncode})"
            time.sleep(0.1)

    process.stdout.readline()
    for method in [b"GET", b"POST"]:
        cached_bytes(b"SECRET-earlier-" + method)
    process.stdin.write("\n")
    process.stdin.flush()
    cached_bytes(b"/api/without-credentials")
    process.kill()
    process.wait()
    server.shutdown()
    # Only what is still stored: SQLite leaves deleted rows in the file until it writes over them.
    database = sqlite3.connect(next(cache.rglob("Cache.db")))
    database.execute("VACUUM INTO ?", [str(directory / "stored.db")])
    database.close()
    stored = (directory / "stored.db").read_bytes()

redirected = [(host, path.removeprefix("/redirected"), key) for host, path, key in received if path.startswith("/redirected/")]
paths = ["/post", "/stream", "/get", "/claude/models", "/gemini/models"]
assert [path for host, path, key in redirected if host == "127.0.0.1" and key] == paths, "A redirect on the same host keeps the key"
assert [path for host, path, key in redirected if host == "localhost"] == paths, "Every redirect is followed"
leaked = [path for host, path, key in redirected if host == "localhost" and key]
assert not leaked, f"API key sent to the host a redirect names: {leaked}"
songs = [path for _, path, _ in received if path.startswith("/songs/")]
assert songs == ["/songs/kept", "/songs/once", "/songs/once", "/songs/kept"], f"An answer is asked for again only when Spotify wants that, or in another language: {songs}"
on_disk = sorted(set(re.findall(rb"SECRET-[\w-]+", stored)))
assert not on_disk, f"Credentials in the URL cache on disk: {on_disk}"
print(f"Provider credentials regression: {len(redirected)} redirected requests and {len(stored)} cached bytes checked")
