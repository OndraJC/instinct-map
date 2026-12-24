"""Record ../docs/demo.gif: run the tour (build.sh -a tour, AutoPlay.mc) in the simulator, press its buttons and
grab the watch from the screen, then join the frames with their real timing and mark each pressed button.

    python3 tools/record_tour.py [out.gif]     (from watch/; default ../docs/demo.gif)

Needs: Hyprland (hyprctl sends the keys to the simulator window, grim grabs it), ffmpeg, Pillow, the local backend
(android/build.sh -d) with a trip-demo.gpx of your own active, and the simulator's Instinct 2 with more memory for the autoplay
code (README.md, "Recording the demo GIF"). A frame is grabbed only while the simulator's workspace is shown and
no floating window covers the watch: grim takes whatever is on the screen there.
"""
import json
import os
import re
import shutil
import subprocess as sp
import sys
import tempfile
import threading
import time

from PIL import Image, ImageDraw, ImageFont

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, "..", "docs", "demo.gif"))
SDK = open(os.path.expanduser("~/.Garmin/ConnectIQ/current-sdk.cfg")).read().strip()
DEVICE = os.path.expanduser("~/.Garmin/ConnectIQ/Devices/instinct2")
APP_DATA = "/tmp/com.garmin.connectiq/GARMIN/APPS/DATA"  # the simulator's Storage of the app
LOG = os.path.join(HERE, "bin", "sim.log")
KEYS = {"up": "Up", "down": "Down", "enter": "Return", "back": "Escape"}  # the simulator's keyboard
LABEL = {"enter": "START", "up": "UP", "down": "DOWN", "back": "BACK", "menu": "hold UP: menu"}
BUTTON = {"enter": "enter", "up": "up", "down": "down", "back": "esc", "menu": "up"}  # simulator.json key ids
W, H = 384, 507  # the watch image; the simulator window has it 35 px below its top


def hypr(*a):
    return json.loads(sp.check_output(["hyprctl", *a, "-j"]))


def key(name):
    sp.run(["hyprctl", "dispatch", 'hl.dsp.send_shortcut({ mods = "", key = "%s", window = "class:simulator" })' % name],
           stdout=sp.DEVNULL)


def watch_geometry():
    """the watch's place on the screen, or None while it cannot be seen"""
    cl = hypr("clients")
    c = [c for c in cl if c["class"] == "simulator"]
    if not c:
        return None
    c = c[0]
    ws, x, y = c["workspace"]["id"], c["at"][0], c["at"][1] + 35
    shown = any(m["activeWorkspace"]["id"] == ws and not m["specialWorkspace"].get("name") for m in hypr("monitors"))
    over = any(o is not c and o.get("workspace", {}).get("id") == ws and not o.get("hidden") and (
        o["fullscreen"] or o["floating"] and o["at"][0] < x + W and o["at"][0] + o["size"][0] > x
        and o["at"][1] < y + H and o["at"][1] + o["size"][1] > y) for o in cl)
    return None if not shown or over else f"{x},{y} {W}x{H}"


def log_text():
    try:
        return open(LOG, "rb").read().decode("utf-8", "replace")
    except FileNotFoundError:
        return ""


def main():
    frames = tempfile.mkdtemp(prefix="tour-")
    sp.run(["pkill", "-f", "[m]onkeybrains"])
    sp.run(["pkill", "-f", SDK + "/bin/[s]imulator"])
    time.sleep(2)
    for f in os.listdir(APP_DATA) if os.path.isdir(APP_DATA) else []:
        if f.startswith("INSTINCTMAP."):
            os.remove(os.path.join(APP_DATA, f))  # empty Storage: the mode menu opens on Run
    os.makedirs(os.path.dirname(LOG), exist_ok=True)
    open(LOG, "w").close()
    run = sp.Popen(["./build.sh", "-a", "tour"], cwd=HERE, env=dict(os.environ, AP_MAX_S="90"),
                   stdout=sp.DEVNULL, stderr=sp.DEVNULL)
    events = []  # (ms, what)
    done = threading.Event()

    def driver():  # the script's "key" lines pressed in the simulator, every line's time noted
        seen, woke = 0, False
        while not done.is_set():
            lines = log_text().splitlines()
            for l in lines[seen:]:
                ms = int(time.time() * 1000)
                m = re.match(r"AP \d+ (key (\w+)|menu|done)$", l)
                if l.startswith("AP ") and not woke:
                    key("Shift_L")  # the simulator ignores the first key it is sent: one it does not use
                    woke = True
                if m and m.group(2):
                    key(KEYS[m.group(2)])
                    events.append((ms, m.group(2)))
                elif m:
                    events.append((ms, m.group(1)))
                if "AP DONE" in l or "Encountered an app crash" in l:
                    done.set()
            seen = len(lines)
            time.sleep(0.02)

    threading.Thread(target=driver, daemon=True).start()
    skipped = 0
    while not done.is_set() and run.poll() is None:
        geo = watch_geometry()
        if geo:
            sp.run(["grim", "-g", geo, f"{frames}/{int(time.time() * 1000)}.png"])
        else:
            skipped += 1
            time.sleep(0.1)
        time.sleep(0.03)
    run.wait()
    if "Encountered an app crash" in log_text() or not any(w == "done" for _, w in events):
        sys.exit("the tour did not finish: see bin/sim.log")
    compose(frames, events, skipped)
    shutil.rmtree(frames)


def compose(frames, events, skipped):
    keys = {k["id"]: k["location"] for k in json.load(open(os.path.join(DEVICE, "simulator.json")))["keys"]}
    font = ImageFont.truetype(sp.check_output(["fc-match", "-f", "%{file}", "sans:bold"]).decode(), 17)
    marks = []  # (from ms, to ms, button): a press shown 0.65 s, the hold for the menu 0.7 s
    for ms, w in events:
        if w == "menu":
            marks.append((ms - 400, ms + 300, w))
        elif w != "done":
            marks.append((ms - 50, ms + 600, w))
    first = next(ms for ms, w in events if w != "done") - 1500
    last = next(ms for ms, w in events if w == "done")
    sel = sorted(t for t in (int(f[:-4]) for f in os.listdir(frames) if f.endswith(".png")) if first <= t <= last)
    for t in sel:
        im = Image.open(f"{frames}/{t}.png").convert("RGBA")
        ov = Image.new("RGBA", im.size, (0, 0, 0, 0))
        d = ImageDraw.Draw(ov)
        for _, _, w in [m for m in marks if m[0] <= t <= m[1]][-1:]:  # only the latest press
            b = keys[BUTTON[w]]
            d.rounded_rectangle([b["x"] - 3, b["y"] + 6, b["x"] + b["width"] + 3, b["y"] + b["height"] - 6], 12,
                                fill=(255, 90, 0, 150), outline=(255, 60, 0, 255), width=3)
            tw = d.textlength(LABEL[w], font=font)
            x, y = (im.width - tw) / 2, 452
            d.rounded_rectangle([x - 10, y - 5, x + tw + 10, y + 24], 8, fill=(0, 0, 0, 200))
            d.text((x, y), LABEL[w], font=font, fill=(255, 255, 255, 255))
        Image.alpha_composite(im, ov).convert("RGB").save(f"{frames}/{t}.png")
    with open(f"{frames}/list.txt", "w") as f:
        for a, b in zip(sel, sel[1:]):
            f.write(f"file '{frames}/{a}.png'\nduration {(b - a) / 1000:.3f}\n")
        f.write(f"file '{frames}/{sel[-1]}.png'\nduration 1.5\nfile '{frames}/{sel[-1]}.png'\n")
    sp.run(["ffmpeg", "-loglevel", "error", "-y", "-f", "concat", "-safe", "0", "-i", f"{frames}/list.txt", "-vf",
            "crop=384:503:0:0,fps=12,split[a][b];[a]palettegen=max_colors=64:stats_mode=diff[p];"
            "[b][p]paletteuse=dither=none:diff_mode=rectangle", "-loop", "0", OUT], check=True)
    print(f"{OUT}: {len(sel)} frames, {(sel[-1] - sel[0]) / 1000:.1f} s; {skipped} grabs skipped (not visible)")


if __name__ == "__main__":
    main()
