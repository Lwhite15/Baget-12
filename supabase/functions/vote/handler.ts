// The "Should I get this?" page on shopbaget.com/v/: what's being asked, a vote, why, and the taste match game.
//   GET  ?c=<code>            the product and the asker's first name
//   GET  ?c=<code>&more=1     finds to pass or like
//   POST {c, k, yes} | {c, k, name, why} | {c, likes}
// No account. k is a random id the visitor's browser makes up, so one browser counts once and can change its mind.
import { db } from "../_shared/platform.ts";

const CODE = /^[A-Za-z0-9_-]{12}$/, KEY = /^[A-Za-z0-9-]{16,64}$/;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const cors = { "Access-Control-Allow-Origin": "https://shopbaget.com", "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
  "Access-Control-Allow-Headers": "content-type", "Vary": "Origin" };
const reply = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json", "Cache-Control": "no-store" } });
const gone = () => reply({ error: "gone" }, 404);

export async function handler(req: Request): Promise<Response> {
  if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: cors });
  try {
    if (req.method === "GET") {
      const q = new URL(req.url).searchParams, c = q.get("c") ?? "";
      if (!CODE.test(c)) return gone();
      if (q.get("more")) return reply(await db.rpc<unknown>("web_compare", { p_code: c }));
      const ask = await db.rpc<unknown>("web_ask", { p_code: c });
      return ask ? reply(ask) : gone();
    }
    if (req.method !== "POST") return reply({ error: "method" }, 405);
    const text = await req.text();
    if (text.length > 2000) return reply({ error: "too long" }, 413);
    let b: Record<string, unknown>;
    try { b = JSON.parse(text); } catch { return reply({ error: "bad request" }, 400); }
    const c = String(b?.c ?? "");
    if (!CODE.test(c)) return gone();
    if (Array.isArray(b.likes)) {
      const likes = b.likes.filter((x): x is string => typeof x === "string" && UUID.test(x)).slice(0, 7);
      return reply(await db.rpc<unknown>("web_match", { p_code: c, p_likes: likes }));
    }
    const k = String(b.k ?? "");
    if (!KEY.test(k)) return reply({ error: "bad request" }, 400);
    const ok = typeof b.yes === "boolean"
      ? await db.rpc<unknown>("web_vote", { p_code: c, p_key: k, p_yes: b.yes })
      : await db.rpc<unknown>("web_why", { p_code: c, p_key: k, p_name: String(b.name ?? "").slice(0, 60), p_why: String(b.why ?? "").slice(0, 300) });
    return ok ? reply({ ok: true }) : gone();
  } catch (e) {
    console.error("vote", e);
    return reply({ error: "unavailable" }, 503);
  }
}
