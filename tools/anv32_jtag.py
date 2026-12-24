#!/usr/bin/env python3
"""Run Doom bare metal on the PYNQ-Z2, from a PC over the USB (JTAG) cable.

Programs the FPGA, loads the program into DDR and starts the core. The picture
comes out of the board's HDMI OUT; the keys are pressed on the PC, in a page
this serves on localhost. No SD card and no software on the board's ARM cores.

    python3 tools/anv32_jtag.py build/doom_50/doom.json --build build/pynq_hdmi_50

--capture N saves the first N frames over JTAG instead of using HDMI, in the
format of tools/doom_frames.py.

Needs xsdb, which comes with Vivado. Under WSL the Windows one works too.
"""
from __future__ import annotations

import argparse
import glob
import hashlib
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
import zipfile
from pathlib import Path

import anv32_host as ah
import anv32_play

DDR_BASE = 0x10000000
VIDEO = 0x38


def find_xsdb():
    found = shutil.which("xsdb")
    if found:
        return found
    for pattern in ("/mnt/?/Xilinx/*/Vivado/bin/xsdb.bat", "/mnt/?/AMDDesignTools/*/Vivado/bin/xsdb.bat"):
        matches = sorted(glob.glob(pattern))
        if matches:
            return matches[-1]
    return None


class Xsdb:
    """Line protocol of fpga/pynq/jtag_server.tcl."""

    def __init__(self, command):
        # Its own session: Ctrl-C must reach the shutdown code here, not xsdb.
        # A Windows program started from a WSL directory complains, hence cwd.
        self.process = subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                        stderr=subprocess.STDOUT, text=True, errors="replace",
                                        start_new_session=True,
                                        cwd="/mnt/c" if command[0].endswith("cmd.exe") else None)
        try:
            self._answer()
        except RuntimeError:
            self.close()
            raise

    def _answer(self):
        chatter = []
        for line in self.process.stdout:
            line = line.strip()
            at = line.find("@")         # xsdb may print a prompt first
            if at >= 0 and line[at:].startswith(("@ok", "@error")):
                status, _, text = line[at:].partition(" ")
                if status == "@error":
                    raise RuntimeError(f"JTAG: {text}")
                return text
            if line:
                chatter.append(line)
        raise RuntimeError("xsdb stopped:\n" + "\n".join(chatter[-15:]))

    def command(self, *words):
        self.process.stdin.write(" ".join(words) + "\n")
        self.process.stdin.flush()
        return self._answer()

    def close(self):
        try:
            self.command("quit")
            self.process.wait(10)
        except (RuntimeError, OSError, subprocess.TimeoutExpired):
            self.process.kill()
            self.process.wait()
        self.process.stdin.close()
        self.process.stdout.close()


class Mmio:
    def __init__(self, xsdb, base):
        self.xsdb, self.base = xsdb, base

    def read(self, offset):
        return int(self.xsdb.command("r", hex(self.base + offset)), 16)

    def write(self, offset, value):
        self.xsdb.command("w", hex(self.base + offset), hex(value))


class JtagHost:
    """anv32_host.Host without a DDR mapping on this side."""

    def __init__(self, xsdb, mmio, tool_path=str):
        self.xsdb, self.mmio, self.tool_path = xsdb, mmio, tool_path
        if mmio.read(ah.ID) != ah.ABI_ID:
            raise RuntimeError("no ANV1 mailbox in this bitstream")

    def stop(self, timeout=5.0):
        self.mmio.write(ah.CONTROL, 0)
        deadline = time.monotonic() + timeout
        while not self.mmio.read(ah.STATUS) & ah.RESET_DONE:
            if time.monotonic() > deadline:
                raise TimeoutError("the core's DDR accesses did not drain")

    def load(self, manifest_path, video):
        manifest = json.loads(manifest_path.read_text())
        if (manifest.get("abi"), manifest.get("platform"), manifest.get("load_address")) != \
                ("ANV1", "host", ah.GUEST_BASE):
            raise ValueError("build the program with run_doom_sim.py --platform host")
        clock = self.mmio.read(ah.CPU_HZ)
        if manifest.get("cpu_hz") != clock:
            raise ValueError(f"the program is built for {manifest.get('cpu_hz')} Hz, the FPGA runs at {clock} Hz")
        image = manifest_path.parent / manifest["image"]
        if hashlib.sha256(image.read_bytes()).hexdigest() != manifest.get("sha256"):
            raise ValueError(f"{image} does not match {manifest_path}")
        self.stop()
        self.xsdb.command("load", hex(DDR_BASE), "{" + self.tool_path(image) + "}")
        self.mmio.write(ah.OFFSET, (DDR_BASE - ah.GUEST_BASE) & 0xFFFFFFFF)
        self.mmio.write(VIDEO, int(video))
        self.mmio.write(ah.ERRORS, 0xFFFFFFFF)

    def start(self):
        self.mmio.write(ah.CONTROL, 1)

    def send_key(self, code, pressed):
        self.mmio.write(ah.KEY, code | bool(pressed) << 8)

    def console(self):
        data = bytearray()
        while len(data) < 64 and (word := self.mmio.read(ah.CONSOLE)) & 0x80000000:
            data.append(word & 0xFF)
        return bytes(data)

    def frame(self):
        """With HDMI the video hardware takes the frames; only look for errors."""
        if self.mmio.read(ah.STATUS) & ah.ERROR:
            raise RuntimeError(f"mailbox error {self.mmio.read(ah.ERRORS):#x}")
        return None

    def capture(self, directory):
        """The published frame in anv32_host's format, or None."""
        self.frame()
        if not self.mmio.read(ah.STATUS) & ah.FRAME_READY:
            return None
        data = b""
        for register, size in ((ah.PALETTE, 1024), (ah.FRAME, 64000)):
            address = self.mmio.read(register) - ah.GUEST_BASE + DDR_BASE
            path = Path(directory) / "frame.bin"
            self.xsdb.command("save", hex(address), str(size // 4), "{" + self.tool_path(path) + "}")
            data += path.read_bytes()
        self.mmio.write(ah.ACK, self.mmio.read(ah.SEQUENCE))
        return data


def capture_frames(host, count, output, directory):
    done = 0
    with output.open("wb") as out:
        while done < count:
            sys.stdout.buffer.write(host.console())
            sys.stdout.flush()
            frame = host.capture(directory)
            if frame is not None:
                out.write(frame)
                done += 1
                print(f"frame {done}/{count}", flush=True)
            elif host.mmio.read(ah.STATUS) & ah.EXITED:
                raise RuntimeError(f"program exited with code {host.mmio.read(ah.EXIT_CODE):#x}")
    print(f"{done} frames in {output}")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("manifest", type=Path, help="doom.json written by run_doom_sim.py --platform host")
    parser.add_argument("--build", type=Path, required=True, help="output directory of build_pynq.py")
    parser.add_argument("--xsdb", default=find_xsdb())
    parser.add_argument("--port", type=int, default=8000, help="port of the key page")
    parser.add_argument("--capture", type=int, metavar="N", help="save N frames over JTAG instead of showing them")
    parser.add_argument("--output", type=Path, default=Path("frames.bin"))
    args = parser.parse_args()
    if not args.xsdb:
        parser.error("xsdb not found; give its path with --xsdb")
    if args.capture is not None and args.capture < 1:
        parser.error("--capture must be positive")
    windows = args.xsdb.lower().endswith(".bat") and os.name != "nt"

    def tool_path(path):
        path = str(Path(path).resolve())
        if windows:
            return subprocess.run(["wslpath", "-m", path], text=True, capture_output=True, check=True).stdout.strip()
        return path

    server = Path(__file__).resolve().parent.parent / "fpga/pynq/jtag_server.tcl"
    # Next to the build, so that a Windows xsdb can reach it as well
    with tempfile.TemporaryDirectory(dir=args.build) as directory:
        with zipfile.ZipFile(args.build / "anv32.xsa") as xsa:
            ps7_init = Path(directory) / "ps7_init.tcl"
            ps7_init.write_bytes(xsa.read("ps7_init.tcl"))
        command = [tool_path(server), tool_path(args.build / "anv32.bit"), tool_path(ps7_init)]
        if windows:
            command = ["/mnt/c/Windows/System32/cmd.exe", "/d", "/c", tool_path(args.xsdb).replace("/", "\\")] + command
        else:
            command = [args.xsdb] + command
        print("Programming the board...", flush=True)
        xsdb = Xsdb(command)
        try:
            host = JtagHost(xsdb, Mmio(xsdb, 0x43C00000), tool_path)
            print("Loading the program...", flush=True)
            host.load(args.manifest.resolve(), video=args.capture is None)
            host.start()
            try:
                if args.capture is not None:
                    capture_frames(host, args.capture, args.output, directory)
                else:
                    print("The picture is on HDMI OUT.")
                    anv32_play.serve(anv32_play.Game(host), "127.0.0.1", args.port, anv32_play.KEYS_PAGE)
            finally:
                host.stop()
        finally:
            xsdb.close()


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        pass
    except (RuntimeError, ValueError, OSError) as error:
        raise SystemExit(f"error: {error}")
