"""Reel toolkit for the hand-cut concept Reels: phone clips and close-ups with captions, title cards, end card.
1080x1920, 30fps. Times are seconds on the recording's own timeline (as scan.py prints them). Needs ffmpeg, tesseract,
Pillow and the Inter font."""
import os, subprocess, tempfile
from PIL import Image, ImageDraw, ImageFont, ImageFilter

W, H = 1080, 1920
NAVY, BLUE, CYAN, WHITE, MUTED, GREEN, RED = (7, 14, 25), (43, 60, 245), (56, 211, 232), (242, 246, 251), (168, 184, 206), (52, 211, 120), (255, 92, 92)
WORK = tempfile.mkdtemp()
_n = [0]

def font(face, size):
    for d in ["/usr/share/fonts/opentype/inter/", "/usr/share/fonts/truetype/inter/"]:
        if os.path.exists(d + face): return ImageFont.truetype(d + face, size)
    return ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf", size)

def tmp(ext):
    _n[0] += 1; return f"{WORK}/t{_n[0]}.{ext}"

def bg():
    b = Image.new("RGB", (W, H), NAVY); g = Image.new("RGB", (W, H), NAVY); d = ImageDraw.Draw(g)
    d.ellipse((-500, -600, 1100, 900), fill=BLUE); d.ellipse((300, 1300, 1600, 2500), fill=(20, 90, 140))
    return Image.blend(b, g.filter(ImageFilter.GaussianBlur(220)), 0.85)

def wrap(d, text, f, width):
    out, cur = [], ""
    for w in text.split():
        t = (cur + " " + w).strip()
        if d.textlength(t, font=f) > width and cur: out.append(cur); cur = w
        else: cur = t
    return out + [cur] if cur else out

def text_block(d, lines, y, face="InterDisplay-ExtraBold.otf", size=78, cols=(WHITE, CYAN), width=W - 120, cx=W // 2):
    for text, col in zip(lines, cols):
        if not text: continue
        s = size
        while s > 48 and d.textlength(text, font=font(face, s)) > width * 1.9: s -= 2
        f = font(face, s)
        for l in wrap(d, text, f, width):
            d.text((cx - d.textlength(l, font=f) / 2, y), l, font=f, fill=col); y += int(s * 1.15)
    return y

def overlay_png(l1, l2, extra=None):
    im = Image.new("RGBA", (W, H), (0, 0, 0, 0)); d = ImageDraw.Draw(im)
    text_block(d, [l1, l2], 120)
    if extra: extra(im, d)
    p = tmp("png"); im.save(p); return p

def ff(*args):
    subprocess.run(["ffmpeg", "-v", "error", "-y", *args], check=True)

VW, VH, VX, VY = 700, 1522, (W - 700) // 2, 380

def phone_clip(src, a, b, speed, l1, l2, extra=None, vy=VY):
    """A piece of the recording [a, b] (seconds), sped up by speed, in a rounded phone frame with a caption."""
    cap = overlay_png(l1, l2, extra)
    bgp = tmp("png"); bg().save(bgp)
    m = Image.new("L", (VW, VH), 0); ImageDraw.Draw(m).rounded_rectangle((0, 0, VW, VH), 70, fill=255); mp = tmp("png"); m.save(mp)
    out = tmp("mp4"); dur = (b - a) / speed
    ff("-i", src, "-loop", "1", "-i", bgp, "-loop", "1", "-i", mp, "-loop", "1", "-i", cap, "-filter_complex",
       f"[0:v]fps=30,trim=start={a:.2f}:end={b:.2f},setpts=(PTS-STARTPTS)/{speed},scale={VW}:{VH},format=rgba[v];[2:v]format=gray[m];[v][m]alphamerge[vr];"
       f"[1:v][vr]overlay={VX}:{vy}:shortest=1[o1];[o1][3:v]overlay=0:0,format=yuv420p[o]",
       "-map", "[o]", "-t", f"{dur:.2f}", "-r", "30", "-c:v", "libx264", "-preset", "medium", "-crf", "19", "-an", out)
    return out

def frames_clip(frames, fps=30):
    """A clip from a list of PIL images (one per frame)."""
    d = tempfile.mkdtemp(dir=WORK)
    for i, f in enumerate(frames): f.convert("RGB").save(f"{d}/{i:05d}.png")
    out = tmp("mp4")
    ff("-framerate", str(fps), "-i", f"{d}/%05d.png", "-c:v", "libx264", "-preset", "medium", "-crf", "19", "-pix_fmt", "yuv420p", out)
    return out

def still_clip(img, dur):
    p = tmp("png"); img.convert("RGB").save(p); out = tmp("mp4")
    ff("-loop", "1", "-i", p, "-t", f"{dur:.2f}", "-r", "30", "-vf", "format=yuv420p", "-c:v", "libx264", "-crf", "19", out)
    return out

def end_card(line="AI scouts find it. You decide."):
    e = bg().convert("RGBA"); d = ImageDraw.Draw(e)
    logo = Image.new("RGBA", (300, 300)); ld = ImageDraw.Draw(logo); ld.rounded_rectangle((0, 0, 300, 300), 70, fill=BLUE)
    lf = font("InterDisplay-Black.otf", 230); ld.text(((300 - ld.textlength("b", font=lf)) / 2, 0), "b", font=lf, fill=WHITE)
    e.alpha_composite(logo, ((W - 300) // 2, 560))
    for txt, face, size, col, y in [("Baget", "InterDisplay-ExtraBold.otf", 120, WHITE, 920), (line, "InterDisplay-Bold.otf", 60, CYAN, 1080),
                                    ("Free on the App Store & Google Play", "Inter-Medium.otf", 46, MUTED, 1190)]:
        f = font(face, size); d.text(((W - d.textlength(txt, font=f)) / 2, y), txt, font=f, fill=col)
    return still_clip(e, 2.5)

def concat(files, out):
    lst = tmp("txt"); open(lst, "w").write("".join(f"file '{f}'\n" for f in files))
    ff("-f", "concat", "-safe", "0", "-i", lst, "-c", "copy", "-movflags", "+faststart", out)
    r = subprocess.run(["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", out], capture_output=True, text=True)
    return float(r.stdout)

def ocr_scan(src, fps=2, crop=1.0):
    """[(t, text)] for the recording, read fps times a second (top `crop` of the screen)."""
    import glob, re
    from concurrent.futures import ThreadPoolExecutor
    d = tempfile.mkdtemp(dir=WORK)
    ff("-i", src, "-vf", f"fps={fps},crop=iw:ih*{crop}:0:0,scale=700:-1,format=gray", f"{d}/f%05d.png")
    fs = sorted(glob.glob(f"{d}/f*.png"))
    def one(f):
        r = subprocess.run(["tesseract", f, "-", "--psm", "6"], capture_output=True, text=True, env={**os.environ, "OMP_THREAD_LIMIT": "1"})
        return re.sub(r"\s+", " ", r.stdout.lower())
    with ThreadPoolExecutor(max_workers=os.cpu_count() or 4) as ex: ts = list(ex.map(one, fs))
    return [(i / fps, t) for i, t in enumerate(ts)]

ZW, ZX, ZY = 1000, 40, 470
ZY_CUR = 470
def zoom_clip(src, a, b, y0, h, l1, l2, extra=None, speed=1.0, src_w=1206, hl=None, blur=None):
    """A close-up of part of the screen (rows y0..y0+h of the full-res recording) in a rounded panel, captioned.
    hl: (y0, y1) rows to outline in cyan (a card being pointed at)."""
    global ZY_CUR
    zh = int(ZW * h / src_w) // 2 * 2
    zy = ZY_CUR = max(470, min(1880 - zh, 1130 - zh // 2))
    def ex(im, d):
        if hl:
            s = ZW / src_w; y1, y2 = zy + (hl[0] - y0) * s, zy + (hl[1] - y0) * s
            d.rounded_rectangle((ZX - 8, y1 - 8, ZX + ZW + 8, y2 + 8), 34, outline=CYAN, width=8)
        if extra: extra(im, d)
    cap = overlay_png(l1, l2, ex)
    bgp = tmp("png"); bg().save(bgp)
    m = Image.new("L", (ZW, zh), 0); ImageDraw.Draw(m).rounded_rectangle((0, 0, ZW, zh), 44, fill=255); mp = tmp("png"); m.save(mp)
    out = tmp("mp4"); dur = (b - a) / speed
    # blur: (y1, y2) rows of the recording to hide (a price before the reveal).
    bl = ""
    if blur:
        by, bh = int(blur[0] - y0), int(blur[1] - blur[0])
        bl = f",split[c1][c2];[c2]crop={src_w}:{bh}:0:{by},boxblur=luma_radius=30:luma_power=3:chroma_radius=15:chroma_power=3[bb];[c1][bb]overlay=0:{by}"
    ff("-i", src, "-loop", "1", "-i", bgp, "-loop", "1", "-i", mp, "-loop", "1", "-i", cap, "-filter_complex",
       f"[0:v]fps=30,trim=start={a:.2f}:end={b:.2f},setpts=(PTS-STARTPTS)/{speed},crop={src_w}:{h}:0:{y0}{bl},scale={ZW}:{zh},format=rgba[v];[2:v]format=gray[m];[v][m]alphamerge[vr];"
       f"[1:v][vr]overlay={ZX}:{zy}:shortest=1[o1];[o1][3:v]overlay=0:0,format=yuv420p[o]",
       "-map", "[o]", "-t", f"{dur:.2f}", "-r", "30", "-c:v", "libx264", "-preset", "medium", "-crf", "19", "-an", out)
    return out
