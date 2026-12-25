"""'Shot on my monitor' Reel: an iMessage story, app footage and finds played on a desk monitor, handheld feel."""
import sys, os, math, random, subprocess, tempfile
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))  # rl.py: fonts and colours
# Inputs (recording, product photos from the Photo fetch workflow's "photos" branch) are set in the timeline below.
from rl import font, NAVY, BLUE, CYAN, WHITE, MUTED
from PIL import Image, ImageDraw, ImageFilter, ImageChops

W, H, FPS = 1080, 1920, 30
SW, SH = 860, 590                     # monitor screen content size
OUT = sys.argv[1]
TMP = tempfile.mkdtemp()
random.seed(7)

# ---------- room ----------
def room():
    im = Image.new("RGB", (W, H), (34, 30, 30)); d = ImageDraw.Draw(im)
    for y in range(H):                  # warm wall falling to dark
        t = y / H; c = (int(70 - 40 * t), int(60 - 36 * t), int(58 - 34 * t)); d.line((0, y, W, y), fill=c)
    # desk
    for y in range(1330, H):
        t = (y - 1330) / (H - 1330); d.line((0, y, W, y), fill=(int(96 - 40 * t), int(68 - 30 * t), int(48 - 22 * t)))
    for k in range(40):                 # wood grain
        y = random.randint(1340, H); d.line((0, y, W, y + random.randint(-8, 8)), fill=(80, 56, 40), width=1)
    # speakers
    for x in (-40, W - 130):
        d.rounded_rectangle((x, 700, x + 170, 1330), 18, fill=(18, 18, 20))
        d.ellipse((x + 40, 1060, x + 130, 1150), fill=(40, 40, 44)); d.ellipse((x + 60, 1080, x + 110, 1130), fill=(12, 12, 14))
    # monitor stand
    d.polygon([(500, 1200), (560, 1200), (590, 1345), (470, 1345)], fill=(22, 22, 24))
    d.rounded_rectangle((380, 1330, 680, 1352), 8, fill=(26, 26, 28))
    # mouse pad + mouse
    d.rounded_rectangle((640, 1480, 1080, 1800), 26, fill=(16, 16, 18))
    d.ellipse((800, 1580, 880, 1700), fill=(32, 32, 36))
    v = Image.new("L", (W, H), 0); ImageDraw.Draw(v).ellipse((-300, -200, W + 300, H + 200), fill=255)
    v = v.filter(ImageFilter.GaussianBlur(220))
    im = Image.composite(im, Image.new("RGB", (W, H), (8, 6, 6)), v)
    return im

def keyboard(col):
    kb = Image.new("RGBA", (W, H), (0, 0, 0, 0)); d = ImageDraw.Draw(kb)
    x0, y0 = 30, 1470
    d.rounded_rectangle((x0, y0, x0 + 560, y0 + 230), 20, fill=(14, 14, 16))
    glow = Image.new("RGBA", (W, H), (0, 0, 0, 0)); g = ImageDraw.Draw(glow)
    for r in range(5):
        for c in range(13):
            kx, ky = x0 + 18 + c * 41, y0 + 18 + r * 41
            g.rounded_rectangle((kx - 2, ky - 2, kx + 36, ky + 36), 8, fill=col + (255,))
            d.rounded_rectangle((kx + 3, ky + 3, kx + 31, ky + 31), 5, fill=tuple(int(v * 0.45) for v in col) + (255,))
            d.rounded_rectangle((kx + 12, ky + 12, kx + 20, ky + 15), 2, fill=col + (255,))
    glow = glow.filter(ImageFilter.GaussianBlur(9))
    out = Image.new("RGBA", (W, H), (0, 0, 0, 0)); out.alpha_composite(glow); out.alpha_composite(kb)
    return out

ROOM = room().convert("RGBA")
KB = {}

def frame(screen, kcol, t, caption="bro it knows my taste"):
    """screen: SWxSH RGB image. t: seconds (for handheld drift)."""
    im = ROOM.copy()
    if kcol not in KB: KB[kcol] = keyboard(kcol)
    im.alpha_composite(KB[kcol])
    # monitor
    mx, my = 500 - (SW + 36) // 2, 560
    mon = Image.new("RGBA", (SW + 36, SH + 44), (0, 0, 0, 0)); md = ImageDraw.Draw(mon)
    md.rounded_rectangle((0, 0, SW + 35, SH + 43), 18, fill=(10, 10, 12))
    mon.paste(screen.convert("RGBA"), (18, 18))
    # screen glow on the wall
    glow = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    avg = screen.resize((1, 1)).getpixel((0, 0))
    ImageDraw.Draw(glow).ellipse((mx - 160, my - 160, mx + SW + 200, my + SH + 200), fill=tuple(avg) + (70,))
    im.alpha_composite(glow.filter(ImageFilter.GaussianBlur(90)))
    im.alpha_composite(mon, (mx, my))
    # top caption (inside the safe zone)
    d = ImageDraw.Draw(im); f = font("InterDisplay-Bold.otf", 58)
    tw = d.textlength(caption, font=f); cx = 500 - tw / 2
    d.text((cx + 3, 283), caption, font=f, fill=(0, 0, 0, 160)); d.text((cx, 280), caption, font=f, fill=WHITE)
    # handheld: slow push + small drift and tilt
    s = 1.04 + 0.01 * math.sin(t * 0.7)
    dx = 7 * math.sin(t * 1.3) + 3 * math.sin(t * 3.1); dy = 6 * math.cos(t * 1.1) + 2 * math.sin(t * 2.7)
    ang = 0.5 * math.sin(t * 0.9)
    big = im.resize((int(W * s), int(H * s)), Image.BILINEAR).rotate(ang, resample=Image.BILINEAR)
    ox, oy = (big.width - W) / 2 + dx, (big.height - H) / 2 + dy
    return big.crop((int(ox), int(oy), int(ox) + W, int(oy) + H)).convert("RGB")

# ---------- screens ----------
def imessage(msgs, shown, typing=False, pop=1.0, heart=None):
    """msgs: [(side, text)], side 'me' or 'them'. shown: how many are visible."""
    sc = Image.new("RGB", (SW, SH), (246, 246, 248)); d = ImageDraw.Draw(sc)
    f = font("Inter-Medium.otf", 34); pad = 20
    items = []
    for i, (side, txt) in enumerate(msgs[:shown]):
        tw = d.textlength(txt, font=f); bw = min(SW - 220, tw + 2 * pad + 4)
        lines = []; cur = ""
        for w_ in txt.split():
            t2 = (cur + " " + w_).strip()
            if d.textlength(t2, font=f) > bw - 2 * pad and cur: lines.append(cur); cur = w_
            else: cur = t2
        lines.append(cur); bh = len(lines) * 44 + 22
        items.append((side, lines, bw, bh))
    # stack from the bottom, above the input bar
    y = SH - 96 - (54 if typing else 0)
    pos = []
    for side, lines, bw, bh in reversed(items):
        y -= bh; pos.append(y); y -= 12
    pos = list(reversed(pos))
    for k, ((side, lines, bw, bh), y0) in enumerate(zip(items, pos)):
        last = k == len(items) - 1; sc_ = pop if last else 1.0
        x0 = SW - 36 - bw if side == "me" else 36
        if sc_ < 1:
            ccx, ccy = x0 + bw / 2, y0 + bh / 2; bw2, bh2 = bw * sc_, bh * sc_
            box = (ccx - bw2 / 2, ccy - bh2 / 2, ccx + bw2 / 2, ccy + bh2 / 2)
        else: box = (x0, y0, x0 + bw, y0 + bh)
        d.rounded_rectangle(box, 26, fill=(10, 132, 255) if side == "me" else (229, 229, 234))
        if sc_ > 0.85:
            for j, l in enumerate(lines):
                d.text((x0 + pad, y0 + 9 + j * 44), l, font=f, fill=WHITE if side == "me" else (20, 20, 22))
        if heart is not None and k == heart:
            hx, hy = (x0 - 12 if side == "them" else x0 - 20), y0 - 22
            hx = x0 + bw - 20 if side == "them" else x0 - 20
            d.ellipse((hx - 22, hy - 22, hx + 22, hy + 22), fill=(229, 229, 234), outline=WHITE, width=3)
            fh = font("InterDisplay-Black.otf", 30); d.text((hx - 11, hy - 19), "\u2665", font=fh, fill=(255, 59, 92))
    if typing:
        d.rounded_rectangle((36, SH - 140, 136, SH - 96), 22, fill=(229, 229, 234))
        for k in range(3): d.ellipse((58 + k * 24, SH - 124, 70 + k * 24, SH - 112), fill=(150, 150, 156))
    d.rounded_rectangle((90, SH - 70, SW - 30, SH - 24), 23, outline=(205, 205, 210), width=2, fill=WHITE)
    d.text((112, SH - 63), "iMessage", font=font("Inter-Medium.otf", 26), fill=(170, 170, 176))
    d.ellipse((30, SH - 66, 70, SH - 26), fill=(229, 229, 234)); d.text((41, SH - 68), "+", font=font("Inter-Medium.otf", 34), fill=(120, 120, 126))
    return sc

def word(txt, bgc=(36, 52, 240), sub=None, scale=1.0):
    sc = Image.new("RGB", (SW, SH), bgc); d = ImageDraw.Draw(sc)
    f = font("InterDisplay-Black.otf", int(150 * scale)); tw = d.textlength(txt, font=f)
    if sub:
        fs = font("InterDisplay-Bold.otf", 46); d.text(((SW - d.textlength(sub, font=fs)) / 2, 170), sub, font=fs, fill=WHITE)
    d.text(((SW - tw) / 2, SH / 2 - 95 * scale + (40 if sub else 0)), txt, font=f, fill=WHITE)
    return sc

def trim(im):
    im = im.convert("RGB"); bgc = Image.new("RGB", im.size, (255, 255, 255))
    b = ImageChops.difference(im, bgc).convert("L").point(lambda v: 255 if v > 22 else 0).getbbox()
    return im.crop(b) if b else im

def find_screen(photo, brand, name, quote, date, t):
    sc = Image.new("RGB", (SW, SH), (14, 22, 40)); d = ImageDraw.Draw(sc)
    g = Image.new("RGB", (SW, SH), (14, 22, 40)); ImageDraw.Draw(g).ellipse((-200, -260, 520, 460), fill=(40, 60, 230))
    sc = Image.blend(sc, g.filter(ImageFilter.GaussianBlur(120)), 0.8); d = ImageDraw.Draw(sc)
    card = Image.new("RGB", (390, 390), WHITE); p = trim(Image.open(photo)); s = 1.0 + 0.05 * t
    r = min(340 * s / p.width, 300 * s / p.height); p = p.resize((int(p.width * r), int(p.height * r)), Image.LANCZOS)
    card.paste(p, ((390 - p.width) // 2, (390 - p.height) // 2))
    m = Image.new("L", (390, 390), 0); ImageDraw.Draw(m).rounded_rectangle((0, 0, 389, 389), 30, fill=255)
    sc.paste(card, (40, 105), m)
    x = 462; fb = font("InterDisplay-ExtraBold.otf", 44); fn = font("Inter-Medium.otf", 28); fq = font("InterDisplay-Bold.otf", 32)
    d.text((x, 112), "Sneaker Scout found", font=font("Inter-Medium.otf", 24), fill=CYAN)
    y = 150
    for l in wrapw(d, brand, fb, SW - x - 34): d.text((x, y), l, font=fb, fill=WHITE); y += 52
    for l in wrapw(d, name, fn, SW - x - 34): d.text((x, y + 4), l, font=fn, fill=MUTED); y += 36
    y += 26
    for l in wrapw(d, "\u201c" + quote + "\u201d", fq, SW - x - 34): d.text((x, y), l, font=fq, fill=CYAN); y += 42
    d.text((x, y + 18), date, font=font("Inter-Medium.otf", 24), fill=MUTED)
    return sc

def wrapw(d, text, f, width):
    out, cur = [], ""
    for w_ in text.split():
        t2 = (cur + " " + w_).strip()
        if d.textlength(t2, font=f) > width and cur: out.append(cur); cur = w_
        else: cur = t2
    return out + [cur]

def logo_screen(t):
    sc = Image.new("RGB", (SW, SH), (246, 240, 226)); d = ImageDraw.Draw(sc)
    a = min(1, t / 0.4); s = int(170 * (0.7 + 0.3 * a))
    lg = Image.new("RGBA", (s, s)); ld = ImageDraw.Draw(lg); ld.rounded_rectangle((0, 0, s - 1, s - 1), int(s * 0.23), fill=BLUE)
    lf = font("InterDisplay-Black.otf", int(s * 0.77)); ld.text(((s - ld.textlength("b", font=lf)) / 2, 0), "b", font=lf, fill=WHITE)
    sc.paste(lg, ((SW - s) // 2, 120 + (170 - s) // 2), lg)
    if t > 0.3:
        for txt, ff_, sz, col, y in [("Baget", "InterDisplay-ExtraBold.otf", 80, (16, 18, 30), 320),
                                     ("Scouts that learn your taste.", "InterDisplay-Bold.otf", 40, BLUE, 420),
                                     ("Free on the App Store & Google Play", "Inter-Medium.otf", 30, (90, 96, 110), 480)]:
            f = font(ff_, sz); d.text(((SW - d.textlength(txt, font=f)) / 2, y), txt, font=f, fill=col)
    return sc

def footage_frames(src, a, b, box, n):
    """n frames from the recording between a and b, cropped to box (x, y, w, h) and fitted to the screen."""
    x, y, w, h = box; d = tempfile.mkdtemp(dir=TMP)
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-ss", str(a), "-t", str(b - a), "-i", src, "-vf",
                    f"fps={n / (b - a):.4f},crop={w}:{h}:{x}:{y},scale={SW}:{SH}", f"{d}/%04d.png"], check=True)
    fs = sorted(os.listdir(d)); return [Image.open(f"{d}/{f}").convert("RGB") for f in fs][:n]

# ---------- timeline ----------
FD = tempfile.mkdtemp(dir=TMP); COUNT = [0]
def add(screen_fn, dur, kcol, cap="bro it knows my taste"):
    n = int(round(dur * FPS)); base = COUNT[0]
    for i in range(n):
        frame(screen_fn(i, n), kcol, (base + i) / FPS, cap).save(f"{FD}/{base + i:05d}.png", compress_level=1)
    COUNT[0] += n

PURPLE, RED, YELLOW, GREEN, BLUEK, PINK = (150, 70, 255), (255, 50, 50), (255, 200, 40), (40, 230, 90), (40, 110, 255), (255, 80, 200)

# 1. hook: the scout's own page in the app (Dec 24 recording): its taste chips
FOOT = footage_frames("/tmp/claude-0/r/today.mp4", 76.0, 78.2, (0, 1060, 1206, 804), int(2.2 * FPS))
add(lambda i, n: FOOT[min(i, len(FOOT) - 1)], 2.2, PURPLE)

# 2. the texts
T1 = [("them", "where do u even find ur shoes"), ("me", "my scout finds them"), ("them", "ur what"),
      ("me", "AI scout on Baget. it's been hunting for me since dec 8"), ("them", "so it just sends u sambas"),
      ("me", "that's how it started"), ("me", "look what it found lately")]
beats = [0.0, 0.75, 1.45, 2.05, 3.05, 3.85, 4.45]; dur1 = 5.3
def s1(i, n):
    t = i / FPS; shown = sum(1 for b in beats if t >= b); last = beats[shown - 1]
    pop = min(1.0, (t - last) / 0.12)
    nxt = beats[shown] if shown < len(beats) else 99
    typing = msgs_side(shown) == "them" and nxt - t < 0.45
    return imessage(T1, shown, typing=typing, pop=pop)
def msgs_side(k): return T1[k][0] if k < len(T1) else None
add(s1, dur1, RED)

# 3. kinetic word
add(lambda i, n: word("lately", scale=1.0 + 0.08 * i / n), 0.9, YELLOW)

# 4. the finds
P = "/tmp/photos2/"
FINDS = [(P + "712fda3cd3667c9e17541f36d0f1a6c2.jpg", "Diadora", "N9000 Tourney Italia, Made in Italy",
          "most people haven't heard of", "Found Dec 24"),
         (P + "85735ed30b005b6a377bd55846c323b2.webp", "Mizuno", "Wave Rider 10",
          "from a brand you probably haven't looked at yet", "Found Dec 24"),
         (P + "ddafe2136aa211688fe13f17892d367f.jpg", "Saucony", "ProGrid Triumph 4 Utility",
          "that same technical, Y2K-inspired look", "Found Dec 19")]
for k, fnd in enumerate(FINDS):
    add(lambda i, n, f=fnd: find_screen(*f, i / n), 2.5, [GREEN, BLUEK, PINK][k])

# 5. the texts again
T2 = T1[-2:] + [("them", "WAIT"), ("them", "it found a Diadora made in Italy??"), ("me", "told u"), ("them", "ok make me one")]
beats2 = [0, 0, 0.0, 0.55, 1.45, 2.25]; dur2 = 3.4
def s2(i, n):
    t = i / FPS; shown = 2 + sum(1 for b in beats2[2:] if t >= b); last = beats2[shown - 1]
    pop = min(1.0, (t - last) / 0.12) if shown > 2 else 1.0
    heart = 3 if t >= 1.75 else None
    return imessage(T2, shown, pop=pop, heart=heart)
add(s2, dur2, YELLOW)

# 6. kinetic: what's your next...
WORDS = [("sneaker?", (36, 52, 240)), ("scent?", (90, 40, 230)), ("jacket?", (230, 80, 30)), ("grail?", (220, 40, 90))]
def s6(i, n):
    k = min(len(WORDS) - 1, int(i / n * len(WORDS))); w_, c = WORDS[k]
    return word(w_, bgc=c, sub="What's your next", scale=0.85)
add(s6, 2.4, GREEN)

# 7. logo
add(lambda i, n: logo_screen(i / FPS), 3.3, BLUEK, cap="bro it knows my taste")

# ---------- encode ----------
subprocess.run(["ffmpeg", "-v", "error", "-y", "-framerate", str(FPS), "-i", f"{FD}/%05d.png", "-c:v", "libx264",
                "-preset", "veryfast", "-crf", "18", "-pix_fmt", "yuv420p", "-movflags", "+faststart", OUT], check=True)
print(OUT, COUNT[0] / FPS, "s")
