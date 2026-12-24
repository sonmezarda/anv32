import http.client
import json
from pathlib import Path
import sys
import threading
import unittest
from http.server import ThreadingHTTPServer

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import anv32_host as h
import anv32_play as p


class FakeHost:
    def __init__(self):
        self.mmio = self
        self.status = h.KEY_SPACE
        self.keys = []
        self.frames = []

    def read(self, address):
        return self.status if address == h.STATUS else 0

    def send_key(self, code, pressed):
        self.keys.append((code, pressed))

    def console(self):
        return b""

    def frame(self):
        return self.frames.pop(0) if self.frames else None


class PlayTests(unittest.TestCase):
    def setUp(self):
        self.host = FakeHost()
        self.game = p.Game(self.host)

    def serve(self):
        server = ThreadingHTTPServer(("127.0.0.1", 0), p.make_handler(self.game))
        server.daemon_threads = True
        threading.Thread(target=server.serve_forever, daemon=True).start()
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)
        connection = http.client.HTTPConnection(*server.server_address, timeout=5)
        self.addCleanup(connection.close)
        return connection

    def post(self, body, kind="application/json"):
        connection = self.serve()
        connection.request("POST", "/keys", body, {"Content-Type": kind})
        return connection.getresponse().status

    def test_repeats_are_dropped_and_order_kept(self):
        for event in [(163, True), (163, True), (13, True), (163, False), (163, False)]:
            self.game.key(*event)
        self.game.step()
        self.assertEqual(self.host.keys, [(163, True), (13, True), (163, False)])

    def test_keys_wait_for_fifo_space(self):
        self.host.status = 0
        self.game.key(27, True)
        self.game.step()
        self.assertEqual(self.host.keys, [])
        self.host.status = h.KEY_SPACE
        self.game.step()
        self.assertEqual(self.host.keys, [(27, True)])

    def test_last_viewer_leaving_releases_keys(self):
        self.game.join_viewer()
        self.game.join_viewer()
        self.game.key(173, True)
        self.game.leave_viewer()
        self.game.step()
        self.assertEqual(self.host.keys, [(173, True)])
        self.game.leave_viewer()
        self.game.step()
        self.assertEqual(self.host.keys, [(173, True), (173, False)])

    def test_slow_viewer_gets_newest_frame(self):
        self.host.frames = [b"a", b"b"]
        self.game.step()
        self.game.step()
        self.assertEqual(self.game.next_frame(0), (2, b"b"))

    def test_program_exit_is_reported(self):
        self.host.status = h.EXITED
        with self.assertRaises(RuntimeError):
            self.game.step()

    def test_http_keys(self):
        self.assertEqual(self.post(json.dumps([[27, True], [27, False]])), 204)
        self.game.step()
        self.assertEqual(self.host.keys, [(27, True), (27, False)])

    def test_http_rejects_bad_events(self):
        for body in ("nope", "3", "[[300, true]]", "[[27, 1]]", "[[true, true]]", "[[27]]"):
            self.assertEqual(self.post(body), 400, body)
        self.assertEqual(self.post("[[27, true]]", "text/plain"), 400)
        self.assertFalse(self.game.keys)

    def test_http_frame_stream(self):
        frame = bytes(range(256)) * (p.FRAME_BYTES // 256)
        self.host.frames = [frame]
        self.game.step()
        connection = self.serve()
        connection.request("GET", "/frames")
        self.assertEqual(connection.getresponse().read(p.FRAME_BYTES), frame)


if __name__ == "__main__":
    unittest.main()
