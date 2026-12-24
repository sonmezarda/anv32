import http.client
import json
import hashlib
from pathlib import Path
import shutil
import sys
import tempfile
import threading
import time
import unittest
from http.server import ThreadingHTTPServer

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import anv32_host as h
import anv32_jtag as j
import anv32_play as p

SERVER = Path(__file__).resolve().parents[2] / "fpga/pynq/jtag_server.tcl"
# The xsdb commands the server uses, over a small memory model
MODEL = r"""
array set mem {%d %d %d 50000000 %d 1}
proc connect {} {puts "tcfchan#0"}
proc targets args {
    if {[llength $args] == 0} {return $::board}
    if {$::board ne "APU xc7z020"} {error "no targets found"}
}
set board "APU xc7z020"
proc rst args {}; proc fpga args {puts "100%%  4MB"}; proc stop {} {error "Already stopped"}
proc configparams args {}
proc mrd {args} {
    if {[lindex $args 0] eq "-value"} {
        set a [expr {[lindex $args 1]}]
        return [expr {[info exists ::mem($a)] ? $::mem($a) : 0}]
    }
    set f [open [lindex $args 2] wb]
    puts -nonewline $f [string repeat x [expr {4 * [lindex $args 4]}]]
    close $f
}
proc mwr {a v} {set ::mem([expr {$a}]) [expr {$v}]; puts $::trace "w $a $v"; flush $::trace}
proc dow {flag file a} {puts $::trace "load $a [file size $file]"; flush $::trace}
set trace [open [lindex $argv end] w]
source %s
"""
BASE = 0x43C00000


@unittest.skipUnless(shutil.which("tclsh"), "needs tclsh")
class JtagTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.dir = Path(temp.name) / "with space"
        self.dir.mkdir()
        (self.dir / "init.tcl").write_text("proc ps7_init {} {}\nproc ps7_post_config {} {}\n")
        (self.dir / "model.tcl").write_text(
            MODEL % (BASE, h.ABI_ID, BASE + h.CPU_HZ, BASE + h.STATUS, SERVER))
        image = b"\x13\0\0\0" * 8
        (self.dir / "doom.bin").write_bytes(image)
        self.manifest = {"abi": "ANV1", "platform": "host", "load_address": h.GUEST_BASE, "image": "doom.bin",
                         "cpu_hz": 50000000, "sha256": hashlib.sha256(image).hexdigest()}

    def host(self):
        xsdb = j.Xsdb(["tclsh", str(self.dir / "model.tcl"), "x.bit", str(self.dir / "init.tcl"),
                       str(self.dir / "trace")])
        self.addCleanup(xsdb.close)
        return j.JtagHost(xsdb, j.Mmio(xsdb, BASE))

    def load(self, host, video=True):
        path = self.dir / "doom.json"
        path.write_text(json.dumps(self.manifest))
        host.load(path, video)

    def test_load_and_start_order(self):
        host = self.host()
        self.load(host)
        host.start()
        host.send_key(163, True)
        self.assertEqual((self.dir / "trace").read_text().split("\n")[:-1], [
            "w 0x43c00004 0x0", "load 0x10000000 32", "w 0x43c0000c 0x90000000", "w 0x43c00038 0x1",
            "w 0x43c00034 0xffffffff", "w 0x43c00004 0x1", "w 0x43c00024 0x1a3"])

    def test_wrong_clock_does_not_touch_the_core(self):
        self.manifest["cpu_hz"] = 25000000
        host = self.host()
        with self.assertRaises(ValueError):
            self.load(host)
        self.assertEqual((self.dir / "trace").read_text(), "")

    def test_connection_errors_tell_missing_from_stuck(self):
        model = self.dir / "model.tcl"
        good = model.read_text()
        for board, message in (("", "no Zynq on JTAG"), ("DAP xc7z020", "jumper is only read at power-on")):
            model.write_text(good.replace('set board "APU xc7z020"', f'set board "{board}"'))
            with self.assertRaisesRegex(RuntimeError, message):
                self.host()

    def test_capture(self):
        host = self.host()
        for register, value in ((h.PALETTE, 0x80001000), (h.FRAME, 0x80002000), (h.SEQUENCE, 5), (h.STATUS, 2)):
            host.mmio.write(register, value)
        self.assertEqual(host.capture(self.dir), b"x" * p.FRAME_BYTES)
        self.assertEqual(host.mmio.read(h.ACK), 5)

    def test_server_survives_a_bad_command(self):
        host = self.host()
        with self.assertRaisesRegex(RuntimeError, "unknown command"):
            host.xsdb.command("nonsense")
        self.assertEqual(host.mmio.read(h.ID), h.ABI_ID)

    def test_closed_key_page_releases_keys(self):
        game = p.Game(self.host(), console=lambda data: None)
        server = ThreadingHTTPServer(("127.0.0.1", 0), p.make_handler(game, p.KEYS_PAGE))
        server.daemon_threads = True
        threading.Thread(target=server.serve_forever, daemon=True).start()
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)
        viewer = http.client.HTTPConnection(*server.server_address, timeout=5)
        viewer.request("GET", "/frames")
        response = viewer.getresponse()
        game.key(173, True)
        response.close()
        viewer.close()
        deadline = time.monotonic() + 5
        while game.held and time.monotonic() < deadline:
            time.sleep(0.05)
        self.assertEqual(list(game.keys), [(173, True), (173, False)])


if __name__ == "__main__":
    unittest.main()
