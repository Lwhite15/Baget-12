"""How many people can open Baget at once? Real read-only requests, as the app makes them on open, in short steps of more and
more at a time. Stops by itself the moment the server struggles. Signs in as the screenshots account; writes nothing.
Env: PROJECT_REF, SUPABASE_ANON_KEY, SHOT_PW. Args: steps like 5,10,20,40 and seconds per step."""
import json, os, statistics, sys, threading, time, urllib.error, urllib.request

BASE = f"https://{os.environ['PROJECT_REF']}.supabase.co"
ANON = os.environ["SUPABASE_ANON_KEY"]
STEPS = [min(60, int(x)) for x in (sys.argv[1] if len(sys.argv) > 1 else "5,10,20,40").split(",")]
SECONDS = min(45, int(sys.argv[2]) if len(sys.argv) > 2 else 25)
STOP_P95, STOP_ERRORS = 6.0, 0.05

def call(method, path, body=None, token=None):
    req = urllib.request.Request(BASE + path, method=method, data=json.dumps(body).encode() if body is not None else None,
                                 headers={"apikey": ANON, "Authorization": f"Bearer {token or ANON}", "Content-Type": "application/json"})
    t = time.time()
    try:
        with urllib.request.urlopen(req, timeout=20) as r: data = r.read(); return r.status, time.time() - t, data
    except urllib.error.HTTPError as e: return e.code, time.time() - t, b""
    except Exception: return 0, time.time() - t, b""

s, _, d = call("POST", "/auth/v1/token?grant_type=password", {"email": "screenshots@example.com", "password": os.environ["SHOT_PW"]})
if s != 200: sys.exit(f"::error::Couldn't sign in ({s})")
TOKEN = json.loads(d)["access_token"]; print(f"::add-mask::{TOKEN}")

# One app open. The "first" feed asks for a size nobody else has asked for, so the server has to build it from scratch.
size, lock = [25], threading.Lock()
def fresh_size():
    with lock: size[0] = 25 + (size[0] - 24) % 170; return size[0]
def requests_for(kind):
    feed = fresh_size() if kind == "first open" else 24
    return [("feed, built" if kind == "first open" else "feed, kept", "POST", "/rest/v1/rpc/for_you", {"p_limit": feed}),
            ("finds", "GET", "/rest/v1/finds?select=*,listing:listings(*)&status=neq.removed&order=created_at.desc&limit=300", None),
            ("scouts", "GET", "/rest/v1/agents?select=*&order=created_at.asc", None),
            ("texts", "GET", "/rest/v1/notes?select=*&order=created_at.desc&limit=100", None),
            ("taste", "POST", "/rest/v1/rpc/taste_top", {"p_limit": 10})]

def pct(v, p): return sorted(v)[min(len(v) - 1, int(len(v) * p))] if v else 0.0

KINDS = [k for k in ("open again", "first open") if len(sys.argv) < 4 or not sys.argv[3] or k == sys.argv[3]]
for kind in KINDS:
    if kind == "open again":   # the kept feed has to exist first, or everyone in step one builds it at the same moment
        call("POST", "/rest/v1/rpc/for_you", {"p_limit": 24}, TOKEN); time.sleep(2)
    for n in STEPS:
        out, end = [], time.time() + SECONDS
        def person():
            while time.time() < end:
                rs, ts = requests_for(kind), []
                t0 = time.time()
                def one(r): out.append((r[0], *call(r[1], r[2], r[3], TOKEN)[:2]))
                for r in rs: th = threading.Thread(target=one, args=(r,)); th.start(); ts.append(th)
                for th in ts: th.join()
                out.append(("whole open", 200, time.time() - t0))
                time.sleep(1)
        people = [threading.Thread(target=person) for _ in range(n)]
        for p in people: p.start()
        for p in people: p.join()
        real = [o for o in out if o[0] != "whole open"]; opens = [o[2] for o in out if o[0] == "whole open"]
        bad = sum(1 for o in real if o[1] != 200) / max(1, len(real))
        each = "; ".join(f"{k} {statistics.median(v):.2f}s" for k in dict.fromkeys(o[0] for o in real) for v in [[o[2] for o in real if o[0] == k]])
        print(f"::notice::{kind}, {n} at once: {len(opens)} opens in {SECONDS}s, typical {statistics.median(opens):.2f}s, slowest 5% {pct(opens, .95):.2f}s, failed {bad:.1%} ({each})")
        if bad > STOP_ERRORS or pct(opens, .95) > STOP_P95:
            print(f"::warning::{kind}: stopped at {n} at once, the server was struggling"); time.sleep(20); break
        time.sleep(8)
