#!/usr/bin/env python3
"""Android QA walkthrough: a brand-new customer's first session on the real backend, on an emulator.

Drives the installed app with adb and the accessibility tree (uiautomator dump): signs in with the test account,
types two scouts' taste on the setup screen, waits for the first live finds, then checks Finds (best 5 per scout,
store buttons) and the remove reasons. Screenshots and a steps.txt land in $OUT. Exits non-zero if a required
check fails or the app crashes.

Env: QA_EMAIL, QA_PASSWORD, OUT (folder), PKG (default app.baget).
"""
import os, re, subprocess, sys, time
import xml.etree.ElementTree as ET

PKG = os.environ.get("PKG", "app.baget")
OUT = os.environ.get("OUT", "qa-android")
EMAIL, PASSWORD = os.environ["QA_EMAIL"], os.environ["QA_PASSWORD"]
os.makedirs(OUT, exist_ok=True)
steps, problems = [], []
n = 0
t0 = time.time()


def log(msg):
    line = f"[{int(time.time() - t0):4d}s] {msg}"
    steps.append(line)
    print("QA: " + line, flush=True)


def adb(*args, check=False):
    return subprocess.run(["adb", *args], capture_output=True, text=True, check=check).stdout


def crashed():
    out = adb("logcat", "-d")
    if "FATAL EXCEPTION" in out:
        i = out.index("FATAL EXCEPTION")
        problems.append("CRASH: " + out[i:i + 1500])
        return True
    if not adb("shell", "pidof", PKG).strip():
        problems.append("CRASH: Baget stopped running")
        return True
    return False


def shot(name):
    global n
    n += 1
    adb("shell", "screencap", "-p", "/sdcard/qa.png")
    path = os.path.join(OUT, f"{n:02d}-{name}.png")
    adb("pull", "/sdcard/qa.png", path)
    try:
        from PIL import Image
        im = Image.open(path).convert("RGB")
        im.thumbnail((540, 2000))
        im.save(path[:-4] + ".jpg", quality=72)
        os.remove(path)
    except Exception as e:  # keep the png if Pillow isn't there
        log(f"(thumbnail failed: {e})")
    log(f"snap {n:02d}-{name}")


def dismiss_anr(found):
    """A slow emulator often shows "Pixel Launcher isn't responding" over the app, which hides every button.
    Tap Wait and carry on. If it's Baget itself that isn't responding, that's a real problem: note it."""
    for nd in found:
        t = nd.get("text") or ""
        if "isn't responding" in t or "isn’t responding" in t:
            if "baget" in t.lower():
                problems.append(f"ANR: {t}")
            for b in found:
                if (b.get("text") or "") == "Wait":
                    x, y = center(b)
                    adb("shell", "input", "tap", str(x), str(y))
                    log(f"dismissed system dialog: {t}")
                    time.sleep(1.5)
                    return True
    return False


def nodes():
    for _ in range(4):
        adb("shell", "uiautomator", "dump", "/sdcard/ui.xml")
        xml = adb("shell", "cat", "/sdcard/ui.xml")
        if xml.strip().startswith("<?xml"):
            try:
                root = ET.fromstring(xml[xml.index("<hierarchy"):])
                found = list(root.iter("node"))
                if dismiss_anr(found):
                    continue
                return found
            except Exception:
                pass
        time.sleep(1)
    return []


def label(nd):
    return (nd.get("text") or "") + " | " + (nd.get("content-desc") or "")


def find(text, exact=False, last=False):
    hits = []
    for nd in nodes():
        t, d = nd.get("text") or "", nd.get("content-desc") or ""
        if (exact and text in (t, d)) or (not exact and (text.lower() in t.lower() or text.lower() in d.lower())):
            hits.append(nd)
    if not hits:
        return None
    return hits[-1] if last else hits[0]


def center(nd):
    x1, y1, x2, y2 = map(int, re.findall(r"\d+", nd.get("bounds")))
    return (x1 + x2) // 2, (y1 + y2) // 2


def tap(text, timeout=6, exact=False, last=False, required=False):
    end = time.time() + timeout
    while time.time() < end:
        nd = find(text, exact, last)
        if nd is not None:
            x, y = center(nd)
            adb("shell", "input", "tap", str(x), str(y))
            log(f"tap {text}")
            time.sleep(1.2)
            return True
        time.sleep(1)
    log(f"MISSING {text}")
    if required:
        problems.append(f"missing {text}")
    return False


def wait_for(*texts, timeout=30):
    end = time.time() + timeout
    while time.time() < end:
        for nd in nodes():
            lab = label(nd).lower()
            for t in texts:
                if t.lower() in lab:
                    return t
        time.sleep(2)
    return None


def type_text(s):
    # adb input text: spaces as %s; keep to letters, digits and simple punctuation.
    safe = re.sub(r"[^A-Za-z0-9 .,@\-_]", "", s)
    words = safe.split(" ")
    chunk = []
    for i, w in enumerate(words):   # a few words at a time (long strings get dropped), never splitting a "%s"
        chunk.append(w)
        if len(chunk) == 6 or i == len(words) - 1:
            text = "%s".join(chunk) + ("%s" if i < len(words) - 1 else "")
            adb("shell", "input", "text", text)
            time.sleep(0.3)
            chunk = []


def hide_keyboard(heading):
    # Tap the screen's heading: Escape or Back would also close a sheet.
    nd = find(heading, exact=True)
    if nd is not None:
        x, y = center(nd)
        adb("shell", "input", "tap", str(x), str(y))
    time.sleep(0.8)
    # Still up (tapping text doesn't drop focus on Android): Back closes just the keyboard while it's showing.
    if "mInputShown=true" in adb("shell", "dumpsys", "input_method"):
        adb("shell", "input", "keyevent", "4")
        time.sleep(0.8)


def tap_field(desc, timeout=8):
    """Tap the text field whose accessibility label is `desc` (not the visible caption above it)."""
    end = time.time() + timeout
    while time.time() < end:
        for nd in nodes():
            if (nd.get("content-desc") or "") == desc or ((nd.get("class") or "").endswith("EditText") and desc.lower() in (nd.get("text") or "").lower()):
                x, y = center(nd)
                adb("shell", "input", "tap", str(x), str(y))
                log(f"tap field {desc}")
                time.sleep(1)
                return True
        time.sleep(1)
    log(f"MISSING field {desc}")
    problems.append(f"missing field {desc}")
    return False


def screen_has(*texts):
    labs = " || ".join(label(nd) for nd in nodes()).lower()
    return [t for t in texts if t.lower() in labs]


def main():
    adb("logcat", "-c")
    adb("shell", "am", "start", "-W", "-n", f"{PKG}/app.baget.MainActivity")
    time.sleep(10)
    shot("welcome")
    if crashed():
        return

    # Sign in with the test account (made by the workflow).
    tap("Sign in", timeout=15, exact=True, last=True, required=True)
    shot("email-sheet")
    wait_for("Welcome back.", timeout=10)
    if tap_field("Email"):
        type_text(EMAIL)
    if tap_field("Password", timeout=4):
        type_text(PASSWORD)
    hide_keyboard("Welcome back.")
    shot("email-filled")
    tap("Sign in", exact=True, last=True, required=True)
    signed = time.time()
    got = wait_for("Tell your scouts what you're into", timeout=40)
    log(f"TIME sign-in to setup {int(time.time() - signed)}s")
    shot("setup-boxes")
    if not got:
        problems.append("setup screen never appeared after sign-in")
        return

    # Typed taste: Scout 1 typed, Scout 2 started with a starter phrase and finished by typing.
    if tap_field("What should scout 1 hunt?", timeout=6):
        type_text("Niche fragrances, woody and smoky. Love Tobacco Vanille and Encre Noire, nothing too sweet.")
    hide_keyboard("Tell your scouts what you're into")
    shot("setup-scout1")
    if tap("Sneakers in size", timeout=5, required=True):
        type_text("10.5, New Balance 990s and Salomon trail runners in earth tones, no Jordans.")
    hide_keyboard("Tell your scouts what you're into")
    shot("setup-typed")
    labs = " ".join(label(nd) for nd in nodes())
    if "Tobacco Vanille" not in labs or "New Balance" not in labs:
        problems.append("typed text didn't land in both boxes")
    # QA_MOTION=1: turn the phone's animations on and film the first hunt (glowing edges, rings closing into checks).
    film = None
    if os.environ.get("QA_MOTION") == "1":
        adb("shell", "settings", "put", "global", "animator_duration_scale", "1")
        film = subprocess.Popen(["adb", "shell", "screenrecord", "--time-limit", "150", "--size", "540x1200", "--bit-rate", "3000000", "/sdcard/hunt.mp4"])
        time.sleep(1)
    tap("Start hunting", exact=True, required=True)
    build = time.time()
    got = wait_for("Your scouts are hunting", "First finds are in", timeout=90)
    log(f"TIME build scouts {int(time.time() - build)}s")
    shot("first-hunt")
    if not got:
        problems.append("scouts were never built (setup stuck)")
        return
    found_lines = [nd for nd in nodes() if (nd.get("text") or "").startswith("Found ") or "hunting" in (nd.get("text") or "").lower() and "·" in (nd.get("text") or "")]
    log(f"scout rows on the first-hunt screen: {len(found_lines)}")
    got = wait_for("First finds are in", timeout=240)
    log(f"TIME first finds {int(time.time() - build)}s ({'in' if got else 'not yet'})")
    shot("first-finds")
    if film:
        film.wait()
        adb("pull", "/sdcard/hunt.mp4", os.path.join(OUT, "motion-hunt.mp4"))
    if not tap("See my finds", timeout=3):
        tap("Show me Today", timeout=3)
    time.sleep(2)
    for _ in range(4):   # the 2-page tour
        if not (tap("Next", exact=True, timeout=2) or tap("Got it", timeout=1) or tap("Let's go", timeout=1) or tap("Start exploring", timeout=1) or tap("Start", exact=True, timeout=1)):
            break
    shot("today")
    if crashed():
        return

    size = [int(x) for x in re.findall(r"\d+", adb("shell", "wm", "size"))[-2:]]
    def scroll():
        adb("shell", "input", "swipe", str(size[0] // 2), str(int(size[1] * 0.72)), str(size[0] // 2), str(int(size[1] * 0.35)), "500")
        time.sleep(1.5)

    # Today itself (the button above can land on Finds). The tester said "no Jordans": none anywhere.
    def jordans(where):
        hits = [label(nd)[:80] for nd in nodes() if "jordan" in label(nd).lower()]
        if hits:
            problems.append(f"{where} shows {hits[0]!r} after 'no Jordans'")
    adb("shell", "am", "start", "-n", f"{PKG}/app.baget.MainActivity", "--es", "go", "live")
    time.sleep(6)
    shot("today-feed")
    jordans("Today")
    for i in range(1, 7):
        scroll()
        time.sleep(1)
        shot(f"today-feed-{i}")
        jordans("Today")

    # Finds: best 5 per scout, a store button on each find.
    adb("shell", "am", "start", "-n", f"{PKG}/app.baget.MainActivity", "--es", "go", "finds")
    time.sleep(5)
    shot("finds")
    all_nodes = nodes()
    store_buttons = [nd for nd in all_nodes if (nd.get("content-desc") or "").startswith("Open at ")]
    # The best find's big photo card can fill the first screen: its buttons and the small rows are just below.
    scroll()
    shot("finds-scroll")
    all_nodes = nodes()
    store_buttons = [nd for nd in all_nodes if (nd.get("content-desc") or "").startswith("Open at ")]
    more = [nd for nd in all_nodes if "more from this scout" in label(nd)]
    log(f"store buttons on screen: {len(store_buttons)}; 'See more' links: {len(more)}")
    if not store_buttons:
        problems.append("no store button on any find")
    if more:
        x, y = center(more[0])
        adb("shell", "input", "tap", str(x), str(y))
        time.sleep(1.5)
        shot("finds-all")

    # QA_MOTION=1: film two likes (the find flies to the Finds tab, the counts roll).
    if os.environ.get("QA_MOTION") == "1":
        film = subprocess.Popen(["adb", "shell", "screenrecord", "--time-limit", "20", "--size", "540x1200", "--bit-rate", "6000000", "/sdcard/like.mp4"])
        time.sleep(2)
        hearts = 0
        for _ in range(2):   # found again each time: the list moves up after a like
            nd = find("Like", exact=True)
            if nd is None:
                break
            x, y = center(nd)
            adb("shell", "input", "tap", str(x), str(y))
            hearts += 1
            time.sleep(3)
        film.wait()
        adb("pull", "/sdcard/like.mp4", os.path.join(OUT, "motion-like.mp4"))
        log(f"filmed {hearts} likes")
        if not hearts:
            problems.append("no Like button to film")

    # Remove reasons.
    if tap("Pass", exact=True, timeout=5):
        shot("pass-reasons")
        seen = screen_has("Too pricey", "Not my style", "Already have it", "Not what I hunt", "Wrong size")
        log(f"pass reasons shown: {seen}")
        if len(seen) < 4:
            problems.append(f"pass reasons missing (saw {seen})")
        tap("Not my style", timeout=3)
        time.sleep(1.5)
        shot("after-pass")
    else:
        problems.append("no Pass button on Finds")

    # Today: a pass asks what was off about the item just passed, by name, and nothing below moves when the question goes.
    adb("shell", "am", "force-stop", PKG)
    adb("shell", "am", "start", "-n", f"{PKG}/app.baget.MainActivity")
    time.sleep(6)
    if tap("Pass", exact=True, timeout=8):
        time.sleep(0.4)
        shot("today-pass")
        asked = find("What was off about")
        during = find("New scout")
        time.sleep(5)
        after = find("New scout")
        shot("today-pass-after")
        log(f"today pass: asked by name={asked is not None}, New scout {center(during) if during is not None else None} -> {center(after) if after is not None else None}")
        if during is not None and after is not None and abs(center(during)[1] - center(after)[1]) > 4:
            problems.append("Today moves when the pass question goes away")
    else:
        problems.append("no Pass button on Today")

    for go, name in [("squad", "scouts"), ("friends", "friends"), ("sheet:profile", "profile")]:
        adb("shell", "am", "start", "-n", f"{PKG}/app.baget.MainActivity", "--es", "go", go)
        time.sleep(4)
        shot(name)
        if name == "friends":
            if tap("Ask: should I get this?", timeout=5):
                time.sleep(2)
                shot("ask-sheet")
                tap("Text it to a friend", required=True)
                time.sleep(4)
                shot("ask-share-sheet")
                # Back closes the phone's share sheet, then Baget's own sheet.
                for back in range(1, 5):
                    adb("shell", "input", "keyevent", "4")
                    time.sleep(3)
                    here = screen_has("Text it to a friend", "Sharing text", "Copy link")
                    log(f"back {back}: still showing {here}")
                    if not here:
                        break
                else:
                    problems.append("Back doesn't close the ask sheet")
                    tap("Close", timeout=3)
                for _ in range(3):
                    if find("You asked", exact=True) is not None:
                        break
                    scroll()
                if find("You asked", exact=True) is not None:
                    log("the ask shows under You asked")
                else:
                    problems.append("the ask isn't on the Friends tab")
                shot("friends-asked")
                # Delete it again.
                if tap("More options for this vote", timeout=4) and tap("Delete this vote", timeout=4):
                    tap("Delete", exact=True, timeout=4)
                    time.sleep(1.5)
                    if find("You asked", exact=True) is not None:
                        problems.append("the vote is still there after Delete")
                # A friend's invite link (Baget's own test account).
                adb("shell", "am", "start", "-a", "android.intent.action.VIEW", "-d", "baget://add?u=alex", PKG)
                if wait_for("Add @alex as a friend?", timeout=12):
                    shot("invite-alert")
                    tap("Add", exact=True, last=True, required=True)
                    time.sleep(2)
                    shot("invite-added")
                else:
                    shot("invite-missing")
                    problems.append("opening an invite link didn't ask to add the friend")
            else:
                problems.append("no Ask button on the Friends tab")
        if name == "scouts":
            if tap("Taste and settings", timeout=4):
                scroll()
                shot("scouts-open")
                # The tester asked for smoky scents and Tobacco Vanille, then passed on one: that's never "not into".
                wrong = [w for w in ("smoky", "tobacco", "woody") if any(label(nd).lower().strip(" |").startswith("not into " + w) for nd in nodes())]
                if wrong:
                    problems.append(f"one pass taught 'not into' things the tester asked for: {wrong}")
            else:
                problems.append("no Taste and settings on the scout card")
        if crashed():
            return


try:
    main()
except Exception as e:
    problems.append(f"walkthrough error: {e!r}")
crashed()
log(f"TIME whole walkthrough {int(time.time() - t0)}s")
for p in problems:
    log("PROBLEM: " + p)
open(os.path.join(OUT, "steps.txt"), "w").write("\n".join(steps) + "\n")
sys.exit(1 if problems else 0)
