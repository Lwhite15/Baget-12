"""Cuts a demo recording into a captioned 1080x1920 Reel.

It finds each moment by reading the screen (OCR on frames), not by clock, because the simulator's recording skips
time when the screen is still. Usage: cut.py demo.mp4 prompt.json out.mp4 out.txt
Needs ffmpeg, tesseract, Pillow and the Inter font (fonts-inter)."""
import json, os, re, subprocess, sys, tempfile, glob
from PIL import Image, ImageDraw, ImageFont, ImageFilter

src, prompt_path, out_mp4, out_txt = sys.argv[1:5]
P = json.load(open(prompt_path))
work = tempfile.mkdtemp()
W, H = 1080, 1920
NAVY, BLUE, CYAN, WHITE, MUTED = (7, 14, 25), (43, 60, 245), (56, 211, 232), (242, 246, 251), (168, 184, 206)
VW, VH, VX, VY = 700, 1522, (1080 - 700) // 2, 380
FPS_SCAN = 2

def font(face, size):
    for d in ["/usr/share/fonts/opentype/inter/", "/usr/share/fonts/truetype/inter/"]:
        if os.path.exists(d + face): return ImageFont.truetype(d + face, size)
    return ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf", size)

# 1. Read the top of the screen twice a second (the whole screen for chat, where the typed ask sits above the keyboard).
subprocess.run(["ffmpeg", "-v", "error", "-i", src, "-vf", f"fps={FPS_SCAN},crop=iw:ih*{1.0 if P.get('mode') in ('chat', 'reply', 'photo') else 0.42}:0:0,scale=700:-1,format=gray", f"{work}/f%05d.png"], check=True)
frames = sorted(glob.glob(f"{work}/f*.png"))
from concurrent.futures import ThreadPoolExecutor
def ocr(f):
    # One thread per tesseract: it otherwise spawns a thread per core in every process and crawls on CI.
    r = subprocess.run(["tesseract", f, "-", "--psm", "6"], capture_output=True, text=True, env={**os.environ, "OMP_THREAD_LIMIT": "1"})
    return re.sub(r"\s+", " ", r.stdout.lower())
with ThreadPoolExecutor(max_workers=os.cpu_count() or 4) as ex: texts = list(ex.map(ocr, frames))
T = lambda i: i / FPS_SCAN
duration = T(len(frames))
# What the screen said every 3 seconds, so a cut that misses can be fixed from the log alone.
for i in range(0, len(texts), 3 * FPS_SCAN): print(f"ocr {T(i):6.1f}s  {texts[i][:140]}")

def first(pred, after=0.0, before=1e9):
    for i, t in enumerate(texts):
        if after <= T(i) < before and pred(t): return T(i)
    return None
def last(pred, after=0.0):
    hit = None
    for i, t in enumerate(texts):
        if T(i) >= after and pred(t): hit = T(i)
    return hit
has = lambda *ws: (lambda t: any(w in t for w in ws))
# A find up close (the detail sheet). Its top doesn't always say "% match": it may only show the price line and which
# scout found it ("price at store - stockx - from grail scout"), so accept those too, but never the Finds list itself.
NOT_DETAIL = ("finds", "sort", "saved", "scout hunting", "scouts hunting", "mark all", "good m", "good a", "good e")
detail_screen = lambda t: (("match" in t or "price at" in t or re.search(r"from [a-z' -]{0,30}scout\b", t) is not None)
                           and not any(w in t for w in NOT_DETAIL))

# What wins in short-form hype/AI-shopping content (see scripts/reels/README.md): a hook in the first two seconds
# (a notification, a price, a counter-take), the price big on screen, under 30 seconds, and a caption that asks for a
# comment. Hooks rotate by day so no two Reels in a row open the same way.
import datetime
DAYN = datetime.date.fromisoformat(P["date"][:10]).toordinal() if P.get("date") else 0
pick = lambda opts: opts[DAYN % len(opts)]
def price_near(t0, span=8.0):
    """The first price the screen shows in [t0, t0 + span], e.g. '$185', or None."""
    if t0 is None: return None
    for i, t in enumerate(texts):
        if t0 <= T(i) <= t0 + span:
            m = re.search(r"\$\s?(\d{1,3}(?:,\d{3})*|\d{2,6})(?![\d,])", t)
            if m and 0 < int(m.group(1).replace(",", "")) < 200000: return "$" + m.group(1)
    return None
def checked(d):
    p = price_near(d)
    return (f"Found it for {p}", "in stock, price checked") if p else ("Every find checked:", "in stock, real price")

# The day's spotlight scout (longterm and drops): one outside shoes and cologne, with its section of Finds and one of
# its finds up close. Its finds list shows "% match" under the scout's name; the find itself says "from <scout>".
SPOT, THING = (P.get("scout") or "").lower(), P.get("thing") or ""
def spotlight(after):
    if not SPOT or after is None: return None, None
    own = first(lambda t: SPOT in t and "% match" in t, after=after)
    if own is None: return None, None
    d = first(lambda t: ("price at" in t or f"from {SPOT}" in t) and not any(w in t for w in NOT_DETAIL), after=own + 1)
    return own, d

segs = []  # (start, end, speed, line1, line2)
def add(a, length, speed, l1, l2):
    if a is None: return
    a += 0.6  # skip the transition into the screen
    b = min(a + length * speed, duration)
    if b - a > 1: segs.append((a, b, speed, l1, l2))

if P.get("mode") == "longterm":
    # The long-running demo account: weeks of hunting, shown in order.
    today = first(has("good morning", "good afternoon", "good evening"))
    scouts = first(has("your scouts"), after=today or 0)
    inbox = first(has("mark all read", "background and alerts"), after=scouts or 0)
    finds = first(lambda t: "finds" in t and ("sort" in t or "saved" in t), after=inbox or scouts or 0)
    detail = first(detail_screen, after=(finds or 0) + 6)
    own, own_detail = spotlight((finds or 0) + 1)
    if own is not None: detail = own_detail
    print("timeline", dict(today=today, scouts=scouts, inbox=inbox, finds=finds, own=own, detail=detail, duration=duration))
    if today is None or finds is None: sys.exit("Couldn't find the screens in the recording.")
    days, count = P.get("days"), P.get("finds")
    H1 = pick([("I set this up once.", "It's still finding me grails"),
               ("Everyone's scared to let AI shop.", "Mine finds. I decide."),
               ("Stop refreshing drop pages.", "My AI scouts do it for me")])
    if own is not None:
        # Spotlight day: less of the app, more of one scout's finds.
        add(today, 3.5, 1.2, *H1)
        add(scouts, 4, 1.6, f"{days} days in," if days else "Weeks later,", "a scout for everything I'm into")
        add(inbox, 5, 1.8, "Still texting you", "new finds, restocks, price drops")
        add(finds, 3, 1.5, f"{count:,} finds and counting" if count else "Hundreds of finds", "and not just sneakers")
        add(own - 0.6, 6, 1.2, f"My {P['scout']} today:", THING or "what it found")
    else:
        add(today, 4, 1.2, *H1)
        add(scouts, 6.5, 1.4, f"{days} days in," if days else "Weeks later,", "every scout still learning your taste")
        add(inbox, 8, 1.5, "Still texting you", "new finds, restocks, price drops")
        add(finds, 7, 1.5, f"{count:,} finds and counting" if count else "Hundreds of finds", "most you'd never find yourself")
    if detail is None and P.get("detail_at"): detail = float(P["detail_at"]) - 0.6
    # The detail screen often gets only a second or two of the recording: hold it rather than skip it.
    if detail is not None:
        span = float(P.get("detail_len") or max(1.2, min(duration, detail + 0.6 + 7.8) - (detail + 0.6)))
        add(detail, 4.5, min(1.3, span / 4.5), *checked(detail))
    hook = "a team of AI scouts that never stops hunting"
elif P.get("mode") == "friends":
    # A friend's profile (sample data): taste match, shared taste DNA, grails, twin finds, gift radar, Taste Cards.
    profile = first(has("taste dna", "hetty"))
    both = first(has("you both love", "both love"), after=(profile or 0) + 1)
    grails = first(has("grails"), after=(both or profile) + 1)
    gift = first(has("gift radar", "picked for hetty"), after=(grails or both or profile) + 3)
    card = first(has("taste card", "streetwear head", "oud collector", "cards swap"), after=(gift or grails or profile) + 1)
    mine = first(has("streetwear head", "oud collector"), after=card or 0)
    friends = first(lambda t: "friends" in t and "taste dna" not in t, after=(mine or card or profile or 0) + 2)
    print("timeline", dict(profile=profile, both=both, grails=grails, gift=gift, card=card, mine=mine, friends=friends, duration=duration))
    if profile is None: sys.exit("Couldn't find the friend profile in the recording.")
    if P.get("theme") == "christmas":
        # Christmas: take the guessing out of gift giving. Read their Taste Card, get them something they actually want.
        add(profile, 3.5, 1, "Stop guessing what to get them.", "Read their Taste Card")
        add(both, 3, 1.2, "See what they're into", "and where it's not your taste")
        add(grails, 3, 1.2, "Their grails,", "the stuff they actually want")
        add(gift, 3.5, 1.2, "Gift ideas picked", "from their taste, not a guess")
        add(card, 3, 1, "Swap Taste Cards", "before you Christmas shop")
        add(mine, 2.5, 1, "Send them yours", "so they get it right too")
    else:
        add(profile, 3.5, 1, *pick([("My friend and I swapped Taste Cards.", "Now I know exactly what to get them"),
                                    ("Gift season hack:", "AI that knows your friends' taste"),
                                    ("We're a 78% taste match.", "Here's what Baget says to get her")]))
        add(both, 3, 1.2, "The taste you share", "and where you differ")
        add(grails, 3, 1.2, "Their grails,", "and finds you both love")
        add(gift, 3.5, 1.2, "Birthday coming up?", "Gift ideas that fit their taste")
        add(card, 3, 1, "Swap Taste Cards", "with your crew")
        add(mine, 2.5, 1, "Yours updates", "as your taste changes")
    hook = "the friends feature"
elif P.get("mode") in ("chat", "reply"):
    # Ask a scout for something in plain words; it replies and goes hunting.
    key = (P.get("key") or "under").lower()
    scouts = first(has("your scouts"))
    chat = first(has("tell me what you've", "hey, i'm"), after=scouts or 0)
    typed = first(has(key), after=chat or 0)          # the ask, fully typed
    # The reply pushes the scout's greeting off the top of the chat.
    home = ("fitness", "reminders", "utilities", "contacts")   # the simulator's home screen: the app went away
    # (The reply itself may mention finds, so only the Finds screen is ruled out, not the word.)
    finds_screen = lambda t: "finds" in t and ("best match" in t or "scouts hunting" in t or "sort:" in t)
    reply = first(lambda t: "tell me what you" not in t and "your scouts" not in t and not finds_screen(t) and "done" in t.replace("bone", "done")
                  and not any(w in t for w in home), after=(typed or 0) + 1)
    finds = first(lambda t: "finds" in t and ("best match" in t or "scouts hunting" in t), after=(reply or chat or 0) + 3)
    # The asked scout's own finds (Finds scrolled to its section), so the payoff matches the ask.
    if P.get("scout") and finds is not None:
        sc = P["scout"].lower()
        own = first(lambda t: sc in t and "% match" in t, after=finds + 1)
        if own is not None: finds = own
    print("timeline", dict(scouts=scouts, chat=chat, typed=typed, reply=reply, finds=finds, duration=duration))
    if chat is None or typed is None: sys.exit("Couldn't find the chat in the recording.")
    if reply is None: sys.exit("The scout's reply never showed on screen (the app may have closed): no chat reel from this recording.")
    xmas = P.get("theme") == "christmas"
    if P.get("mode") == "reply":
        # Reply to a comment: the follower's comment on screen first, then the scout hunting it.
        invite = P.get("invite") or not P.get("comment")
        if invite:
            add(scouts, 2.5, 1.2, "Comment what you want.", "My AI scouts will hunt it")
            add(max(chat, typed - 9), 4, 2.5, "Episode 1, I'll go first:", P.get("hook", ""))
        else:
            add(scouts, 3, 1.2, "COMMENT", f"{P.get('handle', '')}|{P['comment']}")
            add(max(chat, typed - 9), 4, 2.5, "Sent it straight", f"to my {P.get('scout') or 'scout'}")
        add(reply - 0.6, 3.5, 1, "It answers in seconds", "then goes hunting")
        add(finds, 3.5, 1, "Here's what it found", "real stores, real prices")
        add((finds or reply) + 4.2, 3, 1.2, "Want yours hunted?", "Comment what you're after")
        hook = "hunting what you comment"
    else:
        # A chat entry can bring its own five caption pairs ("lines": opener, ask, reply, still hunting, finds).
        L = P.get("lines") or [None] * 5
        add(scouts, 2.5, 1.2, *(L[0] or (("Christmas shopping this year?", "I just text my AI scout") if xmas else
                                pick([("I just text my AI scout", "like it's my friend"),
                                      ("Everyone's scared to let AI shop.", "Mine finds. I decide."),
                                      ("Your scouts work for you.", "Talk to them like a friend")]))))
        add(max(chat, typed - 9), 4, 2.5, *(L[1] or ("Ask in plain words:", P.get("hook", ""))))
        add(reply - 0.6, 3.5, 1, *(L[2] or ("It answers in seconds", "with real gift picks" if xmas else "with real picks")))
        add(reply + 4, 3.5, 1.6, *(L[3] or (("then checks price and stock", "so it's here before Christmas") if xmas else
                                   ("then keeps hunting", "while you get on with your day"))))
        add(finds, 3, 1, *(L[4] or ("Gift ideas land" if xmas else "New finds land", "in your feed")))
        # A sixth pair: scrolling on down the scout's finds, into what it has found over the weeks.
        if len(L) > 5 and L[5] and finds is not None: add(finds + 3.6, 6, 1.4, *L[5])
        hook = "talking to my AI scouts"
elif P.get("mode") == "photo":
    # Taste Photo: one photo of something you love, the scout reads the style, then what it found to match.
    sheet = first(has("teach with a photo"))
    reading = first(has("what i picked up", "tap to drop"), after=sheet or 0)
    reading_end = last(has("what i picked up", "tap to drop", "teach with a photo"), after=reading or 0)
    own, detail = spotlight((reading_end or reading or 0) + 1)
    print("timeline", dict(sheet=sheet, reading=reading, reading_end=reading_end, own=own, detail=detail, duration=duration))
    if sheet is None or reading is None: sys.exit("The scout never read the photo on screen: no photo reel from this recording.")
    add(sheet, 3, 1, *pick([("I showed my AI scout", "one photo of my fit"), ("No idea what to search for?", "Show your scout a photo"),
                            ("POV: you send AI a pic", "of the vibe you want")]))
    add(reading - 0.6, 4.5, 1, "It reads the style in seconds:", "colors, cuts, materials, the vibe")
    span = max(4.0, (reading_end or reading + 8) - reading)
    if span > 7: add(reading + 4.5, 3, max(1, min(2, (span - 4.5) / 3)), "Keep what's right,", "and it learns your taste")
    if own is not None: add(own - 0.6, 6, 1.2, "Then it goes shopping:", "things I'd never have known to search for")
    if detail is not None: add(detail, 4.5, 1.2, *checked(detail))
    hook = "teaching my scout with a photo"
elif P.get("mode") == "drops":
    # Never miss a drop: the texts (restocks, price drops, new drops), then a find up close with its price check.
    inbox = first(has("mark all read", "background and alerts"))
    inbox_end = last(has("mark all read", "background and alerts"), after=inbox or 0)
    detail = first(detail_screen, after=(inbox_end or 0) + 1)
    # The Finds screen after the texts (Coming soon, then All): product photos, so the Reel isn't only text.
    finds_list = lambda t: "finds" in t and any(w in t for w in ("best match", "sort", "saved", "scouts hunting")) and "no drops coming" not in t
    feed = first(finds_list, after=(inbox_end or inbox or 0) + 0.5)
    own, own_detail = spotlight((feed or inbox_end or inbox or 0) + 1)
    if own is not None: detail = own_detail
    print("timeline", dict(inbox=inbox, inbox_end=inbox_end, feed=feed, own=own, detail=detail, duration=duration))
    if inbox is None: sys.exit("Couldn't find the texts in the recording.")
    span = max(6, (inbox_end or inbox + 12) - inbox)
    add(inbox, 3.5, max(1.2, span * 0.4 / 3.5), *pick([("This restocked at 6am.", "My phone caught it before I did"),
                                                   ("Stop paying resale.", "My scouts text me restocks at retail"),
                                                   ("POV: your phone buzzes", "and it's the one you wanted")]))
    add(inbox + span * 0.45, 3.5, max(1.2, span * 0.5 / 3.5), "Restocks, price drops,", "new releases")
    if own is not None:
        add(feed, 2.5, 1.2, "Found at retail,", "not resale prices")
        add(own - 0.6, 5, 1.2, f"Today it's {THING}:" if THING else f"My {P['scout']}:", "real stores, real prices")
    else:
        add(feed, 4, 1.2, "Found at retail,", "not resale prices")
    if feed is not None and detail is None and own is None: add(feed + 5.5, 4, 1.4, "Every find checked:", "in stock, real price")
    if detail is not None:
        add(detail, 3.5, 1, *checked(detail))
        add(detail + 4.5, 3.5, 1.2, "and where it's", "cheaper elsewhere")
    hook = "never missing a drop"
else:
    words = [w for w in re.findall(r"[a-z]{5,}", P["prompt"].lower())][:4]
    welcome = first(has("never miss what", "continue with apple"))
    ask = first(has("what are you into"))
    quiz = first(has("quick taste check"), after=ask or 0)
    typing = first(lambda t: sum(w in t for w in words) >= 2, after=ask or 0, before=quiz or 1e9)
    taste = first(has("tap the brands", "the vibe you"), after=ask or 0, before=quiz or 1e9)
    quiz_end = last(has("quick taste check"), after=quiz or 0)
    found = first(has("first finds are in", "finds are in"), after=quiz or 0)
    finds = first(lambda t: "finds" in t and ("sort" in t or "saved" in t or "hunting" in t), after=found or 0)
    detail = first(detail_screen, after=(finds or 0) + 4)
    # The list of finds runs until the first find opens (the sheet shows blank for a moment first).
    finds_end = last(lambda t: "finds" in t and ("sort" in t or "saved" in t or "hunting" in t), after=finds or 0)
    if detail is not None and finds_end is not None: finds_end = min(finds_end, detail)
    detail_end = last(detail_screen, after=detail) if detail is not None else None
    chat = first(has("ask me to", "tell me what you're into, or"), after=detail or finds or 0)
    print("timeline", dict(welcome=welcome, ask=ask, typing=typing, taste=taste, quiz=quiz, quiz_end=quiz_end, found=found, finds=finds,
                           finds_end=finds_end, detail=detail, detail_end=detail_end, chat=chat, duration=duration))
    if found is None or finds is None:
        sys.exit("The hunt never showed finds: no reel today.")

    # Mostly finds (Larry, Dec 2026: "more videos of the finds, not just setup"). Open on the real finds for this ask,
    # one quick flash of the ask being typed, then the scouts' finds scrolling and a find up close with its price.
    # Sign-up, the taste swipes and the hunting screen are left out.
    hook = P.get("hook", "")
    add(finds + 1.0, 3, 1, pick(["I asked AI for", "POV: you ask AI for", "I asked Baget for"]), hook)
    if typing is not None:
        end = taste if taste and taste > typing else typing + 10
        add(typing - 1, 2, max(2.5, (end - typing) / 2), "Said it in my own words.", "That's the whole setup")
    # The finds list scrolling: everything after the opening shot, sped up a little.
    list_span = max(6.0, (finds_end or finds + 20) - (finds + 4.0))
    list_len = 9 if detail is not None else 13
    add(finds + 4.0, list_len, max(1.2, min(2.2, list_span / list_len)), "Real stores, real prices,", "picked for my taste")
    if detail is not None:
        add(detail, 4.5, 1.2, *checked(detail))
        # Further down the sheet: why the scout picked it, and where to buy it.
        span = (detail_end or detail + 10) - detail
        if span > 9: add(detail + 5.5, 4, max(1.2, min(2.5, (span - 5.5) / 4)), "Why my scout picked it,", "and where to buy it")
    add(chat, 4, 2, "Ask for more", "and it digs deeper")

# Under 30 seconds with the end card: keep the opening and drop the tail.
keep, total = [], 0.0
for sgm in segs:
    d = (sgm[1] - sgm[0]) / sgm[2]
    if keep and total + d > 26.5: break
    keep.append(sgm); total += d
segs = keep

def bg():
    b = Image.new("RGB", (W, H), NAVY); g = Image.new("RGB", (W, H), NAVY); d = ImageDraw.Draw(g)
    d.ellipse((-500, -600, 1100, 900), fill=BLUE); d.ellipse((300, 1300, 1600, 2500), fill=(20, 90, 140))
    return Image.blend(b, g.filter(ImageFilter.GaussianBlur(220)), 0.85)
bg().save(f"{work}/bg.png")
m = Image.new("L", (VW, VH), 0); ImageDraw.Draw(m).rounded_rectangle((0, 0, VW, VH), 70, fill=255); m.save(f"{work}/mask.png")

def lines_for(d, text, face, size, minsize=50, width=W - 120):
    while size > minsize and d.textlength(text, font=font(face, size)) > width: size -= 2
    f = font(face, size)
    if d.textlength(text, font=f) <= width: return [text], f
    ws, out, cur = text.split(), [], ""
    for w in ws:
        if d.textlength((cur + " " + w).strip(), font=f) > width: out.append(cur); cur = w
        else: cur = (cur + " " + w).strip()
    return out + [cur], f

def comment_card(path, handle, text):
    """An Instagram-style 'Reply to comment' card above the phone: who asked, and what."""
    im = Image.new("RGBA", (W, H), (0, 0, 0, 0)); d = ImageDraw.Draw(im)
    f_small, f_body = font("Inter-Bold.otf", 34), font("InterDisplay-ExtraBold.otf", 52)
    ls, _ = lines_for(d, text, "InterDisplay-ExtraBold.otf", 52, 52, W - 200)
    ls = ls[:3]
    box_h = 90 + len(ls) * 62 + 30
    d.rounded_rectangle((60, 60, W - 60, 60 + box_h), 36, fill=(255, 255, 255, 245))
    d.ellipse((96, 92, 156, 152), fill=BLUE)
    d.text((176, 104), f"Reply to {handle}'s comment" if handle else "Reply to a comment", font=f_small, fill=(90, 98, 112))
    y = 172
    for l in ls:
        d.text((96, y), l, font=f_body, fill=NAVY); y += 62
    im.save(path)

def caption(path, l1, l2):
    if l1 == "COMMENT":
        h, _, t = l2.partition("|"); return comment_card(path, h, t)
    im = Image.new("RGBA", (W, H), (0, 0, 0, 0)); d = ImageDraw.Draw(im)
    y = 120
    for text, col in [(l1, WHITE), (l2, CYAN)]:
        ls, f = lines_for(d, text, "InterDisplay-ExtraBold.otf", 78)
        for l in ls:
            d.text(((W - d.textlength(l, font=f)) / 2, y), l, font=f, fill=col); y += int(f.size * 1.15)
    im.save(path)

files = []
for i, (a, b, sp, l1, l2) in enumerate(segs):
    cap = f"{work}/c{i}.png"; caption(cap, l1, l2)
    out = f"{work}/s{i}.mp4"; dur = (b - a) / sp
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", src, "-loop", "1", "-i", f"{work}/bg.png", "-loop", "1", "-i", f"{work}/mask.png", "-loop", "1", "-i", cap,
        "-filter_complex", f"[0:v]fps=30,trim=start={a:.2f}:end={b:.2f},setpts=(PTS-STARTPTS)/{sp},scale={VW}:{VH},format=rgba[v];[2:v]format=gray[m];[v][m]alphamerge[vr];[1:v][vr]overlay={VX}:{VY}:shortest=1[o1];[o1][3:v]overlay=0:0,format=yuv420p[o]",
        "-map", "[o]", "-t", f"{dur:.2f}", "-r", "30", "-c:v", "libx264", "-preset", "medium", "-crf", "19", "-an", out], check=True)
    files.append(out)

e = bg().convert("RGBA"); d = ImageDraw.Draw(e)
logo = Image.new("RGBA", (300, 300)); ld = ImageDraw.Draw(logo); ld.rounded_rectangle((0, 0, 300, 300), 70, fill=BLUE)
lf = font("InterDisplay-Black.otf", 230); ld.text(((300 - ld.textlength("b", font=lf)) / 2, 0), "b", font=lf, fill=WHITE)
e.alpha_composite(logo, ((W - 300) // 2, 560))
for txt, face, size, col, y in [("Baget", "InterDisplay-ExtraBold.otf", 120, WHITE, 920), ("AI scouts find it. You decide.", "InterDisplay-Bold.otf", 60, CYAN, 1080), ("Free on the App Store", "Inter-Medium.otf", 52, MUTED, 1190)]:
    ls, f = lines_for(d, txt, face, size); d.text(((W - d.textlength(ls[0], font=f)) / 2, y), ls[0], font=f, fill=col)
e.convert("RGB").save(f"{work}/end.png")
subprocess.run(["ffmpeg", "-v", "error", "-y", "-loop", "1", "-i", f"{work}/end.png", "-t", "2.5", "-r", "30", "-vf", "format=yuv420p", "-c:v", "libx264", "-crf", "19", f"{work}/end.mp4"], check=True)
files.append(f"{work}/end.mp4")
open(f"{work}/list.txt", "w").write("".join(f"file '{f}'\n" for f in files))
subprocess.run(["ffmpeg", "-v", "error", "-y", "-f", "concat", "-safe", "0", "-i", f"{work}/list.txt", "-c", "copy", "-movflags", "+faststart", out_mp4], check=True)

tag = re.sub(r"[^a-z]", "", P.get("pill", "shopping").lower())
mode = P.get("mode", "ask")
first_line = {
    "longterm": (f"{P['days']} days ago" if P.get("days") else "A few weeks ago") + " I set up my AI scouts. They're still finding things for me every day"
                + (f", today it's {THING}" if THING else "") + " 👀",
    "friends": pick(["My friends and I swap Taste Cards now. Baget shows how our taste lines up and what to get them for their birthday 🎁",
                     "Gift season hack: my AI scouts know my friends' taste better than I do 🎁",
                     "78% taste match with my friend, and Baget already picked her birthday gift 🎁"]),
    "chat": "I just text my AI scouts what I want, in plain words, and they go find it 👀",
    "photo": "Didn't know what to search for, so I showed my AI scout one photo of my fit. It read my style and came back with pieces I'd never have found on my own 👀",
    "reply": ("New series: comment what you're hunting for and my AI scouts will find it. I'll post the best ones. I'll go first 👀"
              if (P.get("invite") or not P.get("comment")) else
              f"{P.get('handle') or 'You'} asked for {P.get('comment', '').rstrip('.')}. Here's what my AI scouts found 👀"),
    "drops": pick(["I haven't missed a drop since. My AI scouts text me restocks, price drops and what's coming soon"
                   + (f", even for {THING}" if THING else "") + " 🔔",
                   "Stopped paying resale. My AI scouts text me the second something restocks at retail"
                   + (f", from sneakers to {THING}" if THING else "") + " 🔔"]),
}.get(mode, f"I asked my AI personal shopper for {hook}. Here's what it found 👀")
tags = {"photo": "#aistylist", "friends": "#friends #giftideas", "chat": "#aiassistant", "reply": "#findsforyou", "drops": "#restock #hypebeast",
        "longterm": "#grails"}.get(mode, f"#{tag}")
if mode in ("longterm", "drops", "reply", "chat", "photo") and P.get("tags"): tags = f"{tags} {P['tags']}"
elif mode in ("longterm", "drops"): tags += " #sneakers #streetwear"
# A question at the end: comments are what push a Reel out to new people.
ask_comments = pick({
    "drops": ["What are you still waiting on to restock? 👇", "Retail or resale, what did you pay for your last grail? 👇"],
    "friends": ["Tag the friend you'd swap Taste Cards with 👇", "What's the hardest person on your list to shop for? 👇"],
    "longterm": ["What should my scouts hunt next? 👇", "Would you let AI shop for you? Be honest 👇"],
    "chat": ["What would you ask your scout for? 👇", "Would you let AI shop for you? Be honest 👇"],
    "photo": ["What photo would you show your scout? 👇", "Drop a fit you'd want more of 👇"],
    "reply": ["Comment what you want hunted next. Be specific: size, budget, vibe 👇"],
}.get(mode, ["What should I ask it for next? 👇"]))
if P.get("theme") == "christmas":
    first_line = {"friends": "Took the guessing out of Christmas gifts. Why struggle to figure out what someone wants when you can read their Taste Card and get them something they'll actually love? 🎄"}.get(
        mode, "Did my Christmas shopping by texting my AI scouts. They find the gift, check it'll arrive in time, and I just say yes 🎄")
    tags = "#christmasgifts #giftideas #christmas"
    ask_comments = {"friends": "Who's the hardest person on your list to shop for? Tag them 👇"}.get(mode, "Who's the hardest person on your Christmas list? 👇")
if P.get("caption"): first_line = P["caption"]
if P.get("ask_comments"): ask_comments = P["ask_comments"]
open(out_txt, "w").write(
    f"{first_line}\n\n"
    f"Baget sends your own AI scouts across the web, checks the price and stock, and texts you when they find something worth it. You decide what to buy.\n\n"
    f"{ask_comments}\n\n"
    f"Free on the App Store (US).\n\n#baget #aishopping #personalshopper {tags} #shoppingfinds #founditonbaget\n")
print("segments", [(round(a, 1), round(b, 1), sp, l1) for a, b, sp, l1, _ in segs])
