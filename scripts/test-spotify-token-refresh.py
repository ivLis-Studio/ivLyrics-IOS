#!/usr/bin/env python3
"""Renew Spotify tokens through the production service with fixture HTTP and an in-memory credential store.

The fixture behaves like Spotify's PKCE endpoint: every refresh token works once, a second use is invalid_grant.
"""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "ivLyrics-IOS"
models = (SRC / "Models.swift").read_text()
utilities = (SRC / "Utilities.swift").read_text()


def section(source, start, end):
    first = source.index(start)
    return source[first:source.index(end, first + len(start))]


fixtures = '''import Foundation
extension String { var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) } }
enum IvLyricsUtilities {
// UTILITIES
}
// STATUS
enum AppI18n { static func t(_ language: String, _ key: String) -> String { key } }
final class SecureStringStore {
    static let shared = SecureStringStore()
    var values: [String: String] = [:]
    func migratedString(forKey key: String, legacyDefaults: UserDefaults) -> String? { values[key] }
    @discardableResult func set(_ value: String?, forKey key: String) -> Bool { values[key] = value; return true }
    @discardableResult func remove(forKey key: String) -> Bool { values[key] = nil; return true }
}
'''
fixtures = fixtures.replace("// UTILITIES", section(utilities, "    static func encodeParams(", "    static func compactBody("))
fixtures = fixtures.replace("// STATUS", section(utilities, "struct HTTPStatusError:", "extension URLSession {"))
fixtures += section(models, "struct TrackSnapshot:", "struct LyricsLine:")
fixtures += section(models, "struct SpotifyPlaybackSnapshot:", "enum AppStatus:")
checks = r'''
import Foundation
final class SpotifyHTTP: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var valid = "refresh-0"
    nonisolated(unsafe) static var issued = 0, renewals: [String] = [], polls = 0
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        var body = Data()
        if let stream = request.httpBodyStream {
            stream.open(); defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 4096)
            while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { body.append(contentsOf: buffer[0..<count]) }
        }
        let form = URLComponents(string: "?" + String(decoding: body, as: UTF8.self))?.queryItems ?? []
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [self] in
            guard request.url!.path == "/api/token" else {
                Self.polls += 1
                return respond(204, "")
            }
            let used = form.first { $0.name == "refresh_token" }?.value ?? ""
            Self.renewals.append(used)
            guard used == Self.valid else { return respond(400, #"{"error":"invalid_grant","error_description":"Refresh token revoked"}"#) }
            Self.issued += 1
            Self.valid = "refresh-\(Self.issued)"
            respond(200, #"{"access_token":"access-\#(Self.issued)","refresh_token":"\#(Self.valid)","expires_in":3600,"scope":""}"#)
        }
    }
    override func stopLoading() {}
    private func respond(_ status: Int, _ body: String) {
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}
@main @MainActor struct Regression {
    static var count = 0
    static var tokens: [String: String] { SecureStringStore.shared.values }
    static func check(_ value: Bool, _ message: String) {
        count += 1
        if !value { print("FAIL \(message): \(tokens) after \(SpotifyHTTP.renewals)"); exit(1) }
    }
    static func signedIn() -> SpotifyUserPlaybackService {
        SpotifyHTTP.renewals = []
        SecureStringStore.shared.values = ["spotify_user_refresh_token": SpotifyHTTP.valid, "spotify_user_access_token": "expired"]
        UserDefaults.standard.set("client", forKey: "spotify_user_client_id")
        UserDefaults.standard.set(SpotifyRedirectConfiguration.uri, forKey: "spotify_user_redirect_uri")
        UserDefaults.standard.set(0.0, forKey: "spotify_user_expires_at_ms")
        return SpotifyUserPlaybackService()
    }
    static func main() async {
        URLProtocol.registerClass(SpotifyHTTP.self)
        defer {
            for key in ["client_id", "redirect_uri", "expires_at_ms", "scope"] { UserDefaults.standard.removeObject(forKey: "spotify_user_\(key)") }
        }
        // A new track with an expired token: the playback poll, the track details and the queue ask at once,
        // here from two windows that share the stored tokens.
        var service = signedIn()
        let window = SpotifyUserPlaybackService()
        var recoveries = 0
        for each in [service, window] { each.onAuthorizationRecoveryNeeded = { recoveries += 1 } }
        async let playback = try? service.currentPlayback(clientId: "client")
        async let metadata = try? service.metadataAccessToken(clientId: "client")
        async let queue = service.nextQueuedTrack(clientId: "client")
        async let second = try? window.metadataAccessToken(clientId: "client")
        let results = await (playback, metadata, queue, second)
        check(recoveries == 0 && tokens["spotify_user_refresh_token"] == SpotifyHTTP.valid, "The user stays signed in")
        check(SpotifyHTTP.renewals == ["refresh-0"], "One renewal serves everyone")
        check(results.1 == "access-1" && results.3 == "access-1" && service.connected && window.connected, "Everyone gets the new token")

        // The task that asked is cancelled. Spotify has replaced the token by then, so its answer still counts.
        service = signedIn()
        let poll = Task { try await service.metadataAccessToken(clientId: "client") }
        try? await Task.sleep(nanoseconds: 50_000_000)
        poll.cancel()
        _ = await poll.result
        check(tokens["spotify_user_refresh_token"] == "refresh-2" && SpotifyHTTP.valid == "refresh-2", "A cancelled poll keeps the new refresh token")

        // Disconnecting while Spotify answers.
        service = signedIn()
        let late = Task { try await service.metadataAccessToken(clientId: "client") }
        try? await Task.sleep(nanoseconds: 50_000_000)
        service.disconnect()
        let answer = await late.result
        check(tokens["spotify_user_refresh_token"] == nil && tokens["spotify_user_access_token"] == nil && !service.connected, "An answer after disconnecting signs nobody in")
        check((try? answer.get()) == nil, "An answer after disconnecting is not handed out")

        // A revoked token still ends the session, and the next sign-in can renew again.
        service = signedIn()
        SecureStringStore.shared.values["spotify_user_refresh_token"] = "revoked"
        service.onAuthorizationRecoveryNeeded = { recoveries += 1 }
        _ = try? await service.metadataAccessToken(clientId: "client")
        check(recoveries == 1 && tokens["spotify_user_refresh_token"] == nil && !service.connected, "A revoked token asks for a new sign-in")
        service = signedIn()
        let renewed = try? await service.metadataAccessToken(clientId: "client")
        check(renewed == "access-\(SpotifyHTTP.issued)" && SpotifyHTTP.renewals.count == 1, "The next session renews normally")
        print("Spotify token refresh regression: \(count) checks passed")
    }
}
'''
with tempfile.TemporaryDirectory(prefix="ivlyrics-token-refresh-") as directory:
    directory = Path(directory)
    (directory / "Fixtures.swift").write_text(fixtures)
    (directory / "Regression.swift").write_text(checks)
    executable = directory / "regression"
    subprocess.run(["swiftc", str(directory / "Fixtures.swift"), str(directory / "Regression.swift"),
                    *(str(SRC / f"{name}.swift") for name in ["SpotifyUserPlaybackService", "SpotifyPlaybackRetryPolicy", "SpotifyRedirectConfiguration"]),
                    "-o", str(executable)], check=True)
    subprocess.run([str(executable)], check=True, timeout=60)
