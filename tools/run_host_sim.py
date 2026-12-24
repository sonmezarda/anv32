#!/usr/bin/env python3
"""Run the PYNQ wrapper off-board, with AXI-Lite PS control and shared AXI3 DDR."""
import argparse
from pathlib import Path
import subprocess
import run_core_tests
from anv32_host import write_manifest


def run_image(repo, image, out, core, cpu_hz, max_cycles, max_frames,
              *, verbose=False, smoke=False, mul_pipe=False, keys=None, video=False):
    out = Path(out).resolve()
    out.mkdir(parents=True, exist_ok=True)
    mdir = out / f"soc_{core}{'_mp' if mul_pipe else ''}"
    sources = run_core_tests.soc_sources() + [
        "rtl/soc/bus/anv32_axi_lite_slave.sv",
        "rtl/peripherals/host/anv32_host_periph.sv",
        "rtl/peripherals/video/anv32_video_ram.sv", "rtl/peripherals/video/anv32_video.sv", "fpga/pynq/anv32_pynq.sv",
        "sim/tb/common/axi3_mem.sv", "sim/tb/soc/tb_host_soc.sv"]
    cmd = ["verilator", "-sv", "--binary", "--timing", "-Wall", "-Wno-fatal",
           *run_core_tests.QUIET_WARNINGS, "-O3", "-CFLAGS", "-O2", "-Mdir", str(mdir),
           "--top-module", "tb_host_soc", f"-GCORE_TYPE={run_core_tests.CORE_TYPES[core]}",
           f"-GCLK_FREQ={cpu_hz}", f"-GMUL_PIPE={int(mul_pipe)}", *sources]
    build = subprocess.run(cmd, cwd=repo, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    (out / f"build_soc_{core}.log").write_text(build.stdout)
    if build.returncode:
        raise RuntimeError(build.stdout)
    frames = out / f"frames_{core}.bin"
    cmd = [str(mdir / "Vtb_host_soc"), f"+prog={Path(image).resolve()}",
           f"+frames={frames}", f"+max_cycles={max_cycles}", f"+max_frames={max_frames}"]
    if keys:
        cmd.append(f"+keys={Path(keys).resolve()}")
    if video:
        cmd.append("+video")
    if smoke:
        cmd.append("+smoke")
    with (out / f"run_soc_{core}.log").open("w") as log:
        proc = subprocess.Popen(cmd, cwd=repo, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        for line in proc.stdout:
            log.write(line)
            log.flush()
            if verbose or "[host]" in line or "PASS" in line or "%" in line:
                print(line, end="", flush=True)
        code = proc.wait()
    if code:
        raise RuntimeError(f"host SoC simulation failed ({code}); see {out / f'run_soc_{core}.log'}")
    return frames


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cores", default="anv32im2")
    parser.add_argument("--image", type=Path, help="word hex linked at 0x80000000; otherwise build smoke test")
    parser.add_argument("--out-dir", type=Path, default=Path("build/host_sim"))
    parser.add_argument("--cpu-hz", type=int, default=25_000_000)
    parser.add_argument("--max-cycles", type=int, default=5_000_000)
    parser.add_argument("--max-frames", type=int, default=0)
    parser.add_argument("--mul-pipe", action="store_true")
    parser.add_argument("--keys", type=Path, help="key script (see docs/pynq_doom.md)")
    parser.add_argument("--video", action="store_true",
                        help="send frames to the video output; the dump holds 640x480 RGB pictures instead")
    parser.add_argument("--verbose", action="store_true")
    args = parser.parse_args()
    repo = Path(__file__).resolve().parent.parent
    out = args.out_dir.resolve()
    out.mkdir(parents=True, exist_ok=True)
    image = args.image
    if image is None:
        subprocess.run(["python3", "tools/build_rv32_program.py", "--src", "sw/tests/soc/host_frame.c",
                        "--out-dir", str(out / "program"), "--name", "host_frame",
                        "--linker", "sw/common/link_ext.ld"], cwd=repo, check=True,
                       stdout=None if args.verbose else subprocess.DEVNULL)
        image = out / "program/host_frame.hex"
        write_manifest(image.with_suffix(".bin"), args.cpu_hz)
    for core in args.cores.split(","):
        if core not in run_core_tests.CORE_TYPES:
            parser.error(f"unknown core {core}")
        run_image(repo, image, out, core, args.cpu_hz, args.max_cycles, args.max_frames,
                  verbose=args.verbose, smoke=args.image is None, mul_pipe=args.mul_pipe, keys=args.keys,
                  video=args.video)


if __name__ == "__main__":
    main()
