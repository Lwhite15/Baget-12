"""Builds a Reel from a JSON spec. Usage: python3 build.py spec.json

{"src": "footage/demo.mp4", "out": "out/reel.mp4", "segments": [
  {"type": "title", "big": "DAY 1", "l1": "All my AI scout knew:", "l2": "“Citrus. Woody.”", "dur": 2.8},
  {"type": "phone", "a": 258, "b": 276, "speed": 4, "l1": "I asked my AI shopper", "l2": "to roast my taste"},
  {"type": "zoom", "a": 277.5, "b": 281.5, "y0": 360, "h": 900, "l1": "It did not hold back", "l2": "",
   "hl": [880, 1167], "badge": 5, "blur": [1260, 1330], "speed": 1},
  {"type": "vs", "typed": 621, "send": 623, "reply": 636, "me_l1": "I spent an hour shopping", "me_l2": "for a coffee table",
   "done_l1": "My AI scout: {s} seconds.", "done_l2": "And it knew my taste", "tabs": ["coffee table", "..."]},
  {"type": "end", "line": "AI scouts find it. You decide."}]}

Times are seconds on the recording's timeline as scan.py prints them; y0/h/hl/blur are rows of the full-size recording
(1206x2622). Every caption must describe what is on screen while it shows."""
import json, os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import rl
from rl import *

spec = json.load(open(sys.argv[1]))
src, out = spec["src"], spec["out"]
os.makedirs(os.path.dirname(os.path.abspath(out)), exist_ok=True)

def badge(rank):
    def f(im, d):
        r = 86; cx, cy = ZX + 70, rl.ZY_CUR - 10
        d.ellipse((cx - r, cy - r, cx + r, cy + r), fill=BLUE, outline=WHITE, width=6)
        fb = font("InterDisplay-Black.otf", 92); t = f"#{rank}"
        d.text((cx - d.textlength(t, font=fb) / 2, cy - 58), t, font=fb, fill=WHITE)
    return f

files = []
for s in spec["segments"]:
    t = s["type"]
    if t == "title":
        card = bg().convert("RGBA"); d = ImageDraw.Draw(card); y = 620
        if s.get("big"):
            fb = font("InterDisplay-Black.otf", 150)
            d.text(((W - d.textlength(s["big"], font=fb)) / 2, 560), s["big"], font=fb, fill=MUTED); y = 790
        text_block(d, [s.get("l1", ""), s.get("l2", "")], y, size=76)
        files.append(still_clip(card, s.get("dur", 2.6)))
    elif t == "phone":
        files.append(phone_clip(src, s["a"], s["b"], s.get("speed", 1), s.get("l1", ""), s.get("l2", "")))
    elif t == "zoom":
        files.append(zoom_clip(src, s["a"], s["b"], s["y0"], s["h"], s.get("l1", ""), s.get("l2", ""),
                               badge(s["badge"]) if s.get("badge") else None, s.get("speed", 1.0),
                               hl=tuple(s["hl"]) if s.get("hl") else None, blur=tuple(s["blur"]) if s.get("blur") else None))
    elif t == "vs":
        from vs import vs_clip
        files.append(vs_clip(src, s))
    elif t == "end":
        files.append(end_card(s.get("line", "AI scouts find it. You decide.")))
    else:
        sys.exit(f"unknown segment type {t}")
print(out, round(concat(files, out), 1), "seconds")
