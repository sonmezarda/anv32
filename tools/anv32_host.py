#!/usr/bin/env python3
"""PS-side ANV1 loader and frame capture. Imports PYNQ only for live use.

The Host class takes MMIO and buffer objects so the same loading, bounds,
cache-maintenance and frame-acknowledgement code can be tested off-board.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import sys
import time
from pathlib import Path

ID, CONTROL, STATUS, OFFSET = 0x00, 0x04, 0x08, 0x0C
FRAME, PALETTE, SEQUENCE, ACK = 0x10, 0x14, 0x18, 0x1C
CONSOLE, KEY, EXIT_CODE, CPU_HZ, SHAPE, ERRORS = 0x20, 0x24, 0x28, 0x2C, 0x30, 0x34
RESET_DONE, FRAME_READY, EXITED, CONSOLE_VALID, KEY_SPACE, ERROR = (1 << n for n in range(6))
GUEST_BASE = 0x80000000
ABI_ID = 0x414E5631


def write_manifest(binary_path, cpu_hz, platform="host", memory_bytes=32 * 1024 * 1024):
    """Record the exact image and its runtime layout for the PS loader."""
    binary_path = Path(binary_path)
    image = binary_path.read_bytes()
    if not image or len(image) > memory_bytes or cpu_hz < 1000:
        raise ValueError("invalid binary size or CPU frequency")
    manifest = {"abi": "ANV1", "platform": platform, "image": binary_path.name,
                "load_address": GUEST_BASE, "memory_bytes": memory_bytes,
                "cpu_hz": cpu_hz, "width": 320, "height": 200,
                "palette": "BGRX8888", "sha256": hashlib.sha256(image).hexdigest()}
    path = binary_path.with_suffix(".json")
    path.write_text(json.dumps(manifest, indent=2) + "\n")
    return path


class Host:
    def __init__(self, mmio, buffer, *, timeout=10.0, poll_interval=0.001):
        self.mmio = mmio
        self.buffer = buffer
        self.memory = memoryview(buffer).cast("B")
        self.timeout = timeout
        self.poll_interval = poll_interval
        self.loaded = False
        self.owns_device = False
        self.memory_bytes = len(self.memory)
        if timeout <= 0 or poll_interval < 0:
            raise ValueError("invalid polling timeout/interval")
        address = int(buffer.device_address)
        if address < 0 or address & 4095 or address + len(self.memory) > 1 << 32:
            raise ValueError("DDR buffer must be 4 KiB aligned and fit in the 32-bit physical address space")
        if self.mmio.read(ID) != ABI_ID:
            raise ValueError("not an ANV1 control interface")

    def _wait(self, predicate, what):
        deadline = time.monotonic() + self.timeout
        while not predicate():
            if time.monotonic() >= deadline:
                raise TimeoutError(what)
            time.sleep(self.poll_interval)

    def stop(self):
        self.mmio.write(CONTROL, 0)
        self._wait(lambda: self.mmio.read(STATUS) & RESET_DONE, "CPU/AXI reset drain timed out")

    def load(self, manifest_path: Path):
        self.loaded = False
        manifest_path = Path(manifest_path)
        manifest = json.loads(manifest_path.read_text())
        if manifest.get("abi") != "ANV1" or manifest.get("platform") != "host":
            raise ValueError("image must be built for the ANV1 host platform")
        if manifest.get("load_address") != GUEST_BASE:
            raise ValueError("image must start at 0x80000000")
        size = manifest.get("memory_bytes")
        if not isinstance(size, int) or size <= 0 or size > min(len(self.memory), 0x10000000):
            raise ValueError("allocated DDR buffer is too small for the image memory layout")
        if manifest.get("cpu_hz") != self.mmio.read(CPU_HZ):
            raise ValueError("image CPU clock does not match the FPGA clock")
        shape = self.mmio.read(SHAPE)
        if (manifest.get("width"), manifest.get("height"), manifest.get("palette")) != (
                shape & 0xFFFF, shape >> 16, "BGRX8888"):
            raise ValueError("unsupported frame format")
        image = (manifest_path.parent / manifest["image"]).read_bytes()
        if not image or len(image) > size or hashlib.sha256(image).hexdigest() != manifest.get("sha256"):
            raise ValueError("invalid image size or SHA-256")
        self.stop()
        self.owns_device = True
        # Never reuse PS cache lines containing results from an earlier run.
        self.memory[:size] = bytes(size)
        self.memory[:len(image)] = image
        self.buffer.flush()
        self.mmio.write(OFFSET, (int(self.buffer.device_address) - GUEST_BASE) & 0xFFFFFFFF)
        self.mmio.write(ERRORS, 0xFFFFFFFF)
        self.memory_bytes = size
        self.loaded = True

    def start(self):
        if not self.loaded:
            raise RuntimeError("load and validate an image before starting")
        if self.mmio.read(CONTROL) & 1:
            raise RuntimeError("CPU is already running")
        self.mmio.write(CONTROL, 1)

    def _slice(self, guest_address, size):
        offset = guest_address - GUEST_BASE
        if offset < 0 or offset + size > self.memory_bytes:
            raise ValueError("frame/palette pointer lies outside the allocated DDR buffer")
        return self.memory[offset:offset + size]

    def _invalidate(self, guest_address, size):
        # Slices of a PYNQ buffer know their own address, so only the frame
        # is invalidated: doing all 32 MiB for each frame would be slow.
        offset = guest_address - GUEST_BASE
        part = self.buffer[offset:offset + size]
        (part if hasattr(part, "invalidate") else self.buffer).invalidate()

    def console(self):
        data = bytearray()
        for _ in range(64):
            word = self.mmio.read(CONSOLE)
            if not word & 0x80000000:
                break
            data.append(word & 0xFF)
        return bytes(data)

    def send_key(self, key, pressed):
        if not 0 <= key <= 255:
            raise ValueError("key must be a Doom key code from 0 to 255")
        if not self.mmio.read(STATUS) & KEY_SPACE:
            raise BufferError("input queue is full")
        self.mmio.write(KEY, key | (bool(pressed) << 8))

    def frame(self):
        """Return palette+indexed pixels, then release the game's buffers."""
        status = self.mmio.read(STATUS)
        if status & ERROR:
            raise RuntimeError(f"host interface error: 0x{self.mmio.read(ERRORS):08x}")
        if not status & FRAME_READY:
            return None
        seq = self.mmio.read(SEQUENCE)
        shape = self.mmio.read(SHAPE)
        palette_address, frame_address = self.mmio.read(PALETTE), self.mmio.read(FRAME)
        frame_size = (shape & 0xFFFF) * (shape >> 16)
        palette = self._slice(palette_address, 1024)
        pixels = self._slice(frame_address, frame_size)
        # Reading bytes must follow invalidation and precede ACK. Once ACK is
        # sent the RISC-V core may immediately overwrite both buffers.
        self._invalidate(palette_address, 1024)
        self._invalidate(frame_address, frame_size)
        snapshot = bytes(palette) + bytes(pixels)
        self.mmio.write(ACK, seq)
        return snapshot


def drain_and_free(host, buffer):
    # An outstanding write still owns its DDR address. Keep the allocation
    # alive and retry if the HP port is stalled, including during Ctrl-C.
    while True:
        try:
            host.stop()
            break
        except (TimeoutError, KeyboardInterrupt):
            print("Waiting for AXI to drain; DDR allocation retained.", file=sys.stderr)
    buffer.freebuffer()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("manifest", type=Path)
    parser.add_argument("--mmio-base", type=lambda v: int(v, 0), required=True)
    parser.add_argument("--frames", type=int, default=1)
    parser.add_argument("--output", type=Path, default=Path("frames.bin"))
    parser.add_argument("--timeout", type=float, default=120)
    parser.add_argument("--key", type=lambda v: int(v, 0), help="send a Doom key press/release at startup (27 for the smoke test)")
    args = parser.parse_args()
    if args.frames < 1 or args.timeout <= 0:
        parser.error("--frames and --timeout must be positive")
    if args.key is not None and not 0 <= args.key <= 255:
        parser.error("--key must be a Doom key code from 0 to 255")
    from pynq import MMIO, allocate

    manifest = json.loads(args.manifest.read_text())
    memory_bytes = manifest["memory_bytes"]
    if not isinstance(memory_bytes, int) or not 0 < memory_bytes <= 0x10000000:
        parser.error("invalid image memory size")
    buffer = allocate(shape=(memory_bytes,), dtype="u1")
    try:
        host = Host(MMIO(args.mmio_base, 4096), buffer)
    except Exception:
        buffer.freebuffer()
        raise
    try:
        host.load(args.manifest)
        host.start()
        if args.key is not None:
            host.send_key(args.key, True)
            host.send_key(args.key, False)
        deadline = time.monotonic() + args.timeout
        count = 0
        with args.output.open("wb") as output:
            while count < args.frames:
                console = host.console()
                if console:
                    sys.stdout.buffer.write(console)
                    sys.stdout.buffer.flush()
                frame = host.frame()
                if frame is not None:
                    output.write(frame)
                    count += 1
                elif host.mmio.read(STATUS) & EXITED:
                    raise RuntimeError(f"guest exited: {host.mmio.read(EXIT_CODE):#x}")
                if time.monotonic() > deadline:
                    raise TimeoutError("waiting for a frame timed out")
                time.sleep(0.001)
        print(f"\n{count} frames written to {args.output}")
    finally:
        if host.owns_device:
            drain_and_free(host, buffer)
        else:
            buffer.freebuffer()



if __name__ == "__main__":
    main()
