"""Read-only App Store numbers for the weekly report: ratings, written reviews, and downloads for the last 7 days.
Prints one line per number plus a JSON summary line ("STATS {...}"). Changes nothing; prints no secrets or names.
Env: ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_PATH, BUNDLE_ID, APP_ID; optional ASC_VENDOR_NUMBER (downloads)."""
import datetime as dt, gzip, io, json, os, time
import jwt, requests

API = "https://api.appstoreconnect.apple.com/v1"
now = int(time.time())
TOKEN = jwt.encode({"iss": os.environ["ASC_ISSUER_ID"], "iat": now, "exp": now + 1150, "aud": "appstoreconnect-v1"},
                   open(os.environ["ASC_KEY_PATH"]).read(), algorithm="ES256", headers={"kid": os.environ["ASC_KEY_ID"], "typ": "JWT"})
H = {"Authorization": f"Bearer {TOKEN}"}
out = {}

# Ratings (stars only and written) from Apple's public lookup.
try:
    r = requests.get(f"https://itunes.apple.com/lookup?id={os.environ['APP_ID']}&country=us", timeout=30).json()["results"][0]
    out["ratings"] = r.get("userRatingCount", 0)
    out["avg_rating"] = round(r.get("averageUserRating", 0), 2)
except Exception as e:
    out["ratings_error"] = str(e)[:100]

# Written reviews: total and in the last 7 days.
try:
    app = requests.get(f"{API}/apps?filter[bundleId]={os.environ['BUNDLE_ID']}", headers=H, timeout=60).json()["data"][0]
    week = dt.datetime.now(dt.timezone.utc) - dt.timedelta(days=7)
    url, total, recent, stars = f"{API}/apps/{app['id']}/customerReviews?limit=200&sort=-createdDate", 0, 0, []
    while url:
        j = requests.get(url, headers=H, timeout=60).json()
        for rv in j.get("data", []):
            total += 1
            a = rv["attributes"]
            if dt.datetime.fromisoformat(a["createdDate"].replace("Z", "+00:00")) > week:
                recent += 1; stars.append(a.get("rating", 0))
        url = j.get("links", {}).get("next")
    out["written_reviews"], out["written_reviews_7d"] = total, recent
    if stars: out["written_avg_7d"] = round(sum(stars) / len(stars), 2)
except Exception as e:
    out["reviews_error"] = str(e)[:100]

# Downloads (first-time installs) per day for the last 7 days, from the daily sales summary.
vendor = os.environ.get("ASC_VENDOR_NUMBER", "").strip()
if not vendor:
    out["downloads_note"] = "set the ASC_VENDOR_NUMBER secret to include downloads"
else:
    days, total = {}, 0
    for back in range(2, 9):   # Apple publishes a day's report the following day; start 2 days back to be safe
        d = (dt.date.today() - dt.timedelta(days=back)).isoformat()
        r = requests.get(f"{API}/salesReports", headers={**H, "Accept": "application/a-gzip"}, timeout=60, params={
            "filter[frequency]": "DAILY", "filter[reportType]": "SALES", "filter[reportSubType]": "SUMMARY",
            "filter[vendorNumber]": vendor, "filter[reportDate]": d, "filter[version]": "1_1"})
        if r.status_code != 200:
            days[d] = None; continue
        rows = gzip.GzipFile(fileobj=io.BytesIO(r.content)).read().decode().splitlines()
        head = rows[0].split("\t")
        ti, ui, si = head.index("Product Type Identifier"), head.index("Units"), head.index("SKU")
        n = sum(int(float(c[ui])) for c in (x.split("\t") for x in rows[1:]) if len(c) > ui and c[ti] in ("1", "1F", "1T", "F1"))
        days[d] = n; total += n
    out["downloads_by_day"], out["downloads_7d"] = days, total

for k, v in out.items():
    print(f"{k}: {v}")
print("STATS " + json.dumps(out))
