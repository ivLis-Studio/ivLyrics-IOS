#!/usr/bin/env python3
"""Run the production Spotify sign-in session with a stand-in for ASWebAuthenticationSession.

A session that cannot start may say so through start(), through its handler, or through both, and a handler
may answer twice. Each sign-in must end exactly once: a second result used to end the app.
A session the app itself cancels may stay silent, which used to keep every later sign-in from opening.
"""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
service = (ROOT / "ivLyrics-IOS/SpotifyUserPlaybackService.swift").read_text()


def declaration(source, prefix):
    start = source.index(prefix)
    end = source.index("{", start) + 1
    depth = 1
    while depth:
        depth += (source[end] == "{") - (source[end] == "}")
        end += 1
    return source[start:end].replace("private ", "", 1)


code = r'''
import AppKit
import AuthenticationServices

protocol ASWebAuthenticationPresentationContextProviding: AnyObject {}
final class ASWebAuthenticationSession: NSObject {
    enum Answer { case none, beforeReturning }
    nonisolated(unsafe) static var opened: [ASWebAuthenticationSession] = [], starts = true, answer = Answer.none
    nonisolated(unsafe) static var reportsCancelling = true
    static let invalidWindow = ASWebAuthenticationSessionError(.presentationContextInvalid)
    weak var presentationContextProvider: ASWebAuthenticationPresentationContextProviding?
    var prefersEphemeralWebBrowserSession = true, cancelled = false
    let handler: (URL?, Error?) -> Void
    init(url: URL, callbackURLScheme: String?, completionHandler: @escaping (URL?, Error?) -> Void) {
        handler = completionHandler
        super.init()
        Self.opened.append(self)
    }
    func start() -> Bool {
        if Self.answer == .beforeReturning { handler(nil, Self.invalidWindow) }
        return Self.starts
    }
    func cancel() {
        cancelled = true
        if Self.reportsCancelling { handler(nil, ASWebAuthenticationSessionError(.canceledLogin)) }
    }
}
@MainActor final class Service: ASWebAuthenticationPresentationContextProviding {
    let callbackScheme = "ivlyrics"
    var authenticationPresentationAnchor: ASPresentationAnchor?
    var authenticationSession: ASWebAuthenticationSession?
    var finishAuthenticationSession: ((Result<URL, Error>) -> Void)?
    var authorizationTask: Task<Void, Error>?
    func failure(_ domain: String, code: Int, _ key: String) -> NSError { NSError(domain: domain, code: code) }
// PRODUCTION
}
@main @MainActor struct Regression {
    static var count = 0
    static func check(_ value: Bool, _ message: String) {
        count += 1
        if !value { print("FAIL \(message)"); exit(1) }
    }
    static let page = URL(string: "https://accounts.spotify.com/authorize")!, answer = URL(string: "ivlyrics://callback?code=1")!
    static func result(_ service: Service) async -> Result<URL, Error> {
        do { return .success(try await service.runAuthenticationSession(url: page)) } catch { return .failure(error) }
    }
    static func code(_ result: Result<URL, Error>) -> Int {
        if case .failure(let error) = result { return (error as NSError).code }
        return 0
    }
    static func main() async {
        typealias Session = ASWebAuthenticationSession
        let service = Service(), invalid = (Session.invalidWindow as NSError).code

        Session.starts = false
        check(code(await result(service)) == -7 && service.authenticationSession == nil, "start() alone reports a session that cannot start")

        // The app is only just returning to the foreground: there is no usable window, and both ways report it.
        Session.answer = .beforeReturning
        check(code(await result(service)) == invalid && service.authenticationSession == nil, "The handler answers before start() returns")
        Session.answer = .none
        check(code(await result(service)) == -7, "start() returns before the handler answers")
        let refused = Session.opened.last!

        // The user tries again. The refused session answers only now, while the new one is on screen.
        Session.starts = true
        let second = Task { await result(service) }
        while Session.opened.last === refused { await Task.yield() }
        let current = Session.opened.last!
        refused.handler(nil, Session.invalidWindow)
        check(service.authenticationSession === current, "A late answer leaves the next sign-in alone")
        service.cancelPendingAuthorization()
        check(current.cancelled, "The next sign-in can still be cancelled")
        check(code(await second.value) == ASWebAuthenticationSessionError.canceledLogin.rawValue, "A cancelled sign-in ends")

        let third = Task { await result(service) }
        while Session.opened.last === current { await Task.yield() }
        let last = Session.opened.last!
        last.handler(answer, nil)
        last.handler(nil, Session.invalidWindow)
        check((try? await third.value.get()) == answer && service.authenticationSession == nil, "A finished sign-in keeps its first answer")

        Session.reportsCancelling = false
        let silent = Task { await result(service) }
        while Session.opened.last === last { await Task.yield() }
        service.cancelPendingAuthorization()
        check(code(await silent.value) == ASWebAuthenticationSessionError.canceledLogin.rawValue, "A cancelled sign-in ends without an answer from the system")
        check(service.authenticationSession == nil && service.finishAuthenticationSession == nil, "A cancelled sign-in makes room for the next one")
        let cancelled = Session.opened.last!, next = Task { await result(service) }
        while Session.opened.last === cancelled { await Task.yield() }
        cancelled.handler(nil, Session.invalidWindow)
        Session.opened.last!.handler(answer, nil)
        check((try? await next.value.get()) == answer, "The next sign-in opens and finishes")
        print("Spotify sign-in regression: \(count) checks passed")
    }
}
'''
code = code.replace("// PRODUCTION", "\n".join(declaration(service, prefix) for prefix in [
    "private func runAuthenticationSession(", "func cancelPendingAuthorization("]))
with tempfile.TemporaryDirectory(prefix="ivlyrics-sign-in-") as directory:
    source, executable = Path(directory) / "Regression.swift", Path(directory) / "regression"
    source.write_text(code)
    subprocess.run(["swiftc", "-parse-as-library", str(source), "-o", str(executable)], check=True)
    subprocess.run([str(executable)], check=True, timeout=60)
