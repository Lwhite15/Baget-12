"""Search traffic for shopbaget.com from Google Search Console and Bing Webmaster Tools, for the last 28 days:
totals, top searches, top pages, and the change from the 28 days before. Prints ::notice:: lines and writes a
Markdown report to the job summary. Each source is skipped, with a note, until its access is set up:
  Google: GOOGLE_TOKEN (from the keyless sign-in; the service account must be a user on the Search Console property)
  Bing:   BING_KEY (Bing Webmaster Tools → Settings → API access → API key, saved as the BING_WEBMASTER_KEY secret)"""
import datetime as dt, json, os, sys, urllib.parse, urllib.request

SITE_G = "sc-domain:shopbaget.com"
SITE_B = "https://shopbaget.com/"
out = []


def note(s):
    print(f"::notice::{s}")


def req(url, body=None, token=None):
    h = {"Content-Type": "application/json"}
    if token:
        h["Authorization"] = f"Bearer {token}"
    r = urllib.request.Request(url, data=json.dumps(body).encode() if body is not None else None, headers=h)
    try:
        with urllib.request.urlopen(r, timeout=60) as res:
            return json.loads(res.read() or b"{}")
    except urllib.error.HTTPError as e:
        raise RuntimeError(f"{e.code}: {e.read().decode()[:400]}")


def table(rows, head):
    if not rows:
        return "_none yet_\n"
    t = "| " + " | ".join(head) + " |\n|" + "---|" * len(head) + "\n"
    return t + "".join("| " + " | ".join(str(c) for c in r) + " |\n" for r in rows)


def google(token):
    end = dt.date.today() - dt.timedelta(days=2)          # Search Console data lags ~2 days
    start, pstart, pend = end - dt.timedelta(days=27), end - dt.timedelta(days=55), end - dt.timedelta(days=28)
    url = f"https://searchconsole.googleapis.com/webmasters/v3/sites/{urllib.parse.quote(SITE_G, safe='')}/searchAnalytics/query"
    def q(s, e, dims=None, n=25):
        b = {"startDate": str(s), "endDate": str(e), "rowLimit": n, "dataState": "all"}
        if dims:
            b["dimensions"] = dims
        return req(url, b, token).get("rows", [])
    tot = (q(start, end) or [{}])[0]
    prev = (q(pstart, pend) or [{}])[0]
    clicks, imps = int(tot.get("clicks", 0)), int(tot.get("impressions", 0))
    pos = tot.get("position")
    note(f"Google {start}..{end}: {clicks} clicks, {imps} impressions"
         + (f", avg position {pos:.1f}" if pos else "") + f" (previous 28 days: {int(prev.get('clicks', 0))} clicks, {int(prev.get('impressions', 0))} impressions)")
    queries = q(start, end, ["query"])
    pages = q(start, end, ["page"])
    out.append(f"## Google Search ({start} to {end})\n\n**{clicks} clicks · {imps} impressions**"
               + (f" · average position {pos:.1f}" if pos else "")
               + f" (previous 28 days: {int(prev.get('clicks', 0))} clicks, {int(prev.get('impressions', 0))} impressions)\n\n### Searches\n"
               + table([(r["keys"][0], int(r["clicks"]), int(r["impressions"]), f'{r["position"]:.1f}') for r in queries], ["Search", "Clicks", "Impressions", "Position"])
               + "\n### Pages\n"
               + table([(r["keys"][0].replace("https://shopbaget.com", "") or "/", int(r["clicks"]), int(r["impressions"]), f'{r["position"]:.1f}') for r in pages], ["Page", "Clicks", "Impressions", "Position"]))
    for r in queries[:10]:
        note(f"Google search: {r['keys'][0]!r} {int(r['clicks'])} clicks / {int(r['impressions'])} impressions, position {r['position']:.1f}")


def bing(key):
    base = "https://ssl.bing.com/webmaster/api.svc/json/{}?siteUrl=" + urllib.parse.quote(SITE_B, safe="") + "&apikey=" + urllib.parse.quote(key)
    def get(m):
        return req(base.format(m)).get("d") or []
    traffic = get("GetRankAndTrafficStats")
    cut = dt.datetime.now(dt.timezone.utc) - dt.timedelta(days=28)
    def when(x):   # Bing dates look like "/Date(1765756800000)/"
        try:
            return dt.datetime.fromtimestamp(int(str(x).split("(")[1].split(")")[0].split("-")[0].split("+")[0]) / 1000, dt.timezone.utc)
        except Exception:
            return None
    recent = [t for t in traffic if (when(t.get("Date")) or cut) >= cut]
    clicks = sum(int(t.get("Clicks", 0)) for t in recent)
    imps = sum(int(t.get("Impressions", 0)) for t in recent)
    note(f"Bing last 28 days: {clicks} clicks, {imps} impressions")
    queries = sorted(get("GetQueryStats"), key=lambda r: -int(r.get("Impressions", 0)))[:25]
    pages = sorted(get("GetPageStats"), key=lambda r: -int(r.get("Impressions", 0)))[:25]
    out.append(f"## Bing (last 28 days)\n\n**{clicks} clicks · {imps} impressions**\n\n### Searches\n"
               + table([(r.get("Query"), r.get("Clicks"), r.get("Impressions"), r.get("AvgImpressionPosition")) for r in queries], ["Search", "Clicks", "Impressions", "Position"])
               + "\n### Pages\n"
               + table([((r.get("Query") or "").replace("https://shopbaget.com", "") or "/", r.get("Clicks"), r.get("Impressions"), r.get("AvgImpressionPosition")) for r in pages], ["Page", "Clicks", "Impressions", "Position"]))
    for r in queries[:10]:
        note(f"Bing search: {r.get('Query')!r} {r.get('Clicks')} clicks / {r.get('Impressions')} impressions")


def main():
    ok = True
    if os.environ.get("GOOGLE_TOKEN"):
        try:
            google(os.environ["GOOGLE_TOKEN"])
        except Exception as e:
            ok = False
            print(f"::warning::Google Search Console: {e}")
            if "403" in str(e):
                print("::warning::Add baget-play-upload@rising-ethos-515002-f7.iam.gserviceaccount.com as a user on the shopbaget.com property (Search Console → Settings → Users and permissions), and turn on the Google Search Console API in Google Cloud.")
    else:
        print("::warning::Google sign-in didn't produce a token; skipped Google.")
    if os.environ.get("BING_KEY"):
        try:
            bing(os.environ["BING_KEY"])
        except Exception as e:
            ok = False
            print(f"::warning::Bing Webmaster: {e}")
    else:
        print("::warning::No BING_WEBMASTER_KEY secret yet: Bing Webmaster Tools → Settings → API access → API key, then add it as a GitHub Actions secret named BING_WEBMASTER_KEY.")
    s = os.environ.get("GITHUB_STEP_SUMMARY")
    if s and out:
        open(s, "a").write("# shopbaget.com search traffic\n\n" + "\n\n".join(out) + "\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
