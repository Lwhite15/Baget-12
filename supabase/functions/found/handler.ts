// Public feed for the website's "Found this week" pages: GET /functions/v1/found?days=7&per=10
// and its gift guides: GET /functions/v1/found?kind=gifts&per=12
// and the app's welcome-screen covers: GET /functions/v1/found?kind=cover&per=8
// Product facts only, from public.weekly_found (see its migration for what's left out and why). No key needed;
// cached for an hour so the site build (or anyone) can't make it run hot.
import { db } from "../_shared/platform.ts";

export async function handler(req: Request): Promise<Response> {
  if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: cors });
  if (req.method !== "GET") return new Response("Method not allowed", { status: 405, headers: cors });
  const q = new URL(req.url).searchParams;
  const days = clamp(Number(q.get("days") ?? 7), 1, 31, 7);
  const per = clamp(Number(q.get("per") ?? 10), 1, 30, 10);
  try {
    const kind = q.get("kind");
    const out = kind === "gifts"
      ? await db.rpc<unknown>("gift_guides", { p_per: clamp(Number(q.get("per") ?? 12), 4, 24, 12) })
      : kind === "cover"
      ? await db.rpc<unknown>("cover_finds", { p_n: clamp(Number(q.get("per") ?? 8), 1, 12, 8) })
      : await db.rpc<unknown>("weekly_found", { p_days: days, p_per: per });
    return new Response(JSON.stringify(out), {
      headers: { ...cors, "Content-Type": "application/json", "Cache-Control": "public, max-age=3600" },
    });
  } catch (e) {
    console.error("found", e);
    return new Response(JSON.stringify({ error: "unavailable" }), { status: 503, headers: { ...cors, "Content-Type": "application/json" } });
  }
}

const cors = { "Access-Control-Allow-Origin": "*", "Access-Control-Allow-Methods": "GET, OPTIONS" };

export function clamp(n: number, lo: number, hi: number, dflt: number): number {
  return Number.isFinite(n) ? Math.max(lo, Math.min(hi, Math.round(n))) : dflt;
}
