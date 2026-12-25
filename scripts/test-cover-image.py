#!/usr/bin/env python3
"""Check that the covers of the player are downloaded once for all the views that show them.

Runs the production store against a local server, with a small stand-in for UIImage.
"""
from collections import Counter
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import subprocess
import tempfile
import threading
import time

ROOT = Path(__file__).resolve().parents[1]
source = (ROOT / "ivLyrics-IOS" / "CoverImage.swift").read_text()
store = source[source.index("@MainActor\nenum CoverStore {"):]
requests = Counter()


class Covers(BaseHTTPRequestHandler):
    def log_message(self, *arguments):
        pass

    def do_GET(self):
        requests[self.path] += 1
        time.sleep(0.2)
        body = b"cover" if self.path != "/late.png" or requests[self.path] > 1 else b""
        self.send_response(200)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)


code = r'''
import Foundation
final class UIImage: @unchecked Sendable {
    init?(data: Data) { if data.isEmpty { return nil } }
    func byPreparingForDisplay() async -> UIImage? { self }
}
''' + store + r'''
@main @MainActor struct Checks {
    static func main() async {
        func check(_ value: Bool, _ message: String) { if !value { print("FAIL \(message)"); exit(1) } }
        let server = URL(string: CommandLine.arguments[1])!
        let song = server.appendingPathComponent("song.png"), late = server.appendingPathComponent("late.png")
        check(CoverStore.recent(song) == nil, "Nothing is known before the first song")
        async let page = CoverStore.load(song)
        async let background = CoverStore.load(song)
        async let turned = CoverStore.load(song)
        let images = await [page, background, turned]
        check(images[0] != nil && images.allSatisfy { $0 === images[0] }, "Every view gets the same cover")
        check(CoverStore.recent(song) === images[0], "A view that appears later has it with its first frame")
        let again = await CoverStore.load(song)
        check(again === images[0], "Going back to the song uses it again")
        let broken = await CoverStore.load(late)
        check(broken == nil && CoverStore.recent(late) == nil, "A broken cover is not remembered")
        let repaired = await CoverStore.load(late)
        check(repaired != nil, "and is asked for again")
    }
}
'''
with tempfile.TemporaryDirectory(prefix="ivlyrics-ios-cover-store-") as directory:
    work = Path(directory)
    (work / "checks.swift").write_text(code)
    subprocess.run(["xcrun", "swiftc", "-parse-as-library", "-enable-upcoming-feature", "NonisolatedNonsendingByDefault",
                    str(work / "checks.swift"), "-o", str(work / "checks")], check=True)
    server = ThreadingHTTPServer(("127.0.0.1", 0), Covers)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    subprocess.run([str(work / "checks"), f"http://127.0.0.1:{server.server_port}"], check=True, timeout=30)
    server.shutdown()
assert requests == {"/song.png": 1, "/late.png": 2}, requests
print("COVER_IMAGE_PASSED")
