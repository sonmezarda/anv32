# Doom on the PYNQ-Z2: host-controlled SoC

The first target is a Doom demo running on anv32 with its code, WAD, heap
and framebuffer in PS DDR. The picture comes out of HDMI OUT, drawn by the FPGA. The
ARM cores run no software: a PC loads the program over JTAG and sends the keys
the same way. A USB keyboard on the board follows that milestone. Running the
loader under PYNQ Linux instead is possible too, but optional.

The hardware boundary is `fpga/pynq/anv32_pynq.sv`: the real `anv32_soc`,
8 KiB instruction and data caches, 64-bit AXI3 masters on HP0/HP1 for them and
on HP2 for the video output, and
a 32-bit AXI-Lite control slave for PS GP0. Everything uses one FCLK.
The mailbox (`rtl/peripherals/host/anv32_host_periph.sv`) sits outside the SoC
on its external device port (`ext_dev_*`). It holds the CPU at power-on
through `soft_reset_i`, and `reset_done_o` tells it when AXI has drained.

## Run without a board

```sh
make host                         # register/FIFO/AXI-Lite protocol tests
make host-python                  # loader tests; does not import PYNQ
make host-smoke TEST_CORES=anv32im2
python3 tools/run_host_sim.py --cores anv32i1,anv32im1,anv32im2
python3 tools/run_host_sim.py --mul-pipe
```

The smoke program consumes a key event, writes console output, fills a
320x200 indexed framebuffer and a palette, publishes them and waits for PS
to acknowledge before exiting. The testbench checks every pixel and that
all buffered stores reached DDR before publication. The two HP models and
PS driver share one physical memory. Their AR, AW, W and responses have
independent delays; the same AXI-Lite wrapper is used by simulation and FPGA.

Build Doom and run it through this SoC, rather than the older bare-core
`tb_platform` simulation:

```sh
# Pillow is needed for PNG conversion; ffmpeg is optional for videos.
python3 -m venv build/doom-venv
build/doom-venv/bin/pip install Pillow
build/doom-venv/bin/python tools/run_doom_sim.py --platform host \
    --cpu-hz 25000000 --core anv32im2 --max-frames 2 --png 0,1 \
    --out-dir build/doom_host
```

The build fetches pinned doomgeneric, picolibc and the shareware WAD as
described in [simulation.md](simulation.md#doom-on-the-simulation-platform).
`--keys <file>` replays a key script through the input FIFO. Each line is
`<frame> <Doom key code> <1 down, 0 up>`. This one goes from the title screen
into the first level and walks forward:

```text
2 27 1
2 27 0
4 13 1
4 13 0
6 13 1
6 13 0
8 13 1
8 13 0
40 173 1
55 173 0
```

`--build-only` emits `doom.elf`, `doom.bin`, `doom.hex` and `doom.json`
without invoking Verilator. The manifest records platform, CPU frequency,
32 MiB memory layout, frame format and the binary's SHA-256. The WAD stays
embedded in the image; an SD filesystem is not needed for this target.

`--platform sim` retains the legacy simulation device and no-input demo.
The host port uses the same output register addresses, waits for a frame
ACK and supplies key events through `DG_GetKey`. Set `--cpu-hz` to the
actual CPU clock: Doom derives milliseconds from `rdcycle`.

## Build the overlay

Install the TUL PYNQ-Z2 board files into Vivado's board repository. The
project script uses their PS DDR/MIO preset and the existing LED pin map:

```sh
vivado -mode batch -source fpga/pynq/create_project.tcl \
    -tclargs build/pynq
# Add 'build' to also run implementation and write the bitstream:
vivado -mode batch -source fpga/pynq/create_project.tcl \
    -tclargs build/pynq_build build
```

For Windows Vivado from WSL, use the path-converting launcher. Board files
may stay in the workspace instead of changing the Vivado installation:

```sh
python3 tools/build_pynq.py \
    --vivado /mnt/d/Xilinx/2026.1/Vivado/bin/vivado.bat \
    --board-repo build/third_party/board_files \
    --out-dir build/pynq_build --build
```

The vendor [PYNQ-Z2 board archive](https://dpoauwgwqsy2x.cloudfront.net/Download/pynq-z2.zip)
extracts to `pynq-z2/A.0/`. The downloaded archive's SHA-256 is
`6fba4c40db5a0c480ca96b2f41719f57e83728a54ac9823578ac21667b2e4e7f`.
Point `--board-repo` at the parent of `pynq-z2`. The third raw Tcl argument
provides the same local board-repository option.

`--mhz 25|40|50` sets the clock and `--mul-pipe` the registered multiplier.
Build the Doom image with the same clock (`--cpu-hz`); the loader refuses a
mismatch.

Use a fresh output directory. The script connects I-cache to HP0, D-cache
to HP1 and PS GP0 to the control slave through an AXI interconnect. FCLK0
clocks all interfaces; Processor System Reset synchronises reset release.
It maps host registers at `0x43C00000` (4 KiB) and emits matching `anv32.bit`
and `anv32.hwh` files, and `anv32.xsa` for JTAG loading, when implementation
succeeds. It writes timing and
utilisation reports and requires non-negative setup and hold slack before
exporting the overlay.

The RTL boundary and AXI protocols have been exercised in Verilator. The
block design and address connections have also been validated in Vivado
2026.1. PS DDR, pins and operation have not been verified on physical hardware.
Vivado 2026.1 reports negative DQS-to-clock skew warnings from TUL's A.0
board preset. Those vendor DDR settings are preserved; DDR training and
memory traffic still need validation on the actual board.

On 23 November 2026, Vivado 2026.1 completed the full build for the default
`anv32im2` wrapper (`MUL_PIPE=0`, 8 KiB I-cache/64-byte lines, 8 KiB
D-cache/32-byte lines). At 25 MHz the routed setup slack was **+18.565 ns**
and hold slack **+0.043 ns**. The full design used **5593 LUTs, 3383 registers,
12 BRAM tiles and 4 DSPs**. Reports and exported `anv32.bit`/`anv32.hwh` are
under `build/pynq_build/`; `summary.json` records the timing result.

The full SoC simulation captured two consecutive Doom title frames in
384,300,012 cycles, including the first-frame startup. Frame snapshots and
PNGs are under `build/doom_host/`. These are simulation and implementation
results, not measured board performance.

On 24 December 2026, `--mhz 50 --mul-pipe` also met timing: setup slack
**+2.564 ns**, hold slack **+0.028 ns**, 5513 LUTs. This is the build to
play on. In simulation at that clock, a key script opened the menu, started
the first level, walked and fired. The level ran at about 16-19 frames per
second with the simulated DDR; the board may differ.

With the video output added, the same build has setup slack **+2.567 ns** and
hold slack **+0.036 ns**, and uses 5928 LUTs and 44.5 BRAM tiles.

On the same day this build ran on a PYNQ-Z2, bare metal over JTAG. 8 MiB of
random data read back from DDR unchanged, the first two Doom frames were
byte-identical to simulation, and keys sent from the PC started and played the
first level at 17-23 frames per second without mailbox errors. The HDMI
picture on a monitor is not confirmed yet.

## Play bare metal, on HDMI

Set the boot jumper to **JTAG** (no SD card), connect the PROG/UART USB port to
the PC and a monitor to **HDMI OUT**, and switch the board on. The jumper is only
read at power-on, so switch the board off and on after moving it. Then, with the
output directory of `build_pynq.py` and an image built for the same clock:

```sh
python3 tools/anv32_jtag.py build/doom_50/doom.json --build build/pynq_hdmi_50
```

This starts `xsdb` (part of Vivado; under WSL the Windows one is found), sets up
the PS clocks and DDR, programs the FPGA, loads Doom and starts it. The keys are
pressed on the PC, in the page it serves at `http://localhost:8000`: arrows or
WASD move, F fires, Space opens doors, Shift runs, 1-7 pick a weapon, Esc opens
the menu. Ctrl-C stops the core and lets its DDR accesses finish.

`--capture 2 --output frames.bin` takes frames over JTAG instead, for
`tools/doom_frames.py`, to check DDR and the core without a monitor.

`anv32_video` copies each published frame and its palette from DDR into a
back buffer in block RAM and then releases it, so the ACK needs no software.
It shows the buffer from the next vertical blank on, as 640x480 at 59.5 Hz with
the pixels stretched to 4:3. `make video` checks whole pictures through a TMDS
decoder, and `make host-smoke` compares the picture with DDR on the full SoC.
The clock and serialiser primitives in `fpga/pynq/anv32_hdmi_tx.sv` are only
used in the FPGA build and are not simulated.

## Play from a browser, with PYNQ Linux

The board runs PYNQ Linux and shares a network with the PC. Copy
`tools/anv32_host.py`, `tools/anv32_play.py`, the bitstream with its `.hwh`,
and `doom.bin` with `doom.json` into one directory on the board, then:

```sh
sudo -E python3 anv32_play.py doom.json --bitstream anv32.bit
```

Open `http://<board address>:8000` on the PC. The page shows the frames and
sends keys to the mailbox: arrows or WASD move, F or a click on the picture
fires, Space opens doors, Shift runs, 1-7 pick a weapon, Esc opens the menu.
The on-screen buttons do the same with a mouse or a touch screen. Keys are
released when the page loses focus or the connection drops. There is no
password, so use it on a trusted network only. There is no sound.

`python3 tools/anv32_play.py --replay build/doom_host/frames_anv32im2.bin`
shows a recorded dump instead, to try the page without a board.

## Load and capture on PYNQ

Load the overlay with `pynq.Overlay("anv32.bit")`, then run:

```sh
python3 tools/anv32_host.py build/doom_host/doom.json \
    --mmio-base 0x43C00000 --frames 2 --output frames.bin
python3 tools/doom_frames.py frames.bin --out-dir frames --png 0,1
```

For the first board check, the smaller smoke image uses the same loader and
capture path, including an ESC press through the input FIFO:

```sh
python3 tools/run_host_sim.py
python3 tools/anv32_host.py build/host_sim/program/host_frame.json \
    --mmio-base 0x43C00000 --key 27 --output smoke_frames.bin
```

Its single frame is a known indexed pattern. It prints `OK`, waits for ACK
and exits with zero. Run it before loading the full Doom image.

The loader reserves physically contiguous DDR with `pynq.allocate`,
validates the manifest/hash/frequency, requests CPU hold and waits for
`RESET_DONE`. It zeroes the image's memory area, copies the binary, flushes
the PS buffer and writes `(physical_address - 0x80000000) mod 2^32` to
`DDR_OFFSET`. Only then does it write RUN. The allocation must be 4 KiB
aligned, cover all 32 MiB and stay in the 32-bit physical address space.

At frame publication all earlier CPU stores have received their AXI write
responses. `DG_DrawFrame` waits without modifying the framebuffer or palette.
PS invalidates its buffer, copies the palette and pixels, and ACKs the exact
sequence number. The copy must precede ACK: once ACK is accepted the guest
may overwrite both buffers. The capture format matches `doom_frames.py`:
1024 palette bytes in B,G,R,unused order followed by 64,000 pixel indices.

The loader holds the CPU and drains AXI before freeing DDR. If drain times
out it retains the allocation and retries. Stop the core and complete that
drain before replacing the overlay. Cache invalidation for arbitrary PS
writes to a running guest is not implemented: input uses the mailbox, not
PS writes into cached guest memory.

`Host(mmio, buffer)` in `tools/anv32_host.py` also exposes `console()`,
`frame()` and `send_key(doom_key_code, pressed)`. Physical keyboard mapping,
and sound are not part of this capture flow.

## Host registers (AXI-Lite)

Word-aligned, full-word writes only; a zero AXI WSTRB is a no-op. Invalid
accesses return SLVERR and set a diagnostic bit. Registers have no aliases.

| Offset | Register | Meaning |
| --- | --- | --- |
| `0x00` | ID, RO | `0x414E5631` (`ANV1`) |
| `0x04` | CONTROL, RW | bit 0 RUN; zero requests hold/reset |
| `0x08` | STATUS, RO | bit 0 RESET_DONE, 1 FRAME_READY, 2 EXITED, 3 CONSOLE_VALID, 4 KEY_SPACE, 5 ERROR |
| `0x0C` | DDR_OFFSET, RW | Page-aligned address offset; writable only while held and RESET_DONE |
| `0x10` | FRAME_ADDR, RO | Guest address of the published pixels |
| `0x14` | PALETTE_ADDR, RO | Guest address of the published palette |
| `0x18` | FRAME_SEQ, RO | Increments for each publication; survives CPU resets |
| `0x1C` | FRAME_ACK, WO | Release only when value equals the pending FRAME_SEQ |
| `0x20` | CONSOLE_RX, RO/pop | bit 31 valid, low 8 bits a byte; zero when empty |
| `0x24` | KEY_TX, WO/push | bit 8 pressed, low 8 bits Doom key code; rejects a full queue or held CPU |
| `0x28` | EXIT_CODE, RO | Last guest exit value; meaningful with EXITED |
| `0x2C` | CPU_HZ, RO | Actual configured clock frequency |
| `0x30` | FRAME_SHAPE, RO | height in bits 31:16, width in bits 15:0; 320x200 |
| `0x34` | ERRORS, RW1C | bit 0 bad access/start, 1 unsafe offset, 2 stale ACK, 3 key overflow/held, 4 AXI read/write error |
| `0x38` | VIDEO, RW | bit 0 sends frames to the video output, which releases them; FRAME_READY then stays 0 and FRAME_ACK is an error. Writable only while held |

RUN requires a configured DDR_OFFSET and a completed hold/reset. Console
and key FIFOs have 64 entries. CPU console writes stall when full. Host
console reads pop exactly once even under AXI-Lite response backpressure.
Frame pointers, flags and FIFOs reset with the CPU; DDR configuration,
sequence and diagnostics survive until the global reset or explicit clear.
AXI SLVERR/DECERR is observable in ERRORS, but precise CPU access-fault traps
are still future work.

## Guest mailbox (`0x20000000`, 4 KiB)

| Offset | Register | Meaning |
| --- | --- | --- |
| `0x00` | EXIT, WO | Set exit code and EXITED |
| `0x10` | PUTC, WO | Queue a console byte, backpressured when full |
| `0x20` | PALETTE, RW | Stage a guest palette address |
| `0x24` | FRAME, RW | Publish pixels and snapshot PALETTE; blocks if a frame is pending |
| `0x28` | STATUS, RO | bit 0 frame pending; wait for zero before drawing again |
| `0x2C` | FRAME_SEQ, RO | Current publication sequence |
| `0x30` | KEY, RO/pop | bit 31 valid, bit 8 pressed, low 8 bits key; zero when empty |

Other guest offsets read zero and ignore writes. These MMIO requests pass
through the SoC's D-cache drain, keeping publication ordered after DDR
stores. They do not require `FENCE.I` or a cache-coherency extension.
