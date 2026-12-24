#!/usr/bin/env python3
"""Play Doom on the PYNQ-Z2 from a browser on another computer.

Runs on the board. Loads the overlay and the program, then serves a page that
shows the frames and sends key events back to the core's input FIFO, so no
HDMI display or USB keyboard is needed:

    sudo -E python3 anv32_play.py doom.json --bitstream anv32.bit
    # then open http://<board address>:8000 on the PC

--replay shows a recorded frame dump instead, to try the page without a board.
The server has no authentication: use it on a trusted network only.
"""
from __future__ import annotations

import argparse
import collections
import json
import select
import socket
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

import anv32_host as ah

FRAME_BYTES = 1024 + 320 * 200
MAX_PENDING_KEYS = 256


class Game(threading.Thread):
    """The only thread that touches the hardware."""

    def __init__(self, host, console=None):
        super().__init__(daemon=True)
        self.host = host
        self.console = console or (lambda data: (sys.stdout.buffer.write(data), sys.stdout.flush()))
        self.changed = threading.Condition()
        self.sequence = 0
        self.latest = None
        self.finished = None        # reason, once the program has stopped
        self.stopping = False
        self.viewers = 0
        self.held = set()
        self.keys = collections.deque()

    def key(self, code, pressed):
        with self.changed:
            if pressed == (code in self.held):
                return              # repeat, or a release already sent
            if pressed and len(self.keys) >= MAX_PENDING_KEYS:
                return              # releases are never dropped
            (self.held.add if pressed else self.held.discard)(code)
            self.keys.append((code, pressed))

    def join_viewer(self):
        with self.changed:
            self.viewers += 1

    def leave_viewer(self):
        """Do not leave the player walking when the last page goes away."""
        with self.changed:
            self.viewers -= 1
            if self.viewers == 0:
                self.keys.extend((code, False) for code in self.held)
                self.held.clear()

    def next_frame(self, seen, timeout=1.0):
        """The newest frame after `seen`, skipping any a slow viewer missed."""
        with self.changed:
            self.changed.wait_for(lambda: self.sequence != seen or self.finished, timeout)
            return self.sequence, self.latest

    def step(self):
        """One polling round; returns whether anything happened."""
        busy = False
        while self.keys and self.host.mmio.read(ah.STATUS) & ah.KEY_SPACE:
            with self.changed:
                code, pressed = self.keys.popleft()
            self.host.send_key(code, pressed)
            busy = True
        data = self.host.console()
        if data:
            self.console(data)
            busy = True
        frame = self.host.frame()
        if frame is not None:
            with self.changed:
                self.latest = frame
                self.sequence += 1
                self.changed.notify_all()
            busy = True
        elif self.host.mmio.read(ah.STATUS) & ah.EXITED:
            raise RuntimeError(f"program exited with code {self.host.mmio.read(ah.EXIT_CODE):#x}")
        return busy

    def run(self):
        reason = "stopped"
        try:
            while not self.stopping:
                if not self.step():
                    time.sleep(0.001)
        except Exception as error:
            reason = str(error)
            print(f"\n{reason}", file=sys.stderr)
        with self.changed:
            self.finished = reason
            self.changed.notify_all()


class ReplayHost:
    """Stands in for the board: loops over a frame dump and prints the keys."""

    def __init__(self, path, fps=20):
        data = Path(path).read_bytes()
        self.frames = [data[i:i + FRAME_BYTES] for i in range(0, len(data) - FRAME_BYTES + 1, FRAME_BYTES)]
        if not self.frames:
            raise ValueError(f"no complete frame in {path}")
        self.mmio = self
        self.period = 1 / fps
        self.due = time.monotonic()
        self.index = 0

    def read(self, address):
        return ah.KEY_SPACE if address == ah.STATUS else 0

    def send_key(self, code, pressed):
        print(f"key {code:#04x} {'down' if pressed else 'up'}", flush=True)

    def console(self):
        return b""

    def frame(self):
        if time.monotonic() < self.due:
            return None
        self.due = time.monotonic() + self.period
        self.index += 1
        return self.frames[(self.index - 1) % len(self.frames)]


PAGE = """<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8"><title>Doom on anv32</title>
<meta name="viewport" content="width=device-width, initial-scale=1">
<style>
 body{margin:0;background:#161412;color:#d8d2c8;font:15px system-ui,sans-serif;text-align:center}
 canvas{display:block;margin:16px auto 8px;width:min(96vw,107vh,960px);aspect-ratio:4/3;image-rendering:pixelated;background:#000}
 button{min-width:52px;min-height:44px;margin:3px;background:#33302b;color:inherit;border:1px solid #5a544a;border-radius:6px;font:inherit;touch-action:none;user-select:none}
 button.on{background:#a33a22} p{margin:8px;color:#a49c8e}
</style></head><body>
<canvas id="screen" width="320" height="200"></canvas>
<div id="status" role="status">Connecting...</div>
<div>
 <button data-key="27">Menu</button><button data-key="13">Enter</button><button data-key="121">Y</button>
 <button data-key="172" aria-label="Turn left">&#9664;</button><button data-key="173" aria-label="Forward">&#9650;</button>
 <button data-key="175" aria-label="Back">&#9660;</button><button data-key="174" aria-label="Turn right">&#9654;</button>
 <button data-key="163">Fire</button><button data-key="162">Use</button>
</div>
<p>Arrows or WASD move, F or a click on the picture fires, Space opens doors, Shift runs, 1-7 pick a weapon, Esc opens the menu.</p>
<script>
const MAP={ArrowUp:173,ArrowDown:175,ArrowLeft:172,ArrowRight:174,KeyW:173,KeyS:175,KeyA:160,KeyD:161,
 KeyF:163,Space:162,KeyE:162,ShiftLeft:182,ShiftRight:182,Enter:13,NumpadEnter:13,Escape:27,Tab:9,Backspace:127,
 KeyY:121,KeyN:110,Minus:45,Equal:61};
for(let i=1;i<8;i++)MAP["Digit"+i]=48+i;
const canvas=document.getElementById("screen"),ctx=canvas.getContext("2d"),image=ctx.createImageData(320,200);
const rgba=new Uint32Array(image.data.buffer),statusLine=document.getElementById("status");
// Several inputs can hold one Doom key (W and the arrow): count them.
const holders=new Map();let queue=[],sending=false;
async function flush(){
 if(sending)return;sending=true;
 while(queue.length){const batch=queue.splice(0,64);
  try{await fetch("/keys",{method:"POST",headers:{"Content-Type":"application/json"},body:JSON.stringify(batch)});}catch(e){}}
 sending=false;}
function hold(code,source,down){
 const set=holders.get(code)||new Set();holders.set(code,set);
 const before=set.size;down?set.add(source):set.delete(source);
 if((before===0)!==(set.size===0)){queue.push([code,down]);flush();}}
function releaseAll(){for(const [code,set] of holders)if(set.size){set.clear();queue.push([code,false]);}flush();
 document.querySelectorAll("button.on").forEach(b=>b.classList.remove("on"));}
addEventListener("keydown",e=>{if(!(e.code in MAP)||e.ctrlKey||e.metaKey||e.altKey)return;e.preventDefault();if(!e.repeat)hold(MAP[e.code],e.code,true);});
addEventListener("keyup",e=>{if(e.code in MAP){e.preventDefault();hold(MAP[e.code],e.code,false);}});
addEventListener("blur",releaseAll);document.addEventListener("visibilitychange",()=>{if(document.hidden)releaseAll();});
function pointer(el,code){
 const set=down=>e=>{e.preventDefault();if(down)el.setPointerCapture(e.pointerId);el.classList.toggle("on",down);hold(code,el,down);};
 el.addEventListener("pointerdown",set(true));for(const t of["pointerup","pointercancel"])el.addEventListener(t,set(false));}
document.querySelectorAll("button").forEach(b=>{b.tabIndex=-1;pointer(b,+b.dataset.key);});pointer(canvas,163);
const SIZE=1024+64000,record=new Uint8Array(SIZE);let shown=0;
function draw(){
 const pal=new Uint32Array(256);
 for(let i=0;i<256;i++)pal[i]=0xff000000|record[4*i]<<16|record[4*i+1]<<8|record[4*i+2];
 for(let i=0;i<64000;i++)rgba[i]=pal[record[1024+i]];
 ctx.putImageData(image,0,0);shown++;}
setInterval(()=>{if(shown)statusLine.textContent=shown+" frames/s";shown=0;},1000);
(async function connect(){
 try{const reader=(await fetch("/frames")).body.getReader();let fill=0;
  statusLine.textContent="Connected, waiting for the first frame";
  for(;;){const {value,done}=await reader.read();if(done)break;
   for(let at=0;at<value.length;){const n=Math.min(SIZE-fill,value.length-at);
    record.set(value.subarray(at,at+n),fill);fill+=n;at+=n;if(fill===SIZE){draw();fill=0;}}}
 }catch(e){}
 releaseAll();shown=0;statusLine.textContent="Disconnected, retrying...";setTimeout(connect,1000);
})();
</script></body></html>
"""


# For a picture on HDMI: the same page as a key pad
KEYS_PAGE = (PAGE.replace("<title>Doom on anv32</title>", "<title>Doom keys for anv32</title>")
             .replace("</style>", " canvas{display:none} body{padding-top:15vh}</style>")
             .replace("Connected, waiting for the first frame", "Connected. Keep this page focused and watch the HDMI screen.")
             .replace("F or a click on the picture fires", "F fires"))


def make_handler(game, page=PAGE):
    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *args):
            pass

        def reply(self, code, body=b"", kind="text/plain"):
            self.send_response(code)
            self.send_header("Content-Type", kind)
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def do_GET(self):
            if self.path == "/":
                self.reply(200, page.encode(), "text/html; charset=utf-8")
            elif self.path == "/frames":
                self.stream()
            else:
                self.reply(404)

        def closed(self):
            """Whether the viewer has gone, even while there is no frame to send."""
            if not select.select([self.connection], [], [], 0)[0]:
                return False
            return not self.connection.recv(1, socket.MSG_PEEK)

        def stream(self):
            # A small send buffer keeps a slow link from queueing old frames.
            self.connection.setsockopt(socket.SOL_SOCKET, socket.SO_SNDBUF, 2 * FRAME_BYTES)
            self.connection.settimeout(10)
            self.send_response(200)
            self.send_header("Content-Type", "application/octet-stream")
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            game.join_viewer()
            seen = 0
            try:
                while not game.finished and not self.closed():
                    sequence, frame = game.next_frame(seen)
                    if sequence != seen:
                        self.wfile.write(frame)
                        seen = sequence
            except OSError:
                pass                # the page was closed
            finally:
                game.leave_viewer()

        def do_POST(self):
            # Requiring JSON makes browsers refuse posts from other sites.
            try:
                size = int(self.headers.get("Content-Length", ""))
            except ValueError:
                size = -1
            if self.path != "/keys" or self.headers.get("Content-Type") != "application/json" or not 0 < size <= 4096:
                return self.reply(400)
            try:
                events = [(code, pressed) for code, pressed in json.loads(self.rfile.read(size))]
                if not all(type(code) is int and 0 < code < 256 and type(pressed) is bool
                           for code, pressed in events):
                    raise ValueError
            except (ValueError, TypeError):
                return self.reply(400)
            for code, pressed in events:
                game.key(code, pressed)
            self.reply(204)

    return Handler


def serve(game, address, port, page=PAGE):
    server = ThreadingHTTPServer((address, port), make_handler(game, page))
    server.daemon_threads = True
    game.start()
    name = "localhost" if address == "127.0.0.1" else "<this machine>"
    print(f"Open http://{name}:{server.server_address[1]} in a browser; Ctrl-C stops.", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()
        game.stopping = True
        game.join()


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("manifest", type=Path, nargs="?", help="doom.json written by run_doom_sim.py")
    parser.add_argument("--bitstream", type=Path, help="overlay to load first (the .hwh must be next to it)")
    parser.add_argument("--mmio-base", type=lambda v: int(v, 0), default=0x43C00000)
    parser.add_argument("--replay", type=Path, help="show this frame dump instead of using a board")
    parser.add_argument("--address", default="0.0.0.0")
    parser.add_argument("--port", type=int, default=8000)
    args = parser.parse_args()
    if bool(args.manifest) == bool(args.replay):
        parser.error("give a manifest, or --replay")
    if args.replay:
        serve(Game(ReplayHost(args.replay)), args.address, args.port)
        return

    from pynq import MMIO, Overlay, allocate
    memory_bytes = json.loads(args.manifest.read_text())["memory_bytes"]
    if not isinstance(memory_bytes, int) or not 0 < memory_bytes <= 0x10000000:
        parser.error("invalid image memory size")
    if args.bitstream:
        Overlay(str(args.bitstream.resolve()))
    buffer = allocate(shape=(memory_bytes,), dtype="u1")
    host = None
    try:
        host = ah.Host(MMIO(args.mmio_base, 4096), buffer)
        host.load(args.manifest)
        host.start()
        serve(Game(host), args.address, args.port)
    finally:
        if host is not None and host.owns_device:
            ah.drain_and_free(host, buffer)
        else:
            buffer.freebuffer()


if __name__ == "__main__":
    main()
