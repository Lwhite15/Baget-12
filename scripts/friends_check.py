"""Two brand-new accounts on the live service become friends, ask, vote and compare taste; then both are deleted.
Runs after vote_check.py in .github/workflows/vote-check.yml."""
import json, os, re, secrets, sys, urllib.error, urllib.request
from playwright.sync_api import sync_playwright

BASE = f"https://{os.environ['PROJECT_REF']}.supabase.co"
ANON = os.environ["SUPABASE_ANON_KEY"]
def call(method, path, body=None, token=None, extra=None):
    req = urllib.request.Request(BASE + path, method=method, data=json.dumps(body).encode() if body is not None else None,
                                 headers={"apikey": ANON, "Authorization": f"Bearer {token or ANON}", "Content-Type": "application/json", **(extra or {})})
    try:
        with urllib.request.urlopen(req, timeout=40) as r: d = r.read(); return r.status, json.loads(d) if d else None
    except urllib.error.HTTPError as e: return e.code, e.read().decode()[:300]
bad, notes = [], []
def ok(c, what): print(("ok      " if c else "FAILED  ") + what, flush=True); notes.append(("ok: " if c else "FAILED: ") + what); c or bad.append(what)

run, people = os.environ.get("GITHUB_RUN_ID", "local"), []
try:
    for n in ("Ana", "Ben"):
        pw = "Qa" + secrets.token_urlsafe(18); print(f"::add-mask::{pw}")
        mail = f"qa-{n.lower()}-{run}@example.com"
        call("POST", "/auth/v1/signup", {"email": mail, "password": pw, "data": {"full_name": f"{n} Tester"}})
        s, d = call("POST", "/auth/v1/token?grant_type=password", {"email": mail, "password": pw})
        if s != 200: raise SystemExit(f"::error::couldn't sign in {n} ({s})")
        print(f"::add-mask::{d['access_token']}")
        people.append({"t": d["access_token"], "id": d["user"]["id"]})
    a, b = people
    rpc = lambda p, fn, body=None: call("POST", f"/rest/v1/rpc/{fn}", body or {}, p["t"])
    prof = call("GET", f"/rest/v1/profiles?select=handle,display_name,share_taste&id=eq.{b['id']}", token=b["t"])[1][0]
    s, r = rpc(a, "request_friend", {"p_handle": prof["handle"]}); ok(s == 200 and r["status"] == "requested", f"friend request ({r})")
    s, r = rpc(b, "my_friends"); inc = [f for f in r if f.get("direction") == "incoming" or "incoming" in f.values()]
    ok(len(inc) == 1, "the other person sees it")
    fid = next(v for k, v in inc[0].items() if k in ("id", "friendship_id"))
    rpc(b, "respond_friend", {"p_id": fid, "p_accept": True})
    ok("friends" in rpc(a, "my_friends")[1][0].values(), "accepted: they're friends")

    s, ls = call("GET", "/rest/v1/listings?select=id,title&tags=cs.%7Bcatalog%7D&image_url=not.is.null&order=last_seen_at.desc&limit=8", token=a["t"])
    ok(s == 200 and len(ls) == 8, f"store products to ask about ({s}, {len(ls) if isinstance(ls, list) else ls})")
    s, ask = rpc(a, "create_ask", {"p_listing": ls[0]["id"], "p_to": [b["id"]]}); ok(s == 200 and ask["sent"] == 1, f"ask a friend in the app ({s})")
    s, r = rpc(b, "asks_for_me"); ok(s == 200 and len(r) == 1 and r[0]["name"] == "Ana", "they see who's asking, first name only")
    s, n = call("GET", "/rest/v1/notes?select=body", token=b["t"]); ok(any("wants to know: should I get the" in x["body"] for x in n), "and get told")
    s, _ = rpc(b, "vote_ask", {"p_ask": ask["id"], "p_yes": True}); ok(s in (200, 204), "vote in the app")
    rpc(b, "vote_ask", {"p_ask": ask["id"], "p_yes": True, "p_why": "Love it, see www.spam.com"})
    s, m = rpc(a, "my_asks"); v = m[0]["votes"]
    ok(m[0]["yes"] == 1 and m[0]["total"] == 1 and v[0]["name"] == "Ben" and "Love it" in v[0]["why"] and "spam" not in v[0]["why"], f"the asker sees it, link removed ({v[0]['why']!r})")
    ok(rpc(b, "asks_for_me")[1] == [], "answered asks leave the list")
    s, n = call("GET", "/rest/v1/notes?select=body", token=a["t"]); ok(sum("Ben says get it" in x["body"] for x in n) == 1, "the asker is told once")

    # Taste match: give Ana 6 likes and passes, then play it in a browser.
    s, ag = call("POST", "/rest/v1/agents", {"user_id": a["id"], "name": "Test Scout", "mission_category": "apparel", "paused": True}, a["t"], {"Prefer": "return=representation"})
    aid = ag[0]["id"] if s == 201 else None
    s, f = call("POST", "/rest/v1/finds", [{"user_id": a["id"], "agent_id": aid, "listing_id": l["id"], "score": 80, "why": [], "status": "liked" if i % 2 else "passed"} for i, l in enumerate(ls[1:7])], a["t"])
    if s != 201: notes.append(f"taste match not tried live: the service doesn't let an account add its own finds ({s} {f})"); print(notes[-1])
    with sync_playwright() as p:
        g = p.chromium.launch().new_context(**p.devices["Pixel 7"]).new_page(); errs = []; g.on("pageerror", lambda e: errs.append(str(e)))
        g.goto(f"https://shopbaget.com/v/?c={ask['code']}"); g.wait_for_selector("#ask:not([hidden])", timeout=20000)
        g.click("#no"); g.wait_for_selector("#after:not([hidden])", timeout=20000); g.wait_for_timeout(2500)
        if s == 201:
            ok(g.is_visible("#play"), "the page offers a taste match")
            g.click("#go"); liked = {l["title"] for i, l in enumerate(ls[1:7]) if i % 2}
            for _ in range(6): g.click("#gyes" if g.inner_text("#gtitle").strip() in {t.strip() for t in liked} else "#gno")
            g.wait_for_function("/%/.test(document.getElementById('pct').textContent)", timeout=15000)
            ok(g.inner_text("#pct") == "100%", f"same answers give a full match ({g.inner_text('#pct')}, {g.inner_text('#agreed')})")
        # Changing a vote replaces it.
        g.goto(f"https://shopbaget.com/v/?c={ask['code']}"); g.wait_for_selector("#after:not([hidden])", timeout=20000); g.click("#change"); g.click("#yes"); g.wait_for_selector("#after:not([hidden])")
        g.wait_for_timeout(1500); ok(not errs, f"no page errors {errs[:2]}")
    m = rpc(a, "my_asks")[1][0]; ok(m["total"] == 2 and m["yes"] == 2, f"a changed vote counts once ({m['yes']} of {m['total']})")
    s, _ = rpc(b, "close_ask", {"p_ask": ask["id"]}); ok(len(rpc(a, "my_asks")[1]) == 1, "only the asker can delete it")
    rpc(a, "close_ask", {"p_ask": ask["id"]}); ok(rpc(a, "my_asks")[1] == [], "and they can")
finally:
    for x in people:
        s, _ = call("POST", "/functions/v1/delete-account", {}, x["t"]); ok(s == 200, f"test account deleted ({s})")
print(f"::{'error' if bad else 'notice'}::" + "%0A".join(notes))
sys.exit(1 if bad else 0)
