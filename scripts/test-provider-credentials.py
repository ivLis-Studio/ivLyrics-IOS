#!/usr/bin/env python3
"""Send production AI requests to a local HTTP server and check where the API keys go.

Compiles the HTTP helpers of AiLyricsRepository.swift and the model list request in a Foundation fixture.
127.0.0.1 and localhost are the same server under two host names, so a redirect between them leaves the host.
"""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import subprocess
import tempfile
import threading

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "ivLyrics-IOS"
repository = (SRC / "AiLyricsRepository.swift").read_text()
utilities = (SRC / "Utilities.swift").read_text()


def section(source, start, end):
    first = source.index(start)
    return source[first:source.index(end, first + len(start))]


fixtures = r'''import Foundation
extension String { var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) } }
enum IvLyricsUtilities {
    static func compactBody(_ body: String) -> String { body }
}
// STATUS
actor AiLyricsRepository {
// PRODUCTION
}
'''
for marker, value in [
    ("STATUS", utilities[utilities.index("struct HTTPStatusError:"):]),
    ("PRODUCTION", "".join(section(repository, start, end) for start, end in [
        ("    private func postJson(", "    private func parseJsonObjectResponse("),
        ("    private func extractProviderErrorMessage(", "    private func parseStringArray("),
        ("    private func stringValue(", "    private func intValue("),
    ])),
]:
    fixtures = fixtures.replace("// " + marker, value.replace("private func", "func"))
checks = r'''
import Foundation
@main struct Regression {
    static func main() async throws {
        let server = CommandLine.arguments[1]
        let repository = AiLyricsRepository()
        let claude = ["x-api-key": "SECRET-claude"], gemini = ["x-goog-api-key": "SECRET-gemini"]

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
        self.end_headers()
        self.wfile.write(body)

    do_GET = do_POST = reply


with tempfile.TemporaryDirectory(prefix="ivlyrics-credentials-") as directory:
    directory = Path(directory)
    (directory / "Fixtures.swift").write_text(fixtures)
    (directory / "Regression.swift").write_text(checks)
    executable = directory / "regression"
    subprocess.run(["swiftc", str(directory / "Fixtures.swift"), str(SRC / "AIProviderModels.swift"),
                    str(SRC / "PerplexityAgentAPI.swift"), str(directory / "Regression.swift"), "-o", str(executable)], check=True)
    server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    subprocess.run([str(executable), f"http://127.0.0.1:{server.server_port}"], check=True)
    server.shutdown()

redirected = [(host, path.removeprefix("/redirected"), key) for host, path, key in received if path.startswith("/redirected/")]
paths = ["/post", "/stream", "/get", "/claude/models", "/gemini/models"]
assert [path for host, path, key in redirected if host == "127.0.0.1" and key] == paths, "A redirect on the same host keeps the key"
assert [path for host, path, key in redirected if host == "localhost"] == paths, "Every redirect is followed"
leaked = [path for host, path, key in redirected if host == "localhost" and key]
assert not leaked, f"API key sent to the host a redirect names: {leaked}"
print(f"Provider credentials regression: {len(redirected)} redirected requests checked")
