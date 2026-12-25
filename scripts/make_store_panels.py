"""Store pictures from the "Store screenshots" workflow's raw screens: a headline over a phone, on a flat brand color.
   python3 scripts/make_store_panels.py <ios screens> <android screens> <out>
   Writes <out>/ios (1320x2868), <out>/play (1080x1920), <out>/web (600 wide) and an overview of each."""
from PIL import Image, ImageDraw, ImageFont
import os, sys

HEAD = os.path.join(os.path.dirname(__file__), "..", "Baget", "Fonts", "BricolageGrotesque-Bold.ttf")
NAVY, BLUE, CYAN, WHITE = (7, 14, 25), (43, 60, 245), (56, 211, 232), (255, 255, 255)

PANELS = [
    ("1-today",    ["Your personal", "shopper"], "AI scouts search the web for you", BLUE),
    ("2-finds",    ["Finds you’d never", "have found"], "Real products from real stores", CYAN),
    ("3-describe", ["Say what", "you’re into"], "In your own words. Scouts take it from there", BLUE),
    ("4-find",     ["See why it’s", "worth a look"], "What it is, who makes it and what it costs", CYAN),
    ("5-texts",    ["They text you", "the good ones"], "So you never have to go looking", BLUE),
    ("6-squad",    ["A scout for", "everything you love"], "Fragrance, watches, sneakers, home and more", CYAN),
]

def font(size, weight=700):
    return ImageFont.truetype(HEAD, size)

def rounded(im, r):
    k = 3
    m = Image.new("L", (im.width * k, im.height * k), 0)
    ImageDraw.Draw(m).rounded_rectangle((0, 0, im.width * k - 1, im.height * k - 1), r * k, fill=255)
    out = im.convert("RGBA"); out.putalpha(m.resize(im.size, Image.LANCZOS)); return out

def fit(d, lines, size, width):
    while max(d.textlength(l, font=font(size)) for l in lines) > width: size -= 2
    return font(size), size

def make(src, out, W, H, phone, radius, lines, tagline, color):
    bg = Image.new("RGB", (W, H), color); d = ImageDraw.Draw(bg)
    ink = WHITE if color == BLUE else NAVY
    hf, size = fit(d, lines, int(W * 0.108), W * 0.86)
    y = int(H * 0.055)
    for l in lines:
        d.text((W / 2, y), l, font=hf, fill=ink, anchor="ma"); y += int(size * 1.08)
    sf, ss = fit(d, [tagline], int(W * 0.04), W * 0.86)
    y += int(W * 0.022)
    d.text((W / 2, y), tagline, font=sf, fill=ink, anchor="ma")
    shot = tidy_status(src) if W == 1080 else Image.open(src).convert("RGB")
    pw = int(W * phone); shot = shot.resize((pw, round(shot.height * pw / shot.width)), Image.LANCZOS)
    bez = int(W * 0.015); r = int(pw * radius)
    frame = rounded(Image.new("RGB", (pw + 2 * bez, shot.height + 2 * bez), NAVY), r + bez)
    frame.alpha_composite(rounded(shot, r), (bez, bez))
    bg.paste(frame, ((W - frame.width) // 2, y + ss + int(W * 0.06)), frame)
    bg.save(out)

def tidy_status(path):
    """The emulator puts the clock in the corner and shows wifi twice; move the clock in and drop the extra sign."""
    im = Image.open(path).convert("RGB"); box = (0, 40, 110, 100)
    clock = im.crop(box); im.paste(im.crop((300, 40, 410, 100)), box); im.paste(clock, (50, 40))
    im.paste(im.crop((600, 40, 648, 100)), (840, 40)); return im

def main(ios, android, out):
    for kind in ("ios", "play", "web"): os.makedirs(f"{out}/{kind}", exist_ok=True)
    for name, lines, tag, color in PANELS:
        a, b = f"{ios}/{name}.png", f"{android}/{name}.png"
        if os.path.exists(a):
            make(a, f"{out}/ios/{name}.png", 1320, 2868, 0.82, 0.125, lines, tag, color)
            s = Image.open(a).convert("RGB"); s.resize((600, round(s.height * 600 / s.width)), Image.LANCZOS).save(f"{out}/web/{name}.webp", quality=86)
        if os.path.exists(b): make(b, f"{out}/play/{name}.png", 1080, 1920, 0.74, 0.07, lines, tag, color)
    for kind, h in (("ios", 956), ("play", 780)):
        ims = [Image.open(f"{out}/{kind}/{p[0]}.png") for p in PANELS if os.path.exists(f"{out}/{kind}/{p[0]}.png")]
        if not ims: continue
        ims = [i.resize((round(i.width * h / i.height), h), Image.LANCZOS) for i in ims]
        w = ims[0].width; sheet = Image.new("RGB", (3 * w + 40, 2 * h + 20), (235, 235, 235))
        for i, im in enumerate(ims): sheet.paste(im, ((i % 3) * (w + 20), (i // 3) * (h + 20)))
        sheet.save(f"{out}/overview-{kind}.png")

main(*sys.argv[1:4])
