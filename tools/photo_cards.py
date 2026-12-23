# Adds product photo cards from the app to a finished Reel.
# Usage: python3 -I photo_cards.py spec.json
# spec: {"src": "in.mp4", "out": "out.mp4",
#        "photos": {"argos": "/path/argos.jpg", ...},            # downloaded from Baget's product-photos bucket
#        "cards": [{"keys": ["tv","mg","a13"], "a": 0, "b": 2, "w": 268}, ...]}   # seconds; w = card width
# Cards sit in rows 618..983, between the headline and the chat close-up, inside Instagram's safe zone.
import sys, json, subprocess, tempfile
from PIL import Image, ImageDraw, ImageChops
S = json.load(open(sys.argv[1])); Y, H = 618, 365
def trim(im):
    im = im.convert("RGB"); bg = Image.new("RGB", im.size, (255, 255, 255))
    b = ImageChops.difference(im, bg).convert("L").point(lambda v: 255 if v > 18 else 0).getbbox()
    return im.crop(b) if b else im
def card(path, w, h):
    c = Image.new("RGBA", (w, h), (0, 0, 0, 0)); m = Image.new("L", (w, h), 0)
    ImageDraw.Draw(m).rounded_rectangle((0, 0, w - 1, h - 1), 36, fill=255)
    c.paste(Image.new("RGBA", (w, h), (255, 255, 255, 255)), (0, 0), m)
    p = trim(Image.open(path)); pad = 26; p.thumbnail((w - 2 * pad, h - 2 * pad), Image.LANCZOS)
    c.paste(p, ((w - p.width) // 2, (h - p.height) // 2))
    ImageDraw.Draw(c).rounded_rectangle((0, 0, w - 1, h - 1), 36, outline=(48, 208, 232, 255), width=5)
    return c
tmp = tempfile.mkdtemp(); args = ["ffmpeg", "-v", "error", "-y", "-i", S["src"]]; fc = []; last = "0:v"
for i, c in enumerate(S["cards"], 1):
    keys = [k for k in c["keys"] if k in S["photos"]]
    if not keys: continue
    w = c.get("w", 300); f = Image.new("RGBA", (1080, 1920), (0, 0, 0, 0)); gap = 24
    x = 500 - (len(keys) * w + (len(keys) - 1) * gap) // 2
    for k in keys: f.alpha_composite(card(S["photos"][k], w, H), (x, Y)); x += w + gap
    p = f"{tmp}/c{i}.png"; f.save(p); args += ["-loop", "1", "-i", p]
    n = len(args[args.index("-i") + 2:]) // 4
    fc.append(f"[{last}][{n}:v]overlay=0:0:shortest=1:enable='between(t,{c['a']},{c['b'] - 0.04})'[v{n}]"); last = f"v{n}"
if fc: args += ["-filter_complex", ";".join(fc), "-map", f"[{last}]"]
args += ["-an", "-c:v", "libx264", "-crf", "18", "-pix_fmt", "yuv420p", S["out"]]
subprocess.run(args, check=True); print(S["out"])
