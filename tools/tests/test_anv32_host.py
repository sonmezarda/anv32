import hashlib
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import anv32_host as h


class Buffer(bytearray):
    device_address = 0x10000000

    def __init__(self, size):
        super().__init__(b"\xcc" * size)
        self.events = []
        self.on_invalidate = lambda: None

    def flush(self):
        self.events.append("flush")

    def invalidate(self):
        self.events.append("invalidate")
        self.on_invalidate()

    def freebuffer(self):
        self.events.append("free")


class MMIO:
    def __init__(self, buffer):
        self.buffer = buffer
        self.regs = {h.ID: h.ABI_ID, h.CPU_HZ: 25000000, h.SHAPE: (200 << 16) | 320,
                     h.STATUS: h.RESET_DONE | h.KEY_SPACE}
        self.console = []
        self.on_ack = lambda: None

    def read(self, address):
        if address == h.CONSOLE:
            return (0x80000000 | self.console.pop(0)) if self.console else 0
        return self.regs.get(address, 0)

    def write(self, address, value):
        self.buffer.events.append((address, value))
        self.regs[address] = value
        if address == h.CONTROL:
            self.regs[h.STATUS] = h.KEY_SPACE | (0 if value else h.RESET_DONE)
        if address == h.ACK:
            self.on_ack()


class HostTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.directory = Path(self.temp.name)
        self.buffer = Buffer(128 * 1024)
        self.mmio = MMIO(self.buffer)
        self.host = h.Host(self.mmio, self.buffer, poll_interval=0)
        self.image = b"\x13\x00\x00\x00"
        (self.directory / "doom.bin").write_bytes(self.image)
        self.manifest = {"abi": "ANV1", "platform": "host", "image": "doom.bin",
                         "load_address": h.GUEST_BASE, "memory_bytes": len(self.buffer),
                         "cpu_hz": 25000000, "width": 320, "height": 200,
                         "palette": "BGRX8888", "sha256": hashlib.sha256(self.image).hexdigest()}

    def load(self):
        path = self.directory / "doom.json"
        path.write_text(json.dumps(self.manifest))
        self.host.load(path)

    def test_load_then_start_orders_drain_copy_flush_translation_and_run(self):
        self.load()
        self.assertEqual(self.buffer[:4], self.image)
        self.assertEqual(self.buffer[4:], bytes(len(self.buffer)-4))
        self.host.start()
        self.assertEqual(self.buffer.events, [(h.CONTROL, 0), "flush", (h.OFFSET, 0x90000000),
                                             (h.ERRORS, 0xFFFFFFFF), (h.CONTROL, 1)])

    def test_invalid_images_do_not_touch_running_hardware(self):
        for key, value in [("sha256", "bad"), ("cpu_hz", 50000000), ("platform", "sim"),
                           ("load_address", 0), ("memory_bytes", len(self.buffer)+1), ("width", 640)]:
            with self.subTest(key=key):
                original = self.manifest[key]
                self.manifest[key] = value
                with self.assertRaises(ValueError): self.load()
                self.assertEqual(self.buffer.events, [])
                self.assertFalse(self.host.owns_device)
                self.manifest[key] = original

    def test_start_requires_validated_load(self):
        with self.assertRaises(RuntimeError): self.host.start()

    def test_builder_manifest_is_loadable(self):
        manifest = h.write_manifest(self.directory / "doom.bin", 25000000,
                                    memory_bytes=len(self.buffer))
        self.host.load(manifest)
        self.assertTrue(self.host.loaded)
        self.assertEqual(self.buffer[:4], self.image)

    def test_duplicate_start_is_rejected_without_writing_control(self):
        self.load()
        self.host.start()
        events = self.buffer.events.copy()
        with self.assertRaises(RuntimeError): self.host.start()
        self.assertEqual(events, self.buffer.events)

    def test_frame_invalidates_and_copies_before_ack(self):
        self.load()
        palette_offset, frame_offset = 4096, 8192
        palette = bytes(range(256)) * 4
        pixels = bytes(range(256)) * 250
        def device_writes():
            self.buffer[palette_offset:palette_offset+1024] = palette
            self.buffer[frame_offset:frame_offset+64000] = pixels
        self.buffer.on_invalidate = device_writes
        self.mmio.regs.update({h.STATUS: h.FRAME_READY, h.SEQUENCE: 7,
                              h.PALETTE: h.GUEST_BASE+palette_offset, h.FRAME: h.GUEST_BASE+frame_offset})
        self.mmio.on_ack = lambda: self.buffer.__setitem__(slice(frame_offset, frame_offset+64000), bytes(64000))
        self.buffer.events.clear()
        self.assertEqual(self.host.frame(), palette+pixels)
        # Palette and pixels, both before the ACK
        self.assertEqual(self.buffer.events, ["invalidate", "invalidate", (h.ACK, 7)])

    def test_bad_frame_pointer_does_not_ack(self):
        self.mmio.regs.update({h.STATUS: h.FRAME_READY, h.PALETTE: h.GUEST_BASE,
                              h.FRAME: h.GUEST_BASE+len(self.buffer)-1})
        with self.assertRaises(ValueError): self.host.frame()
        self.assertEqual(self.buffer.events, [])

    def test_manifest_memory_boundary_is_enforced(self):
        self.manifest["memory_bytes"] = 65536
        self.load()
        self.mmio.regs.update({h.STATUS: h.FRAME_READY, h.PALETTE: h.GUEST_BASE,
                              h.FRAME: h.GUEST_BASE+65536})
        with self.assertRaises(ValueError): self.host.frame()

    def test_console_and_key_events(self):
        self.mmio.console = [0, 65, 255]
        self.assertEqual(self.host.console(), b"\x00A\xff")
        self.host.send_key(27, True)
        self.assertEqual(self.buffer.events[-1], (h.KEY, 0x11B))
        self.mmio.regs[h.STATUS] = 0
        with self.assertRaises(BufferError): self.host.send_key(27, False)
        with self.assertRaises(ValueError): self.host.send_key(256, True)

    def test_timeout_does_not_free_ddr(self):
        self.mmio.write = lambda address, value: None
        self.mmio.regs[h.STATUS] = 0
        self.host.timeout = 0.001
        with self.assertRaises(TimeoutError): self.host.stop()
        self.assertNotIn("free", self.buffer.events)

    def test_cleanup_waits_for_successful_drain(self):
        attempts = [TimeoutError(), None]
        def stop():
            self.buffer.events.append("drain")
            result = attempts.pop(0)
            if result: raise result
        self.host.stop = stop
        with patch("sys.stderr"):
            h.drain_and_free(self.host, self.buffer)
        self.assertEqual(self.buffer.events, ["drain", "drain", "free"])

    def test_unaligned_allocation_is_rejected(self):
        self.buffer.device_address += 1
        with self.assertRaises(ValueError): h.Host(self.mmio, self.buffer)


if __name__ == "__main__":
    unittest.main()
