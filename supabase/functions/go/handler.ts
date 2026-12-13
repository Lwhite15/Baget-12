// Buy links: /functions/v1/go?l=<listing id>&s=<where it was tapped>&u=<account id>
// Logs the tap, then forwards to the listing's own store page, through an affiliate network when one is configured:
//   SKIMLINKS_ID (Skimlinks publisher id) or SOVRN_KEY (Sovrn Commerce / VigLink key) cover thousands of stores,
//   AMAZON_TAG adds an Amazon Associates tag to amazon.com links.
// Only ever redirects to a URL already stored for that listing (or a search on that same store when the product's
// page is gone), so it can't be used as an open redirect.
import { db, env } from "../_shared/platform.ts";

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export function affiliateURL(url: string): { url: string; via: string } {
  let host = "";
  try { host = new URL(url).hostname.toLowerCase(); } catch { return { url, via: "" }; }
  const amazon = env("AMAZON_TAG");
  if (amazon && /(^|\.)amazon\.com$/.test(host)) {
    const u = new URL(url);
    u.searchParams.set("tag", amazon);
    return { url: u.toString(), via: "amazon" };
  }
  const skim = env("SKIMLINKS_ID");
  if (skim) return { url: `https://go.skimresources.com/?id=${encodeURIComponent(skim)}&xs=1&url=${encodeURIComponent(url)}`, via: "skimlinks" };
  const sovrn = env("SOVRN_KEY");
  if (sovrn) return { url: `https://redirect.viglink.com?key=${encodeURIComponent(sovrn)}&u=${encodeURIComponent(url)}`, via: "sovrn" };
  return { url, via: "" };
}

/** Where Buy goes for a product whose page is gone: a search for it on the same store, never the homepage. */
export function storeSearchURL(url: string, title: string): string {
  try {
    const u = new URL(url);
    const q = title.replace(/["“”]/g, "").replace(/\s+/g, " ").trim().slice(0, 80);
    if (/(^|\.)amazon\.com$/i.test(u.hostname)) return `https://${u.hostname}/s?k=${encodeURIComponent(q)}`;
    if (/(^|\.)ebay\.com$/i.test(u.hostname)) return `https://${u.hostname}/sch/i.html?_nkw=${encodeURIComponent(q)}`;
    return `${u.origin}/search?q=${encodeURIComponent(q)}`;   // Shopify and most stores
  } catch { return url; }
}

export async function handler(req: Request): Promise<Response> {
  const q = new URL(req.url).searchParams;
  const id = q.get("l") ?? "";
  if (!UUID.test(id)) return new Response("Not found", { status: 404 });
  const [l] = await db.select<{ url: string | null; title: string; page_gone_at: string | null }>("listings",
    `select=url,title,page_gone_at&id=eq.${id}`).catch(() => []);
  if (!l?.url || !/^https?:\/\//.test(l.url)) return new Response("Not found", { status: 404 });
  const out = affiliateURL(l.page_gone_at ? storeSearchURL(l.url, l.title) : l.url);
  const user = UUID.test(q.get("u") ?? "") ? q.get("u") : null;
  // Log the tap without making the shopper wait for it: the store starts loading right away.
  const log = db.insert("buy_clicks", { listing_id: id, user_id: user, source: (q.get("s") ?? "").slice(0, 20), affiliate: out.via }, false)
    .catch((e) => console.error("buy_clicks", e));
  const rt = (globalThis as { EdgeRuntime?: { waitUntil?: (p: Promise<unknown>) => void } }).EdgeRuntime;
  if (rt?.waitUntil) rt.waitUntil(log); else await log;
  return new Response(null, { status: 302, headers: { Location: out.url, "Cache-Control": "no-store" } });
}
