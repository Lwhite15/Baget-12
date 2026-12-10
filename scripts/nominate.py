"""Creates (or updates) an App Store featuring nomination from appstore/nominations/<name>.json and, with SUBMIT=true,
sends it to Apple's editorial team. First prints Apple's own schema for the request from the published OpenAPI spec, so
field rules come from Apple, not guesses. Prints statuses only.
Env: ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_PATH, BUNDLE_ID, NOMINATION, SUBMIT."""
import io, json, os, time, zipfile
import jwt, requests

API = "https://api.appstoreconnect.apple.com/v1"
now = int(time.time())
TOKEN = jwt.encode({"iss": os.environ["ASC_ISSUER_ID"], "iat": now, "exp": now + 1150, "aud": "appstoreconnect-v1"},
                   open(os.environ["ASC_KEY_PATH"]).read(), algorithm="ES256", headers={"kid": os.environ["ASC_KEY_ID"], "typ": "JWT"})
H = {"Authorization": f"Bearer {TOKEN}", "Content-Type": "application/json"}
N = json.load(open(os.environ["NOMINATION"]))
SUBMIT = os.environ.get("SUBMIT") == "true"


def call(method, path, body=None, ok=(200, 201, 204)):
    r = requests.request(method, path if path.startswith("http") else API + path, headers=H, data=json.dumps(body) if body else None, timeout=60)
    if r.status_code not in ok:
        print(json.dumps(r.json() if r.content else {}, indent=1)[:4000])
        raise SystemExit(f"::error::{method} {path.split('?')[0]} -> {r.status_code}")
    return r.json() if r.content else {}


def note(m): print(f"::notice::{m}")


# Apple's schema for the request (attributes, limits, enums), straight from the spec.
try:
    z = zipfile.ZipFile(io.BytesIO(requests.get("https://developer.apple.com/sample-code/app-store-connect/app-store-connect-openapi-specification.zip", timeout=120).content))
    spec = json.loads(z.read([n for n in z.namelist() if n.endswith(".json")][0]))
    sch = spec["components"]["schemas"]
    print("NominationCreateRequest:", json.dumps(sch.get("NominationCreateRequest"), indent=1)[:6000])
except Exception as e:  # the spec is a help, not a requirement
    print("spec not read:", e)

aid = call("GET", f"/apps?filter[bundleId]={os.environ['BUNDLE_ID']}")["data"][0]["id"]
attrs = {k: N[k] for k in ("name", "type", "description", "publishStartDate", "deviceFamilies", "locales",
                           "supplementalMaterialsUris", "notes", "hasInAppEvents", "launchInSelectMarketsFirst", "preOrderEnabled") if k in N}
rels = {"relatedApps": {"data": [{"type": "apps", "id": aid}]}}
if N.get("inAppEventIds"):
    rels["inAppEvents"] = {"data": [{"type": "appEvents", "id": i} for i in N["inAppEventIds"]]}
if N.get("territories"):
    rels["supportedTerritories"] = {"data": [{"type": "territories", "id": t} for t in N["territories"]]}

# Reuse a draft with the same name rather than making a second one.
mine = None
for state in ("DRAFT", "SUBMITTED"):
    got = call("GET", f"/nominations?filter[type]={N['type']}&filter[state]={state}&filter[relatedApps]={aid}&limit=50", ok=(200, 400))
    for x in got.get("data", []):
        if x["attributes"].get("name") == N["name"]:
            mine = x
if mine and mine["attributes"].get("state") == "SUBMITTED":
    note(f"Already submitted: {mine['id']}")
    raise SystemExit(0)
if mine:
    call("PATCH", f"/nominations/{mine['id']}", {"data": {"type": "nominations", "id": mine["id"], "attributes": {**attrs, "submitted": False},
                                                         "relationships": {k: v for k, v in rels.items() if k != "relatedApps"}}})
    nid = mine["id"]; note(f"Updated draft nomination {nid}")
else:
    nid = call("POST", "/nominations", {"data": {"type": "nominations", "attributes": {**attrs, "submitted": False}, "relationships": rels}})["data"]["id"]
    note(f"Created draft nomination {nid}")
if SUBMIT:
    call("PATCH", f"/nominations/{nid}", {"data": {"type": "nominations", "id": nid, "attributes": {"submitted": True}}})
    note("Submitted to Apple's editorial team")
st = call("GET", f"/nominations/{nid}")["data"]["attributes"]
note(f"Nomination '{st.get('name')}': state {st.get('state')}, publish {st.get('publishStartDate')}")
