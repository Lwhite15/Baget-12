"""Creates or updates an App Store In-App Event from appstore/events/<name>/event.json and its two images.
Leaves it as a draft unless SUBMIT=true, which sends it to App Review. Prints statuses only.
Env: ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_PATH, BUNDLE_ID, EVENT_DIR, SUBMIT."""
import json, os, time
import jwt, requests

API = "https://api.appstoreconnect.apple.com/v1"
now = int(time.time())
TOKEN = jwt.encode({"iss": os.environ["ASC_ISSUER_ID"], "iat": now, "exp": now + 1150, "aud": "appstoreconnect-v1"},
                   open(os.environ["ASC_KEY_PATH"]).read(), algorithm="ES256", headers={"kid": os.environ["ASC_KEY_ID"], "typ": "JWT"})
H = {"Authorization": f"Bearer {TOKEN}", "Content-Type": "application/json"}
D = os.environ["EVENT_DIR"]
E = json.load(open(os.path.join(D, "event.json")))
for k, n in (("name", 30), ("shortDescription", 50), ("longDescription", 120)):
    assert len(E[k]) <= n, f"{k} is {len(E[k])} characters (max {n})"


def call(method, path, body=None, ok=(200, 201, 204)):
    r = requests.request(method, path if path.startswith("http") else API + path, headers=H, data=json.dumps(body) if body else None, timeout=60)
    if r.status_code not in ok:
        errs = r.json().get("errors", []) if r.content else []
        print(json.dumps(r.json() if r.content else {}, indent=1)[:4000])   # includes Apple's associated errors
        raise RuntimeError(f"{method} {path.split('?')[0]} -> {r.status_code}: " + "; ".join(f"{e.get('title')}: {e.get('detail')}" for e in errs)[:600])
    return r.json() if r.content else {}


def note(m): print(f"::notice::{m}")


aid = call("GET", f"/apps?filter[bundleId]={os.environ['BUNDLE_ID']}")["data"][0]["id"]
attrs = {"referenceName": E["referenceName"], "badge": E["badge"], "purpose": E["purpose"], "priority": E["priority"],
         "purchaseRequirement": E["purchaseRequirement"], "primaryLocale": E["locale"], "deepLink": E["deepLink"],
         "territorySchedules": [{"territories": E["territories"], "publishStart": E["publishStart"],
                                 "eventStart": E["eventStart"], "eventEnd": E["eventEnd"]}]}
existing = [x for x in call("GET", f"/apps/{aid}/appEvents?limit=50")["data"] if x["attributes"]["referenceName"] == E["referenceName"]]
if existing:
    ev = existing[0]
    st = ev["attributes"].get("eventState")
    if st in ("DRAFT", "REJECTED", None):
        call("PATCH", f"/appEvents/{ev['id']}", {"data": {"type": "appEvents", "id": ev["id"], "attributes": {k: v for k, v in attrs.items() if k != "primaryLocale"}}})
    note(f"Event exists ({st}); updated where allowed")
else:
    ev = call("POST", "/appEvents", {"data": {"type": "appEvents", "attributes": attrs,
              "relationships": {"app": {"data": {"type": "apps", "id": aid}}}}})["data"]
    note("Event created as a draft")
eid = ev["id"]

locs = [x for x in call("GET", f"/appEvents/{eid}/localizations")["data"] if x["attributes"]["locale"] == E["locale"]]
la = {"name": E["name"], "shortDescription": E["shortDescription"], "longDescription": E["longDescription"]}
if locs:
    loc = locs[0]
    call("PATCH", f"/appEventLocalizations/{loc['id']}", {"data": {"type": "appEventLocalizations", "id": loc["id"], "attributes": la}})
else:
    loc = call("POST", "/appEventLocalizations", {"data": {"type": "appEventLocalizations", "attributes": {"locale": E["locale"], **la},
               "relationships": {"appEvent": {"data": {"type": "appEvents", "id": eid}}}}})["data"]
note(f"Text set: {E['name']} / {E['shortDescription']}")

for old in call("GET", f"/appEventLocalizations/{loc['id']}/appEventScreenshots")["data"]:
    call("DELETE", f"/appEventScreenshots/{old['id']}")
for kind, f in (("EVENT_CARD", E["eventCard"]), ("EVENT_DETAILS_PAGE", E["detailsPage"])):
    data = open(os.path.join(D, f), "rb").read()
    shot = call("POST", "/appEventScreenshots", {"data": {"type": "appEventScreenshots",
                "attributes": {"fileName": f, "fileSize": len(data), "appEventAssetType": kind},
                "relationships": {"appEventLocalization": {"data": {"type": "appEventLocalizations", "id": loc["id"]}}}}})["data"]
    for op in shot["attributes"]["uploadOperations"]:
        part = data[op["offset"]: op["offset"] + op["length"]]
        requests.request(op["method"], op["url"], data=part, headers={h["name"]: h["value"] for h in op.get("requestHeaders", [])}, timeout=120).raise_for_status()
    call("PATCH", f"/appEventScreenshots/{shot['id']}", {"data": {"type": "appEventScreenshots", "id": shot["id"], "attributes": {"uploaded": True}}})
    note(f"Uploaded {kind}: {f}")

# Apple processes uploads for a moment; an event can't go to review until both images are done.
for _ in range(36):
    states = [(x["attributes"].get("assetDeliveryState") or {}).get("state")
              for x in call("GET", f"/appEventLocalizations/{loc['id']}/appEventScreenshots")["data"]]
    print("image states:", states)
    if any(st == "FAILED" for st in states):
        raise SystemExit("::error::Apple couldn't process an event image (check its size: card 1920x1080, details 1080x1920).")
    if states and all(st == "COMPLETE" for st in states):
        break
    time.sleep(5)

if os.environ.get("SUBMIT", "").lower() == "true":
    # Reuse an open submission (e.g. one left by an earlier try) rather than starting a second.
    open_subs = call("GET", f"/apps/{aid}/reviewSubmissions?filter[state]=READY_FOR_REVIEW&filter[platform]=IOS&limit=5")["data"]
    sub = open_subs[0] if open_subs else call("POST", "/reviewSubmissions", {"data": {"type": "reviewSubmissions", "attributes": {"platform": "IOS"},
               "relationships": {"app": {"data": {"type": "apps", "id": aid}}}}})["data"]
    call("POST", "/reviewSubmissionItems", {"data": {"type": "reviewSubmissionItems", "relationships": {
         "reviewSubmission": {"data": {"type": "reviewSubmissions", "id": sub["id"]}},
         "appEvent": {"data": {"type": "appEvents", "id": eid}}}}})
    call("PATCH", f"/reviewSubmissions/{sub['id']}", {"data": {"type": "reviewSubmissions", "id": sub["id"], "attributes": {"submitted": True}}})
    note("Submitted to App Review")
else:
    note("Left as a draft (not submitted)")
time.sleep(5)
st = call("GET", f"/appEvents/{eid}")["data"]["attributes"].get("eventState")
note(f"Event state: {st}")
