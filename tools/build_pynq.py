#!/usr/bin/env python3
"""Create/build the PYNQ-Z2 project with Linux Vivado or Windows Vivado from WSL."""
import argparse
import os
from pathlib import Path
import shutil
import subprocess
import time


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--vivado", default=os.environ.get("VIVADO", "vivado"))
    parser.add_argument("--out-dir", type=Path, default=Path("build/pynq"))
    parser.add_argument("--board-repo", type=Path, help="local directory containing the extracted pynq-z2 board folder")
    parser.add_argument("--mhz", type=int, choices=(25, 40, 50), default=25, help="clock for the whole design")
    parser.add_argument("--mul-pipe", action="store_true", help="registered multiplier (MUL_PIPE=1)")
    parser.add_argument("--build", action="store_true", help="also run implementation and write bit/hwh")
    args = parser.parse_args()
    root = Path(__file__).resolve().parent.parent
    out = args.out_dir.resolve()
    if (out / "anv32.xpr").exists():
        parser.error("project already exists; choose a fresh --out-dir")
    out.mkdir(parents=True, exist_ok=True)
    wsl = os.name != "nt" and args.vivado.lower().endswith((".exe", ".bat"))

    def tool_path(path):
        path = Path(path).resolve()
        if wsl:
            return subprocess.run(["wslpath", "-m", str(path)], text=True,
                                  capture_output=True, check=True).stdout.strip()
        return str(path)

    exe = args.vivado
    if wsl:
        exe = subprocess.run(["wslpath", "-w", str(Path(args.vivado).resolve())], text=True,
                             capture_output=True, check=True).stdout.strip()
    def project_path(path):
        path = Path(path).resolve()
        if wsl and path.is_relative_to(root):
            return path.relative_to(root).as_posix()
        return tool_path(path)

    if wsl and not out.is_relative_to(root):
        parser.error("Windows/WSL output must be inside the checkout")
    cmd = [exe, "-mode", "batch", "-nojournal", "-log", project_path(out / "vivado.log"),
           "-source", project_path(root / "fpga/pynq/create_project.tcl"), "-tclargs", project_path(out),
           "build" if args.build else "project",
           project_path(args.board_repo) if args.board_repo else "",
           str(args.mhz), str(int(args.mul_pipe))]
    if exe.lower().endswith(".bat"):
        # cmd.exe is needed for batch launch. Reject shell metacharacters in
        # arguments rather than interpreting a path as an extra shell command.
        if any(any(ch in value for ch in '&|<>^"%!\r\n') for value in cmd):
            parser.error("Windows tool paths/arguments contain unsupported shell metacharacters")
        comspec = shutil.which("cmd.exe") or os.environ.get("COMSPEC") or "/mnt/c/Windows/System32/cmd.exe"
        if wsl:
            # Windows project-mode child runs cannot cd to UNC paths. pushd
            # gives the checkout a temporary drive letter for this invocation;
            # use relative paths so Tcl keeps that mapping for all child runs.
            network_root = subprocess.run(["wslpath", "-w", str(root)], text=True,
                                          capture_output=True, check=True).stdout.strip()
            if any(ch in network_root for ch in '&|<>^"%!\r\n'):
                parser.error("unsupported Windows checkout path")
            # Keep native Windows quoting inside a .cmd file. WSL's argv
            # quoting is not cmd.exe's command-language quoting.
            launcher = out / "launch.cmd"
            launcher.write_text(
                '@echo off\nsetlocal EnableExtensions\npushd "' + network_root + '"\n'
                'if errorlevel 1 exit /b 1\ncall ' + subprocess.list2cmdline(cmd) +
                '\nset anv32_code=%errorlevel%\npopd\nexit /b %anv32_code%\n', newline="\r\n")
            launch_path = subprocess.run(["wslpath", "-w", str(launcher)], text=True,
                                         capture_output=True, check=True).stdout.strip()
            cmd = [comspec, "/d", "/c", launch_path]
        else:
            cmd = [comspec, "/d", "/c", subprocess.list2cmdline(cmd)]
    with (out / "tool.log").open("w") as log:
        started = time.time()
        proc = subprocess.run(cmd, cwd=root, stdout=log, stderr=subprocess.STDOUT)
    # processing_system7 writes this generated report to NA/ before it has
    # an IP output directory. Keep newly generated reports with the build.
    ps_summary = root / "NA/ps7_summary.html"
    if ps_summary.is_file() and ps_summary.stat().st_mtime >= started:
        shutil.move(str(ps_summary), out / "ps7_summary.html")
        try:
            ps_summary.parent.rmdir()
        except OSError:
            pass  # preserve any other files in that directory
    if proc.returncode:
        raise SystemExit(f"Vivado failed ({proc.returncode}); see {out / 'tool.log'}")
    required = ["anv32.xpr"] + (["anv32.bit", "anv32.hwh", "anv32.xsa", "summary.json"] if args.build else [])
    if any(not (out / name).is_file() for name in required):
        raise SystemExit(f"Vivado did not produce the expected artifacts; see {out / 'tool.log'}")
    print(f"PYNQ project ready: {out / 'anv32.xpr'}")
    if args.build:
        print(f"Overlay: {out / 'anv32.bit'} and {out / 'anv32.hwh'}")


if __name__ == "__main__":
    main()
