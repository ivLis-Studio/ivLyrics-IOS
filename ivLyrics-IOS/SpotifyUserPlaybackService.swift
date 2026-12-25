import AuthenticationServices
import Combine
import CryptoKit
import Foundation
import Security

#if os(iOS)
import UIKit
#endif

enum SpotifyQueueResponseParser {
    enum ParseResult: Equatable {
        case track(TrackSnapshot)
        case emptyQueue
        case unsupportedItem
        case malformedResponse
    }

    private struct QueueResponse: Decodable { var queue: [LossyQueueItem] }

    private struct LossyQueueItem: Decodable {
        var item: QueueItem?

        init(from decoder: Decoder) throws {
            item = try? QueueItem(from: decoder)
        }
    }

    private struct QueueItem: Decodable {
        var type: String
        var id: String?
        var name: String?
        var artists: [Artist]?
        var album: Album?
        var durationMs: Int64?
        var externalIds: ExternalIDs?

        enum CodingKeys: String, CodingKey {
            case type, id, name, artists, album
            case durationMs = "duration_ms"
            case externalIds = "external_ids"
        }
    }

    private struct Artist: Decodable { var name: String }
    private struct Album: Decodable { var name: String?; var images: [Image]?; var uri: String? }
    private struct Image: Decodable { var url: String; var width: Int? }
    private struct ExternalIDs: Decodable { var isrc: String? }

    static func parse(_ data: Data, excludingSourceKey: String = "") -> ParseResult {
        guard let response = try? JSONDecoder().decode(QueueResponse.self, from: data) else {
            return .malformedResponse
        }
        guard !response.queue.isEmpty else { return .emptyQueue }
        var sawMalformedItem = false
        for decoded in response.queue {
            guard let item = decoded.item else {
                sawMalformedItem = true
                continue
            }
            guard item.type.caseInsensitiveCompare("track") == .orderedSame else { continue }
            guard let track = track(from: item) else {
                sawMalformedItem = true
                continue
            }
            guard !track.isSpotifyDjSegment,
                  excludingSourceKey.isEmpty || track.stableKey != excludingSourceKey else {
                continue
            }
            return .track(track)
        }
        return sawMalformedItem ? .malformedResponse : .unsupportedItem
    }

    private static func track(from item: QueueItem) -> TrackSnapshot? {
        let artists = (item.artists ?? [])
            .map(\.name)
            .map(\.trimmed)
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
        let artworkURL = (item.album?.images ?? [])
            .sorted { ($0.width ?? 0) > ($1.width ?? 0) }
            .compactMap { URL(string: $0.url) }
            .first
        let track = TrackSnapshot(
            title: item.name ?? "",
            artist: artists,
            album: item.album?.name ?? "",
            packageName: "spotify.web-api",
            mediaId: item.id ?? "",
            isrc: item.externalIds?.isrc ?? "",
            durationMs: item.durationMs ?? 0,
            positionMs: 0,
            playing: false,
            artworkURL: artworkURL,
            albumURI: item.album?.uri ?? ""
        )
        return track.hasUsableMetadata ? track : nil
    }

    static func nextTrack(from data: Data, excludingSourceKey: String = "") -> TrackSnapshot? {
        guard case .track(let track) = parse(data, excludingSourceKey: excludingSourceKey) else { return nil }
        return track
    }
}

enum SpotifyQueueHTTPResponsePolicy {
    enum Action: Equatable {
        case parseBody
        case noContent
        case invalidateAccessToken
        case disableForAuthorization
        case ignore
    }

    static func action(for statusCode: Int) -> Action {
        switch statusCode {
        case 204: return .noContent
        case 401: return .invalidateAccessToken
        case 403: return .disableForAuthorization
        case 200..<300: return .parseBody
        default: return .ignore
        }
    }
}

enum SpotifyQueueLookupResult {
    case track(TrackSnapshot)
    case retry(afterSeconds: TimeInterval)
    case unavailable
}

enum SpotifyStoredAuthorizationValidationResult: Equatable {
    case reusable
    case requiresInteractiveAuthorization
    case temporarilyUnavailable
}

enum SpotifyStoredAuthorizationRefreshFailurePolicy {
    enum Action: Equatable {
        case discardAndReauthorize
        case preserveAndRetryLater
    }

    static func action(statusCode: Int?, message: String) -> Action {
        guard statusCode == 400,
              message.range(of: "invalid_grant", options: .caseInsensitive) != nil else {
            return .preserveAndRetryLater
        }
        return .discardAndReauthorize
    }
}

enum SpotifyStoredAccessTokenValidationPolicy {
    enum Action: Equatable {
        case reusable
        case refreshRequired
        case temporarilyUnavailable
    }

    static func action(statusCode: Int) -> Action {
        switch statusCode {
        case 200..<300: return .reusable
        case 401: return .refreshRequired
        default: return .temporarilyUnavailable
        }
    }
}

@MainActor
final class SpotifyUserPlaybackService: NSObject, ObservableObject, ASWebAuthenticationPresentationContextProviding {
    private let authorizeEndpoint = "https://accounts.spotify.com/authorize"
    private let tokenEndpoint = "https://accounts.spotify.com/api/token"
    private let playbackStateEndpoint = "https://api.spotify.com/v1/me/player"
    private let currentlyPlayingEndpoint = "https://api.spotify.com/v1/me/player/currently-playing"
    private let queueEndpoint = "https://api.spotify.com/v1/me/player/queue"
    private let redirectURI = SpotifyRedirectConfiguration.uri
    private let callbackScheme = SpotifyRedirectConfiguration.scheme
    private let scopes = [
        "user-read-currently-playing",
        "user-read-playback-state",
        "user-modify-playback-state"
    ]
    private let defaults = UserDefaults.standard
    private let clientIdKey = "spotify_user_client_id"
    private let redirectURIKey = "spotify_user_redirect_uri"

    @Published private(set) var connected = false
    @Published private(set) var authorizing = false
    @Published private(set) var lastError = ""
    var onDiagnostic: ((String) -> Void)?
    var onAuthorizationRecoveryNeeded: (() -> Void)?
    /// UI language for the errors this service reports; AppViewModel points it at the settings.
    var uiLanguage: () -> String = { "en" }
    var hasStoredAuthorization: Bool {
        validAccessToken() != nil || !refreshToken.isEmpty
    }
    private var authenticationPresentationAnchor: ASPresentationAnchor?
    private var authenticationSession: ASWebAuthenticationSession?
    private var finishAuthenticationSession: ((Result<URL, Error>) -> Void)?
    private var authorizationTask: Task<Void, Error>?
    private var authorizationClientId = ""
    private var queueUnavailableForAuthorization = false
    private var playbackRetryPolicy = SpotifyPlaybackRetryPolicy()
    /// The renewal in progress. The stored tokens it replaces are shared by every window, so this is as well.
    private static var tokenRefresh: (refreshToken: String, task: Task<Void, Error>)?

    var playbackPollingDelay: TimeInterval {
        max(3, playbackRetryPolicy.remainingDelay(now: ProcessInfo.processInfo.systemUptime))
    }

    func requestImmediatePlaybackRefresh() {
        playbackRetryPolicy.requestImmediateRefresh()
    }

    override init() {
        super.init()
#if DEBUG
        if DebugSettingsUIHarness.enabled { return }
#endif
        if defaults.string(forKey: redirectURIKey) != redirectURI {
            clearTokens()
            defaults.set(redirectURI, forKey: redirectURIKey)
        }
        connected = !refreshToken.isEmpty || validAccessToken() != nil
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        #if os(iOS)
        guard let anchor = authenticationPresentationAnchor ?? Self.activePresentationAnchor() else {
            preconditionFailure("Spotify OAuth requires an active presentation anchor.")
        }
        return anchor
        #else
        return ASPresentationAnchor()
        #endif
    }

    func authorize(clientId: String) async throws {
        let safeClientId = clientId.trimmed
        guard !safeClientId.isEmpty else {
            throw failure("ivLyrics.SpotifyOAuth", code: -1, "toast.spotify_client_id_missing")
        }
        if connected {
            return
        }
        if let authorizationTask {
            guard authorizationClientId == safeClientId else {
                throw failure("ivLyrics.SpotifyOAuth", code: -8, "error.spotify_oauth_in_progress")
            }
            try await authorizationTask.value
            return
        }

        authorizationClientId = safeClientId
        authorizing = true
        let task = Task { @MainActor [weak self] in
            guard let self else { throw CancellationError() }
            try await self.performAuthorization(clientId: safeClientId)
        }
        authorizationTask = task
        defer {
            authorizationTask = nil
            authorizationClientId = ""
            authorizing = false
        }
        try await task.value
    }

    private func performAuthorization(clientId safeClientId: String) async throws {
        try Task.checkCancellation()
        prepare(clientId: safeClientId)
        let verifier = Self.randomVerifier()
        let challenge = Self.codeChallenge(verifier)
        let state = Self.randomVerifier(length: 32)
        var components = URLComponents(string: authorizeEndpoint)!
        components.queryItems = [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: safeClientId),
            URLQueryItem(name: "scope", value: scopes.joined(separator: " ")),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "show_dialog", value: "false")
        ]
        guard let url = components.url else {
            throw failure("ivLyrics.SpotifyOAuth", code: -2, "error.spotify_web_api_authorization_failed")
        }
        let callback = try await runAuthenticationSession(url: url)
        let returned = URLComponents(url: callback, resolvingAgainstBaseURL: false)
        let returnedState = returned?.queryItems?.first(where: { $0.name == "state" })?.value ?? ""
        guard returnedState == state else {
            diagnostic("spotify OAuth: state mismatch")
            throw failure("ivLyrics.SpotifyOAuth", code: -3, "error.spotify_web_api_authorization_failed")
        }
        if let error = returned?.queryItems?.first(where: { $0.name == "error" })?.value, !error.isEmpty {
            diagnostic("spotify OAuth error: \(error)")
            throw failure("ivLyrics.SpotifyOAuth", code: -4, "error.spotify_web_api_authorization_failed")
        }
        guard let code = returned?.queryItems?.first(where: { $0.name == "code" })?.value, !code.isEmpty else {
            throw failure("ivLyrics.SpotifyOAuth", code: -5, "error.spotify_web_api_authorization_failed")
        }
        try await exchangeAuthorizationCode(code, verifier: verifier, clientId: safeClientId)
        defaults.set(safeClientId, forKey: clientIdKey)
        lastError = ""
        connected = true
        queueUnavailableForAuthorization = false
    }

    func disconnect() {
        playbackRetryPolicy = SpotifyPlaybackRetryPolicy()
        cancelPendingAuthorization()
        clearTokens()
        defaults.removeObject(forKey: clientIdKey)
        connected = false
        queueUnavailableForAuthorization = false
    }

    func cancelPendingAuthorization() {
        authorizationTask?.cancel()
        authenticationSession?.cancel()
        // The system does not always answer for a session the app itself cancels, and later sign-ins wait for it.
        finishAuthenticationSession?(.failure(ASWebAuthenticationSessionError(.canceledLogin)))
    }

    func prepare(clientId: String) {
        let safeClientId = clientId.trimmed
        guard !safeClientId.isEmpty else { return }
        let storedClientId = defaults.string(forKey: clientIdKey)?.trimmed ?? ""
        if storedClientId.isEmpty {
            defaults.set(safeClientId, forKey: clientIdKey)
            return
        }
        guard storedClientId != safeClientId else { return }
        clearTokens()
        defaults.set(safeClientId, forKey: clientIdKey)
        connected = false
        queueUnavailableForAuthorization = false
    }

    private func clearTokens() {
        SecureStringStore.shared.remove(forKey: "spotify_user_access_token")
        SecureStringStore.shared.remove(forKey: "spotify_user_refresh_token")
        defaults.removeObject(forKey: "spotify_user_access_token")
        defaults.removeObject(forKey: "spotify_user_refresh_token")
        defaults.removeObject(forKey: "spotify_user_expires_at_ms")
        defaults.removeObject(forKey: "spotify_user_scope")
    }

    func currentPlayback(clientId: String) async throws -> SpotifyPlaybackSnapshot? {
        prepare(clientId: clientId)
        guard playbackRetryPolicy.remainingDelay(now: ProcessInfo.processInfo.systemUptime) <= 0 else {
            throw SpotifyPlaybackPollDeferred()
        }
        do {
            guard let token = try await accessToken(clientId: clientId) else { return nil }
            let primary = try await requestPlaybackSnapshot(endpoint: playbackStateEndpoint, token: token)
            let playback: SpotifyPlaybackSnapshot?
            if let primary {
                playback = primary
            } else {
                playback = try await requestPlaybackSnapshot(endpoint: currentlyPlayingEndpoint, token: token)
            }
            playbackRetryPolicy.receivedPlayback(hasTrack: playback != nil, now: ProcessInfo.processInfo.systemUptime)
            return playback
        } catch {
            if !Self.isCancellation(error) {
                playbackRetryPolicy.receivedFailure(
                    now: ProcessInfo.processInfo.systemUptime,
                    retryAfter: (error as? SpotifyPlaybackRateLimitError)?.retryAfterSeconds
                )
            }
            throw error
        }
    }

    func metadataAccessToken(clientId: String) async throws -> String? {
        prepare(clientId: clientId)
        return try await accessToken(clientId: clientId)
    }

    func nextQueuedTrack(clientId: String, excludingSourceKey: String = "") async -> SpotifyQueueLookupResult {
        guard !queueUnavailableForAuthorization else { return .unavailable }
        prepare(clientId: clientId)
        let token: String
        do {
            guard let resolvedToken = try await accessToken(clientId: clientId), !resolvedToken.isEmpty else {
                diagnostic("spotify queue prefetch stopped: Web API authorization unavailable")
                return .unavailable
            }
            token = resolvedToken
        } catch {
            guard !Self.isCancellation(error) else { return .unavailable }
            diagnostic("spotify queue prefetch stopped: access token refresh failed")
            return .retry(afterSeconds: 30)
        }
        var request = URLRequest(url: URL(string: queueEndpoint)!)
        request.timeoutInterval = 10
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.keepOutOfURLCache()
        let data: Data
        let http: HTTPURLResponse
        do {
            let response = try await URLSession.shared.data(for: request)
            data = response.0
            guard let resolvedHTTP = response.1 as? HTTPURLResponse else {
                diagnostic("spotify queue prefetch stopped: invalid HTTP response")
                return .retry(afterSeconds: 30)
            }
            http = resolvedHTTP
        } catch {
            guard !Self.isCancellation(error) else { return .unavailable }
            diagnostic("spotify queue prefetch stopped: queue network request failed")
            return .retry(afterSeconds: 15)
        }
        switch SpotifyQueueHTTPResponsePolicy.action(for: http.statusCode) {
        case .parseBody:
            queueUnavailableForAuthorization = false
            switch SpotifyQueueResponseParser.parse(data, excludingSourceKey: excludingSourceKey) {
            case .track(let track):
                return .track(track)
            case .emptyQueue:
                diagnostic("spotify queue prefetch waiting: queue is empty")
                return .retry(afterSeconds: 15)
            case .unsupportedItem:
                diagnostic("spotify queue prefetch waiting: queue has no distinct usable track")
                return .retry(afterSeconds: 20)
            case .malformedResponse:
                diagnostic("spotify queue prefetch waiting: queue response parsing failed")
                return .retry(afterSeconds: 30)
            }
        case .invalidateAccessToken:
            invalidateAccessToken()
            connected = false
            onAuthorizationRecoveryNeeded?()
            diagnostic("spotify queue prefetch stopped: queue authorization expired (HTTP 401)")
            return .unavailable
        case .disableForAuthorization:
            queueUnavailableForAuthorization = true
            diagnostic("spotify queue prefetch stopped: queue access forbidden for this authorization (HTTP 403)")
            return .unavailable
        case .noContent:
            diagnostic("spotify queue prefetch waiting: queue unavailable (HTTP 204)")
            return .retry(afterSeconds: 15)
        case .ignore:
            if http.statusCode == 429 {
                let retryAfter = Self.retryAfterSeconds(http) ?? 30
                diagnostic("spotify queue prefetch waiting: queue rate limited (HTTP 429), retrying in \(Int(retryAfter))s")
                return .retry(afterSeconds: retryAfter)
            } else {
                diagnostic("spotify queue prefetch waiting: queue request failed (HTTP \(http.statusCode))")
                return .retry(afterSeconds: 30)
            }
        }
    }

    private static func retryAfterSeconds(_ response: HTTPURLResponse) -> TimeInterval? {
        guard let raw = response.value(forHTTPHeaderField: "Retry-After")?.trimmed,
              let seconds = TimeInterval(raw),
              seconds.isFinite else {
            return nil
        }
        return min(300, max(1, seconds))
    }

    func validateStoredAuthorization(clientId: String) async -> SpotifyStoredAuthorizationValidationResult {
        prepare(clientId: clientId)
        if let token = validAccessToken() {
            do {
                switch try await validateStoredAccessToken(token) {
                case .reusable:
                    connected = true
                    queueUnavailableForAuthorization = false
                    return .reusable
                case .refreshRequired:
                    invalidateAccessToken()
                case .temporarilyUnavailable:
                    connected = false
                    diagnostic("spotify queue auth: access token validation temporarily unavailable")
                    return .temporarilyUnavailable
                }
            } catch {
                guard !Self.isCancellation(error) else { return .temporarilyUnavailable }
                connected = false
                diagnostic("spotify queue auth: access token validation temporarily unavailable")
                return .temporarilyUnavailable
            }
        }
        connected = false
        guard !refreshToken.isEmpty else {
            return .requiresInteractiveAuthorization
        }
        do {
            try await refreshAccessToken(clientId: clientId.trimmed)
            guard validAccessToken() != nil else {
                diagnostic("spotify queue auth: stored authorization returned no access token")
                return .temporarilyUnavailable
            }
            connected = true
            queueUnavailableForAuthorization = false
            return .reusable
        } catch {
            guard !Self.isCancellation(error) else { return .temporarilyUnavailable }
            let statusError = error as? HTTPStatusError
            switch SpotifyStoredAuthorizationRefreshFailurePolicy.action(
                statusCode: statusError?.statusCode,
                message: statusError?.message ?? ""
            ) {
            case .discardAndReauthorize:
                clearTokens()
                connected = false
                queueUnavailableForAuthorization = false
                diagnostic("spotify queue auth: stored authorization expired; user authorization required")
                return .requiresInteractiveAuthorization
            case .preserveAndRetryLater:
                diagnostic("spotify queue auth: stored authorization validation temporarily unavailable")
                return .temporarilyUnavailable
            }
        }
    }

    private func validateStoredAccessToken(_ token: String) async throws -> SpotifyStoredAccessTokenValidationPolicy.Action {
        var request = URLRequest(url: URL(string: playbackStateEndpoint)!)
        request.timeoutInterval = 10
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.keepOutOfURLCache()
        let (_, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            return .temporarilyUnavailable
        }
        return SpotifyStoredAccessTokenValidationPolicy.action(statusCode: http.statusCode)
    }

    private func requestPlaybackSnapshot(endpoint: String, token: String) async throws -> SpotifyPlaybackSnapshot? {
        var components = URLComponents(string: endpoint)!
        components.queryItems = [URLQueryItem(name: "additional_types", value: "track")]
        var request = URLRequest(url: components.url!)
        request.timeoutInterval = 10
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.keepOutOfURLCache()
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { return nil }
        if http.statusCode == 204 { return nil }
        if http.statusCode == 429 {
            throw SpotifyPlaybackRateLimitError(retryAfterSeconds:
                SpotifyPlaybackRetryPolicy.retryAfterSeconds(http.value(forHTTPHeaderField: "Retry-After")) ?? 30)
        }
        if http.statusCode == 401 {
            invalidateAccessToken()
            throw HTTPStatusError(statusCode: http.statusCode, message: String(data: data, encoding: .utf8) ?? "")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw HTTPStatusError(statusCode: http.statusCode, message: String(data: data, encoding: .utf8) ?? "")
        }
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let item = root["item"] as? [String: Any],
              (item["type"] as? String ?? "track") == "track",
              let track = parseTrack(item: item, root: root) else {
            return nil
        }
        let progress = int64Value(root["progress_ms"])
        let playing = boolValue(root["is_playing"])
        let device = (root["device"] as? [String: Any])?["name"] as? String ?? ""
        let context = root["context"] as? [String: Any]
        let contextURI = context?["uri"] as? String ?? ""
        return SpotifyPlaybackSnapshot(
            track: track.withPlayback(positionMs: progress, playing: playing),
            progressMs: progress,
            playing: playing,
            fetchedAt: Date(),
            deviceName: device,
            spotifyDJContext: SpotifyPlaybackSnapshot.detectsSpotifyDJContext(
                title: "",
                uri: contextURI
            ),
            spotifyContextKnown: root["context"] is NSNull || context != nil
        )
    }

    func setPlayback(playing: Bool, clientId: String) async throws {
        try await playerCommand(method: "PUT", path: playing ? "play" : "pause", clientId: clientId)
    }

    func seek(positionMs: Int64, clientId: String) async throws {
        try await playerCommand(method: "PUT", path: "seek", params: ["position_ms": String(max(0, positionMs))], clientId: clientId)
    }

    func skipToNext(clientId: String) async throws {
        try await playerCommand(method: "POST", path: "next", clientId: clientId)
    }

    func skipToPrevious(clientId: String) async throws {
        try await playerCommand(method: "POST", path: "previous", clientId: clientId)
    }

    private func accessToken(clientId: String) async throws -> String? {
        if let token = validAccessToken() {
            return token
        }
        guard !refreshToken.isEmpty else {
            connected = false
            return nil
        }
        do {
            try await refreshAccessToken(clientId: clientId.trimmed)
        } catch {
            guard !Self.isCancellation(error) else { throw error }
            let statusError = error as? HTTPStatusError
            if SpotifyStoredAuthorizationRefreshFailurePolicy.action(
                statusCode: statusError?.statusCode,
                message: statusError?.message ?? ""
            ) == .discardAndReauthorize {
                clearTokens()
                connected = false
                queueUnavailableForAuthorization = false
                onAuthorizationRecoveryNeeded?()
                diagnostic("spotify Web API: stored authorization expired; user authorization required")
            }
            throw error
        }
        return validAccessToken()
    }

    private func playerCommand(method: String, path: String, params: [String: String] = [:], clientId: String) async throws {
        prepare(clientId: clientId)
        guard let token = try await accessToken(clientId: clientId) else {
            throw failure("ivLyrics.SpotifyPlayer", code: -1, "error.spotify_web_api_login_required")
        }
        var components = URLComponents(string: "https://api.spotify.com/v1/me/player/\(path)")!
        if !params.isEmpty {
            components.queryItems = params.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        var request = URLRequest(url: components.url!)
        request.httpMethod = method
        request.timeoutInterval = 10
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.keepOutOfURLCache()
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { return }
        guard (200..<300).contains(http.statusCode) else {
            throw HTTPStatusError(statusCode: http.statusCode, message: String(data: data, encoding: .utf8) ?? "")
        }
    }

    private func validAccessToken() -> String? {
        let token = SecureStringStore.shared.migratedString(
            forKey: "spotify_user_access_token",
            legacyDefaults: defaults
        ) ?? ""
        let expiresAt = Int64(defaults.double(forKey: "spotify_user_expires_at_ms"))
        guard !token.isEmpty, expiresAt > Int64(Date().timeIntervalSince1970 * 1000) + 30_000 else {
            return nil
        }
        return token
    }

    private func invalidateAccessToken() {
        SecureStringStore.shared.remove(forKey: "spotify_user_access_token")
        defaults.removeObject(forKey: "spotify_user_access_token")
        defaults.removeObject(forKey: "spotify_user_expires_at_ms")
    }

    private func diagnostic(_ message: String) {
        onDiagnostic?(message)
    }

    /// An error whose message is in the app's UI language; domain and code stay for the log.
    private func failure(_ domain: String, code: Int, _ key: String) -> NSError {
        NSError(domain: domain, code: code, userInfo: [NSLocalizedDescriptionKey: AppI18n.t(uiLanguage(), key)])
    }

    private static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        return (error as? URLError)?.code == .cancelled
    }

    private var refreshToken: String {
        SecureStringStore.shared.migratedString(
            forKey: "spotify_user_refresh_token",
            legacyDefaults: defaults
        ) ?? ""
    }

    private func runAuthenticationSession(url: URL) async throws -> URL {
        guard authenticationSession == nil else {
            throw failure("ivLyrics.SpotifyOAuth", code: -9, "error.spotify_oauth_in_progress")
        }
        #if os(iOS)
        guard let anchor = Self.activePresentationAnchor() else {
            throw failure("ivLyrics.SpotifyOAuth", code: -12, "error.spotify_oauth_no_window")
        }
        authenticationPresentationAnchor = anchor
        #endif
        let missingCallback = failure("ivLyrics.SpotifyOAuth", code: -6, "error.spotify_web_api_authorization_failed")
        let sessionNotStarted = failure("ivLyrics.SpotifyOAuth", code: -7, "error.spotify_oauth_session_failed")
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, Error>) in
            // A session that cannot start may report it through start() and through its handler. Only the first
            // result counts, and a late one must not touch the next sign-in.
            var pending: CheckedContinuation<URL, Error>? = continuation
            let finish = { (result: Result<URL, Error>) in
                guard let continuation = pending else { return }
                pending = nil
                self.authenticationSession = nil
                self.authenticationPresentationAnchor = nil
                self.finishAuthenticationSession = nil
                continuation.resume(with: result)
            }
            self.finishAuthenticationSession = finish
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: callbackScheme) { callbackURL, error in
                if let error {
                    finish(.failure(error))
                    return
                }
                guard let callbackURL else {
                    finish(.failure(missingCallback))
                    return
                }
                finish(.success(callbackURL))
            }
            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = false
            self.authenticationSession = session
            if !session.start() {
                finish(.failure(sessionNotStarted))
            }
        }
    }

    #if os(iOS)
    private static func activePresentationAnchor() -> ASPresentationAnchor? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        if let window = scenes.flatMap(\.windows).first(where: { $0.isKeyWindow }) {
            return window
        }
        if let scene = scenes.first {
            return ASPresentationAnchor(windowScene: scene)
        }
        return nil
    }
    #endif

    private func exchangeAuthorizationCode(_ code: String, verifier: String, clientId: String) async throws {
        let params = [
            "client_id": clientId,
            "grant_type": "authorization_code",
            "code": code,
            "redirect_uri": redirectURI,
            "code_verifier": verifier
        ]
        let object = try await postTokenRequest(params)
        saveTokenResponse(object)
    }

    private func refreshAccessToken(clientId: String) async throws {
        let refreshToken = refreshToken
        guard !clientId.isEmpty, !refreshToken.isEmpty else { return }
        // Spotify accepts a refresh token once and answers a second use with invalid_grant, which signs the user out.
        if let running = Self.tokenRefresh, running.refreshToken == refreshToken {
            return try await running.task.value
        }
        let params = [
            "client_id": clientId,
            "grant_type": "refresh_token",
            "refresh_token": refreshToken
        ]
        let task = Task {
            defer { if Self.tokenRefresh?.refreshToken == refreshToken { Self.tokenRefresh = nil } }
            let object = try await postTokenRequest(params)
            // Signed out, or signed in again, while Spotify was answering.
            guard self.refreshToken == refreshToken else { throw CancellationError() }
            saveTokenResponse(object, keepExistingRefreshToken: true)
        }
        Self.tokenRefresh = (refreshToken, task)
        try await task.value
    }

    private func postTokenRequest(_ params: [String: String]) async throws -> [String: Any] {
        var request = URLRequest(url: URL(string: tokenEndpoint)!)
        request.httpMethod = "POST"
        request.timeoutInterval = 12
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = IvLyricsUtilities.encodeParams(params).data(using: .utf8)
        request.keepOutOfURLCache()
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw failure("ivLyrics.SpotifyOAuth", code: -8, "error.spotify_web_api_authorization_failed")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw HTTPStatusError(statusCode: http.statusCode, message: String(data: data, encoding: .utf8) ?? "")
        }
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw failure("ivLyrics.SpotifyOAuth", code: -9, "error.spotify_web_api_authorization_failed")
        }
        return object
    }

    private func saveTokenResponse(_ object: [String: Any], keepExistingRefreshToken: Bool = false) {
        let access = stringValue(object["access_token"])
        if !access.isEmpty {
            if SecureStringStore.shared.set(access, forKey: "spotify_user_access_token") {
                defaults.removeObject(forKey: "spotify_user_access_token")
            }
        }
        let refresh = stringValue(object["refresh_token"])
        if !refresh.isEmpty {
            if SecureStringStore.shared.set(refresh, forKey: "spotify_user_refresh_token") {
                defaults.removeObject(forKey: "spotify_user_refresh_token")
            }
        } else if !keepExistingRefreshToken {
            SecureStringStore.shared.remove(forKey: "spotify_user_refresh_token")
            defaults.removeObject(forKey: "spotify_user_refresh_token")
        }
        let expires = max(60, int64Value(object["expires_in"], fallback: 3600))
        defaults.set(Double(Int64(Date().timeIntervalSince1970 * 1000) + expires * 1000), forKey: "spotify_user_expires_at_ms")
        defaults.set(stringValue(object["scope"]), forKey: "spotify_user_scope")
        connected = !access.isEmpty || !refresh.isEmpty
        queueUnavailableForAuthorization = false
    }

    private func parseTrack(item: [String: Any], root: [String: Any]) -> TrackSnapshot? {
        let id = stringValue(item["id"])
        let title = stringValue(item["name"])
        let artists = item["artists"] as? [[String: Any]] ?? []
        let artist = artists.map { stringValue($0["name"]) }.filter { !$0.isEmpty }.joined(separator: ", ")
        let albumObject = item["album"] as? [String: Any]
        let album = stringValue(albumObject?["name"])
        let durationMs = int64Value(item["duration_ms"])
        let externalIds = item["external_ids"] as? [String: Any]
        let isrc = TrackSnapshot.normalizeIsrc(stringValue(externalIds?["isrc"]))
        let image = bestArtworkURL(albumObject?["images"] as? [[String: Any]] ?? [])
        guard !title.isEmpty, !artist.isEmpty else { return nil }
        return TrackSnapshot(
            title: title,
            artist: artist,
            album: album,
            packageName: "spotify.web-api",
            mediaId: id,
            isrc: isrc,
            durationMs: durationMs,
            positionMs: int64Value(root["progress_ms"]),
            lastPositionUpdate: Date(),
            playbackSpeed: 1,
            playing: boolValue(root["is_playing"]),
            artworkURL: image,
            albumURI: stringValue(albumObject?["uri"]),
            playbackContextURI: stringValue((root["context"] as? [String: Any])?["uri"])
        )
    }

    private func bestArtworkURL(_ images: [[String: Any]]) -> URL? {
        let sorted = images.sorted { intValue($0["width"]) > intValue($1["width"]) }
        return sorted.compactMap { URL(string: stringValue($0["url"])) }.first
    }

    private static func randomVerifier(length: Int = 64) -> String {
        let alphabet = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        var bytes = [UInt8](repeating: 0, count: length)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return String(bytes.map { alphabet[Int($0) % alphabet.count] })
    }

    private static func codeChallenge(_ verifier: String) -> String {
        let digest = SHA256.hash(data: Data(verifier.utf8))
        return Data(digest).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private func stringValue(_ value: Any?, fallback: String = "") -> String {
        guard let value = value as? String else {
            if let value { return String(describing: value).trimmed }
            return fallback
        }
        let trimmed = value.trimmed
        return trimmed.isEmpty ? fallback : trimmed
    }

    private func int64Value(_ value: Any?, fallback: Int64 = 0) -> Int64 {
        if let value = value as? Int64 { return value }
        if let value = value as? Int { return Int64(value) }
        if let value = value as? NSNumber { return value.int64Value }
        if let value = value as? String, let parsed = Int64(value.trimmed) { return parsed }
        return fallback
    }

    private func intValue(_ value: Any?) -> Int {
        if let value = value as? Int { return value }
        if let value = value as? NSNumber { return value.intValue }
        if let value = value as? String, let parsed = Int(value.trimmed) { return parsed }
        return 0
    }

    private func boolValue(_ value: Any?, fallback: Bool = false) -> Bool {
        if let value = value as? Bool { return value }
        if let value = value as? NSNumber { return value.boolValue }
        if let value = value as? String { return value.caseInsensitiveCompare("true") == .orderedSame || value == "1" }
        return fallback
    }
}
