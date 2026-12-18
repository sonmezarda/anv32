# anv32 on the PYNQ-Z2

The Zynq-7020's processing system (PS) supplies DDR and a clock; anv32 runs
in the programmable logic from DDR, through its instruction and data caches.
Nothing runs on the PS: a JTAG script loads the program into DDR and starts
the core. The same Doom image that runs in simulation runs here.

**Status:** the logic runs Doom in simulation, with DDR and the PS modelled
(below). `build.tcl` and `run_doom.tcl` have not been run yet: they were
written without Vivado or the board at hand, so expect to fix them on the
first run. The LED pins in `pynq_z2.xdc` still need checking against the
board's master XDC.

## Files

| File | What it is |
| --- | --- |
| `anv32_pynq.sv` | The logic: `anv32_soc` with external RAM, running from it, plus the control block |
| `anv32_ps_ctrl.sv` | Control block: AXI4-Lite registers for the PS, and the device the program writes to |
| `anv32_pynq_bd.v` | Verilog wrapper of `anv32_pynq` for the Vivado block design, with its AXI interfaces declared |
| `build.tcl` | Vivado: block design, bitstream, timing and utilization reports, XSA |
| `run_doom.tcl` | XSCT: program the board, load a program into DDR, start it, show the console, save frames |
| `pynq_z2.xdc` | The four LED pins |

## How it fits together

- **Clock and reset**: one 50 MHz clock (`FCLK_CLK0`) for everything. Doom
  takes its time from `rdcycle` at an assumed 50 MHz, so its game speed is
  right at this clock.
- **Memory**: the instruction cache reads DDR through `S_AXI_HP0`, the data
  cache reads and writes it through `S_AXI_HP1`. The core sees DDR at
  `0x8000_0000`; `DDR_BASE` in the control block says where that is in the
  PS's address map (`0x1000_0000` in the scripts). The core starts there.
- **Control**: the PS reaches the control block through `M_AXI_GP0` at
  `0x43C0_0000`. The program reaches it at `0x2000_0000`, with the same
  registers as the simulation device of `tb_platform` (`EXIT`, `PUTC`,
  `PALETTE`, `FRAME`).

Control block registers, as the PS sees them:

| Offset | Name | Access | Meaning |
| --- | --- | --- | --- |
| `0x00` | `CONTROL` | rw | bit 0 `RUN`: 1 starts the core; 0 resets it, clears run status and lets pending DDR transactions finish |
| `0x04` | `DDR_BASE` | rw | physical DDR address of the core's `0x8000_0000`; writable when `RUN` and `DRAINING` are both clear |
| `0x08` | `STATUS` | r | bit 0 the program exited, bit 1 a console byte is waiting, bit 2 `DRAINING` (DDR transactions are still pending after stopping) |
| `0x0C` | `EXIT_CODE` | r | what the program wrote to `EXIT` |
| `0x10` | `CONSOLE` | r | takes one console byte: bit 8 set and the byte in bits 7:0, or 0 when there is none |
| `0x14` | `FRAMES` | r | frames the program has reported |
| `0x18` | `FRAME` | r | core address of the last frame (320x200, one byte a pixel) |
| `0x1C` | `PALETTE` | r | core address of the palette (256 entries of b, g, r, unused) |

The console holds 256 bytes; a program that writes more waits until the PS
reads. The SoC only lets a device access through once every store in the
data cache's write buffer has reached DDR, so a reported frame is complete
in memory.

To reload an image, clear `RUN`, then wait for `DRAINING` to clear before
writing DDR or `DDR_BASE` and restarting. AXI4-Lite returns `SLVERR` when
software tries to restart during drain or to change `DDR_BASE` while the
core is running or DDR is draining.

## Simulate

```sh
python3 tools/run_doom_sim.py --core anv32im2 --pynq --max-frames 3 --png 0
```

`sim/tb/pynq/tb_pynq.sv` stands in for the board: two AXI3 memory models
(`sim/tb/common/axi3_mem.sv`) are DDR behind HP0 and HP1, and the testbench
does over AXI4-Lite what `run_doom.tcl` does over JTAG. Frames come out in
the format of `tb_platform`. The simulation runs at about 1.6 million cycles
a second, so the first frame takes a few minutes. `make ps_ctrl` tests the
control block on its own.

## Build

Needs Vivado (tested flows elsewhere in the repository use 2026.1) and the
PYNQ-Z2 board files, which give the PS its DDR and MIO settings.

```sh
vivado -mode batch -source fpga/pynq/build.tcl
```

Results go to `build/pynq/`: `anv32_pynq.bit`, `anv32_pynq.xsa`,
`timing.rpt` and `utilization.rpt`.

## Run

Build Doom first (`python3 tools/run_doom_sim.py ...` writes
`build/doom/doom.bin`). The JTAG script uses XSCT and `unzip` to read the
PS initialization script from the XSA.

```sh
xsct fpga/pynq/run_doom.tcl build/pynq/anv32_pynq.bit build/pynq/anv32_pynq.xsa \
     build/doom/doom.bin build/pynq/frames.bin 10
python3 tools/doom_frames.py build/pynq/frames.bin --out-dir build/pynq/frames --png 0,4,9
```

The script resets the system, programs the bitstream, initialises the PS
from the XSA, and stops the core and waits for DDR to drain before copying
the program to `0x1000_0000`. It writes `DDR_BASE` and `RUN`, prints the
console, and appends captured frames to `frames.bin`.
