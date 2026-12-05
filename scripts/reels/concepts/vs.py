"""The "me vs. my AI" split screen: left, an hour of shopping tabs (an illustration, clearly drawn) with a racing clock;
right, the real app, my scout answering, with its real elapsed time. Used by build.py ("type": "vs")."""
from rl import *

FPS = 30
HALF = W // 2
TABS = ["coffee table", "mid century coffee table", "travertine coffee table price", "is travertine worth it",
        "coffee table reddit", "vintage coffee table near me", "walnut vs teak", "noguchi table real or fake",
        "coffee table size for sofa", "best coffee tables 2026", "live edge table", "marble coffee table",
        "coffee table ideas", "danish modern table", "round or rectangle coffee table", "coffee table under 2000",
        "estate sale furniture", "how to spot vintage", "coffee table ugh", "why is this so hard"]

def clock(sec):
    h, r = divmod(int(sec), 3600); m, s = divmod(r, 60)
    return f"{h}:{m:02d}:{s:02d}" if h else f"{m}:{s:02d}"

def vs_clip(src, S):
    t_typed, t_send, t_reply = S["typed"], S["send"], S["reply"]
    tabs = S.get("tabs") or TABS
    typing_len, hold = 2.0, 2.5
    wait_real = max(1.0, t_reply - t_send)        # real seconds: the recording runs in real time while "Thinking..." animates
    wait_play = min(wait_real, 4.5); wsp = wait_real / wait_play
    split_len = typing_len + wait_play + hold
    f_tab = font("Inter-Medium.otf", 24); f_lbl = font("InterDisplay-ExtraBold.otf", 46); f_clk = font("InterDisplay-Black.otf", 84)
    PW = HALF - 40; PH = int(PW * 2622 / 1206) // 2 * 2; PX = HALF + 20; PY = 540

    def left_frame(t):
        im = Image.new("RGB", (HALF, H), (16, 18, 24)); d = ImageDraw.Draw(im)
        frac = min(1, t / (split_len - hold)); secs = 3600 * (frac ** 1.6)
        d.text(((HALF - d.textlength("ME", font=f_lbl)) / 2, 330), "ME", font=f_lbl, fill=MUTED)
        c = clock(secs); d.text(((HALF - d.textlength(c, font=f_clk)) / 2, 390), c, font=f_clk, fill=RED if frac >= 1 else WHITE)
        x0, y0, x1 = 30, 520, HALF - 30
        d.rounded_rectangle((x0, y0, x1, 1820), 28, fill=(28, 31, 40))
        n = len(tabs) if frac >= 1 else max(1, int(len(tabs) * frac + 1))
        for i in range(min(n, len(tabs))):
            y = y0 + 24 + i * 62
            d.rounded_rectangle((x0 + 20, y, x1 - 20, y + 50), 14, fill=(44, 48, 60) if i < n - 1 else (70, 76, 96))
            d.text((x0 + 40, y + 12), tabs[i][:28], font=f_tab, fill=(200, 206, 220))
        if frac >= 1:
            msg = S.get("me_end", "Still nothing.")
            d.rounded_rectangle((60, 1700, HALF - 60, 1790), 24, fill=(60, 20, 24))
            d.text(((HALF - d.textlength(msg, font=f_lbl)) / 2, 1716), msg, font=f_lbl, fill=RED)
        return im

    seg_typing, seg_wait, right, lst = tmp("mp4"), tmp("mp4"), tmp("mp4"), tmp("txt")
    ff("-i", src, "-vf", f"fps={FPS},trim=start={max(0, t_typed - 6):.2f}:end={t_typed:.2f},setpts=(PTS-STARTPTS)/3,scale={PW}:{PH}",
       "-t", f"{typing_len}", "-an", seg_typing)
    ff("-i", src, "-filter_complex",
       f"[0:v]fps={FPS},split[x][y];[x]trim=start={t_send:.2f}:end={t_send + wait_real:.2f},setpts=(PTS-STARTPTS)/{wsp:.3f},scale={PW}:{PH}[a];"
       f"[y]trim=start={t_send + wait_real:.2f}:end={t_send + wait_real + hold:.2f},setpts=PTS-STARTPTS,scale={PW}:{PH}[b];[a][b]concat=n=2:v=1[o]",
       "-map", "[o]", "-an", seg_wait)
    open(lst, "w").write(f"file '{seg_typing}'\nfile '{seg_wait}'\n")
    ff("-f", "concat", "-safe", "0", "-i", lst, "-c:v", "libx264", "-crf", "18", right)

    m = Image.new("L", (PW, PH), 0); ImageDraw.Draw(m).rounded_rectangle((0, 0, PW, PH), 50, fill=255); mp = tmp("png"); m.save(mp)
    frames = []
    for k in range(int(split_len * FPS)):
        t = k / FPS
        im = Image.new("RGB", (W, H), NAVY); im.paste(left_frame(t), (0, 0)); d = ImageDraw.Draw(im)
        d.rectangle((HALF, 0, W, H), fill=(10, 20, 44))
        lbl = S.get("ai_label", "MY AI SCOUT")
        d.text((HALF + (HALF - d.textlength(lbl, font=f_lbl)) / 2, 330), lbl, font=f_lbl, fill=CYAN)
        ai = 0 if t < typing_len else min(wait_real, (t - typing_len) * wsp)
        done = t >= typing_len + wait_play
        c = clock(ai); d.text((HALF + (HALF - d.textlength(c, font=f_clk)) / 2, 390), c, font=f_clk, fill=GREEN if done else WHITE)
        d.line((HALF, 300, HALF, H), fill=(60, 70, 90), width=3)
        if not done: text_block(d, [S.get("me_l1", ""), S.get("me_l2", "")], 90, size=64)
        else: text_block(d, [S.get("done_l1", "My AI scout: {s} seconds.").format(s=int(round(wait_real))), S.get("done_l2", "")], 90, size=64)
        frames.append(im)
    over, out = frames_clip(frames, FPS), tmp("mp4")
    ff("-i", over, "-i", right, "-loop", "1", "-i", mp, "-filter_complex",
       f"[1:v]format=rgba[p];[2:v]format=gray[m];[p][m]alphamerge[pr];[0:v][pr]overlay={PX}:{PY}:shortest=1,format=yuv420p[o]",
       "-map", "[o]", "-t", f"{split_len:.2f}", "-r", "30", "-c:v", "libx264", "-crf", "19", "-an", out)
    return out
