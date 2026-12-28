"""End-to-end check of "Should I get this?" on the live site. See .github/workflows/vote-check.yml."""
import json, os, sys, urllib.error, urllib.request
from playwright.sync_api import sync_playwright

BASE = f"https://{os.environ['PROJECT_REF']}.supabase.co"
ANON = os.environ["SUPABASE_ANON_KEY"]
def call(method, path, body=None, token=None):
    req = urllib.request.Request(BASE + path, method=method, data=json.dumps(body).encode() if body is not None else None,
                                 headers={"apikey": ANON, "Authorization": f"Bearer {token or ANON}", "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=30) as r: d = r.read(); return r.status, json.loads(d) if d else None
    except urllib.error.HTTPError as e: return e.code, e.read().decode()[:200]

s, d = call("POST", "/auth/v1/token?grant_type=password", {"email": "screenshots@example.com", "password": os.environ["SHOT_PW"]})
if s != 200: sys.exit(f"::error::Couldn't sign in ({s})")
T = d["access_token"]; print(f"::add-mask::{T}")
rpc = lambda fn, body: call("POST", f"/rest/v1/rpc/{fn}", body, T)
bad = []
def ok(c, what): print(f"::{'notice' if c else 'error'}::{what}: {'ok' if c else 'FAILED'}"); c or bad.append(what)

before = {a["id"] for a in rpc("my_asks", {})[1]}
_, finds = call("GET", "/rest/v1/finds?select=listing_id,listing:listings!inner(image_url)&status=eq.open&listing.image_url=not.is.null&order=created_at.desc&limit=1", token=T)
s, ask = rpc("create_ask", {"p_listing": finds[0]["listing_id"], "p_to": []})
ok(s == 200, "make an ask")
os.makedirs("shots", exist_ok=True)
try:
    with sync_playwright() as p:
        b = p.chromium.launch(); g = b.new_context(**p.devices["iPhone 13"]).new_page()
        errs = []; g.on("pageerror", lambda e: errs.append(str(e)))
        g.goto(f"https://shopbaget.com/v/?c={ask['code']}"); g.wait_for_selector("#ask:not([hidden])", timeout=20000)
        g.wait_for_timeout(2500); g.screenshot(path="shots/1-ask.png")
        ok(g.evaluate("document.getElementById('pic').naturalWidth") > 0, "the product photo loads")
        print("::notice::page says:", g.inner_text("#ask").replace("\n", " | ")[:200])
        g.click("#yes"); g.wait_for_selector("#after:not([hidden])", timeout=20000); g.wait_for_timeout(2500); g.screenshot(path="shots/2-voted.png")
        g.fill("#name", "Tester"); g.fill("#why", "Go for it"); g.click("#send"); g.wait_for_selector("#sent:not([hidden])", timeout=15000)
        ok(True, "vote and comment sent")
        if g.is_visible("#play"):
            g.click("#go"); g.wait_for_timeout(1500); g.screenshot(path="shots/3-game.png")
            n = int(g.inner_text("#nth").split()[-1])
            for i in range(n): g.click("#gyes" if i % 2 else "#gno")
            g.wait_for_function("/%/.test(document.getElementById('pct').textContent)", timeout=15000); g.screenshot(path="shots/4-match.png")
            ok(True, f"taste match ({g.inner_text('#agreed')})")
        else: print("::notice::no taste match offered (not enough likes and passes)")
        ok(not errs, f"no page errors {errs[:2]}")
        g.goto("https://shopbaget.com/v/?c=AAAAAAAAAAAA"); g.wait_for_selector("#gone:not([hidden])", timeout=15000); ok(True, "an unknown link says it's closed")
        g.goto("https://shopbaget.com/add/?u=larry"); ok("@larry" in g.inner_text("#who"), "the invite page")
        b.close()
    mine = next(a for a in rpc("my_asks", {})[1] if a["id"] == ask["id"])
    ok(mine["total"] >= 1 and any(v["why"] == "Go for it" and v["name"] == "Tester" for v in mine["votes"]), "the asker sees the vote")
    s, love = rpc("love_together", {}); ok(s == 200, "something you'd both love")
finally:
    if ask["id"] not in before: rpc("close_ask", {"p_ask": ask["id"]})
    call("DELETE", "/rest/v1/notes?kind=eq.friend&sender_name=eq.A%20friend", token=T)
ok(ask["id"] in before or all(a["id"] != ask["id"] for a in rpc("my_asks", {})[1]), "cleaned up")
sys.exit(1 if bad else 0)
