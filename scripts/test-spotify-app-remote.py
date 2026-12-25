#!/usr/bin/env python3
"""Run the production App Remote service against a scripted SDK: which sign-in callbacks it accepts.

The Spotify SDK and UIKit are replaced by the few members the service uses. Nothing opens Spotify or reads the
Keychain.
"""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "ivLyrics-IOS"
service = (SRC / "SpotifyAppRemotePlaybackService.swift").read_text()
start, end = service.index("@MainActor"), service.index("\n#else\n@MainActor")
service = "import Combine\nimport Foundation\n" + service[start:end]
stubs = r'''
import Foundation
extension String { var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) } }
let SPTAppRemoteAccessTokenKey = "access_token", SPTAppRemoteErrorDescriptionKey = "error_description"
typealias SPTAppRemoteCallback = (Any?, Error?) -> Void
protocol SPTAppRemoteDelegate: AnyObject {}
protocol SPTAppRemotePlayerStateDelegate: AnyObject {}
struct SPTAppRemoteTrack {
    struct Named { var name = "", uri = "" }
    var name = "", uri = "", artist = Named(), album = Named(), duration: UInt = 0
    var isAdvertisement = false, imageIdentifier = ""
}
struct SPTAppRemotePlayerState {
    var track = SPTAppRemoteTrack(), playbackPosition = 0, isPaused = false, playbackSpeed: Float = 1
    var contextTitle = "", contextURI = URL(string: "spotify:playlist:x")!
}
final class PlayerAPI {
    weak var delegate: SPTAppRemotePlayerStateDelegate?
    func getPlayerState(_ callback: SPTAppRemoteCallback) {}
    func resume(_ callback: SPTAppRemoteCallback) {}
    func pause(_ callback: SPTAppRemoteCallback) {}
    func seek(toPosition: Int, callback: SPTAppRemoteCallback) {}
    func skip(toNext callback: SPTAppRemoteCallback) {}
    func skip(toPrevious callback: SPTAppRemoteCallback) {}
    func subscribe(_ callback: SPTAppRemoteCallback) {}
}
final class SPTConfiguration {
    var playURI: String? = nil
    init(clientID: String, redirectURL: URL) {}
}
final class SPTAppRemote {
    enum LogLevel { case error }
    final class Parameters { var accessToken: String? }
    nonisolated(unsafe) static var last: SPTAppRemote!
    let connectionParameters = Parameters()
    weak var delegate: SPTAppRemoteDelegate?
    var playerAPI: PlayerAPI? = PlayerAPI()
    var calls: [String] = []
    init(configuration: SPTConfiguration, logLevel: LogLevel) { Self.last = self }
    func connect() { calls.append("connect \(connectionParameters.accessToken ?? "-")") }
    func disconnect() { calls.append("disconnect") }
    func authorizeAndPlayURI(_ uri: String, completionHandler: @escaping (Bool) -> Void) { calls.append("open Spotify") }
    func authorizationParameters(from url: URL) -> [String: String]? {
        guard url.scheme == SpotifyRedirectConfiguration.scheme else { return nil }
        let items = URLComponents(string: "?" + (url.fragment ?? ""))?.queryItems ?? []
        return Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
    }
}
final class UIApplication {
    static let shared = UIApplication()
    func canOpenURL(_ url: URL) -> Bool { true }
}
final class SecureStringStore {
    static let shared = SecureStringStore()
    var values: [String: String] = [:]
    func migratedString(forKey key: String, legacyDefaults: UserDefaults) -> String? { values[key] }
    @discardableResult func set(_ value: String?, forKey key: String) -> Bool { values[key] = value; return true }
    func remove(forKey key: String) { values[key] = nil }
}
struct TrackSnapshot {
    var positionMs: Int64 = 0
    init(title: String, artist: String, album: String, packageName: String, mediaId: String, durationMs: Int64, positionMs: Int64,
         playbackSpeed: Double, playing: Bool, artworkURL: URL?, albumURI: String, playbackContextURI: String) {}
    func withPlayback(positionMs: Int64, playing: Bool) -> TrackSnapshot { self }
}
struct SpotifyPlaybackSnapshot {
    var track: TrackSnapshot, progressMs: Int64, playing: Bool, fetchedAt: Date, deviceName: String, spotifyDJContext: Bool, spotifyContextKnown: Bool
    static func detectsSpotifyDJContext(title: String, uri: String) -> Bool { false }
}
'''
checks = r'''
import Foundation
@main @MainActor struct Regression {
    static var count = 0
    static let tokenKey = "spotify_app_remote_access_token"
    static func check(_ value: Bool, _ message: String) {
        count += 1
        if !value { print("FAIL \(message)"); exit(1) }
    }
    static func callback(_ fragment: String) -> URL { URL(string: "\(SpotifyRedirectConfiguration.uri)#\(fragment)")! }
    static func token() -> String? { SecureStringStore.shared.values[tokenKey] }
    static func service(token: String?) -> SpotifyAppRemotePlaybackService {
        SecureStringStore.shared.values[tokenKey] = token
        UserDefaults.standard.set(SpotifyRedirectConfiguration.uri, forKey: "spotify_app_remote_redirect_uri")
        return SpotifyAppRemotePlaybackService()
    }
    static func main() {
        let key = "spotify_app_remote_client_id"
        defer { for name in [key, "spotify_app_remote_redirect_uri"] { UserDefaults.standard.removeObject(forKey: name) } }
        UserDefaults.standard.removeObject(forKey: key)
        var fallbacks = 0

        // Connected with a stored token: another app or a web page opens the callback address.
        var remote = service(token: "own")
        remote.start(clientId: "client") { fallbacks += 1 }
        var sdk = SPTAppRemote.last!
        remote.appRemoteDidEstablishConnection(sdk)
        check(remote.connected && sdk.calls == ["connect own"], "Connects with the stored token")
        check(!remote.handleOpenURL(callback("access_token=foreign")), "An unrequested callback is not handled")
        check(token() == "own" && sdk.calls == ["connect own"], "An unrequested callback leaves the stored token and the connection alone")
        check(remote.connected && !remote.connecting, "An unrequested callback leaves the state alone")
        check(!remote.handleOpenURL(callback("error_description=denied")) && fallbacks == 0, "An unrequested error starts no fallback")

        // First sign-in.
        remote = service(token: nil)
        remote.start(clientId: "client") { fallbacks += 1 }
        sdk = SPTAppRemote.last!
        check(sdk.calls == ["open Spotify"] && remote.connecting, "Without a token Spotify is asked")
        remote.suspend()
        check(remote.connecting && sdk.calls == ["open Spotify"], "Going to the background for the sign-in keeps it")
        check(remote.handleOpenURL(callback("access_token=new")) && token() == "new", "The answer is stored")
        check(sdk.calls == ["open Spotify", "connect new"], "The answer connects")
        check(!remote.handleOpenURL(callback("access_token=foreign")) && token() == "new", "Only one answer is accepted")

        // The stored token no longer works.
        remote = service(token: "old")
        remote.start(clientId: "client") { fallbacks += 1 }
        sdk = SPTAppRemote.last!
        remote.start(clientId: "client") { fallbacks += 1 }
        check(sdk.calls == ["connect old"], "A connection in progress is not started twice")
        remote.appRemote(sdk, didFailConnectionAttemptWithError: nil)
        check(token() == nil && sdk.calls == ["connect old", "open Spotify"], "A rejected token asks Spotify again")

        // The user comes back from Spotify without answering and connects again.
        remote.start(clientId: "client") { fallbacks += 1 }
        check(sdk.calls == ["connect old", "open Spotify", "open Spotify"], "An unanswered sign-in can be started again")
        check(remote.handleOpenURL(callback("access_token=new")) && token() == "new", "The second sign-in is accepted")
        remote.appRemoteDidEstablishConnection(sdk)
        check(remote.connected && !remote.connecting, "The second sign-in connects")

        // Spotify reports that the user declined.
        remote = service(token: nil)
        remote.start(clientId: "client") { fallbacks += 1 }
        check(fallbacks == 0 && remote.handleOpenURL(callback("error_description=denied")), "A declined sign-in is handled")
        check(fallbacks == 1 && !remote.connecting, "A declined sign-in falls back once")

        // Live lyrics are stopped while Spotify is still open.
        remote = service(token: nil)
        remote.start(clientId: "client") { fallbacks += 1 }
        remote.stop()
        check(!remote.handleOpenURL(callback("access_token=late")) && token() == nil, "An answer after stopping is ignored")
        print("Spotify App Remote regression: \(count) checks passed")
    }
}
'''
with tempfile.TemporaryDirectory(prefix="ivlyrics-app-remote-") as directory:
    directory = Path(directory)
    for name, source in [("Service", service), ("Stubs", stubs), ("Regression", checks)]:
        (directory / f"{name}.swift").write_text(source)
    executable = directory / "regression"
    subprocess.run(["swiftc", *(str(directory / f"{name}.swift") for name in ["Service", "Stubs", "Regression"]),
                    str(SRC / "SpotifyRedirectConfiguration.swift"), "-o", str(executable)], check=True)
    subprocess.run([str(executable)], check=True)
