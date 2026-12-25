// Hourly jobs: price drops on watched finds, and the morning drop (and its one text).
import { db } from "./platform.ts";
import { firstName } from "./match.ts";
import { shoppingOffers } from "./sources.ts";
import { pageStock } from "./images.ts";

type FetchFn = (input: string, init?: RequestInit) => Promise<Response>;
const money = (n: number) => `$${n >= 100 ? Math.round(n).toLocaleString("en-US") : n.toFixed(2).replace(/\.00$/, "")}`;

interface Watched {
  id: string; user_id: string; agent_id: string | null; watch_price: number | null;
  listing: { id: string; title: string; brand?: string | null; price: number | null; low_price: number | null; offers_checked_at: string | null } | null;
  agent: { name: string } | null;
}

/** A real price drop for "Best": 20% or more off. */
export const BIG_DROP = 0.2;
const shortTitle = (t: string) => (t.length > 30 ? t.slice(0, 29).trimEnd() + "…" : t);

interface Drop { r: Watched; title: string; price: number; store: string; off: number; pct: number }

/** One text for everything that dropped in this run: the biggest drop leads, the rest are named after it. */
export function dropsText(name: string, drops: { title: string; price: number; store: string; off: number }[]): string {
  const [top] = drops;
  if (drops.length === 1) {
    return `${name ? `${name}, the` : "The"} ${top.title} you're watching just dropped to ${money(top.price)} at ${top.store}. That's ${money(top.off)} off what it was.`.slice(0, 480);
  }
  const listed = drops.slice(0, 3).map((d) => `${shortTitle(d.title)} ${money(d.price)} (−${money(d.off)})`);
  const more = drops.length > 3 ? ` and ${drops.length - 3} more` : "";
  return `${name ? `${name}, ` : ""}${drops.length} things you're watching dropped in price: ${listed.join(", ")}${more}.`.slice(0, 480);
}

/** Re-prices up to `limit` watched finds (each at most every 12 hours) and notes every drop of 5% or more.
 *  Every drop lands in the inbox, but the phone buzzes at most once per person per run, and only as their setting allows:
 *  "daily" waits for the morning text, "best" only for drops of 20% or more, "all" for any drop. */
export async function watchCheck(limit = 20, now = new Date(), fetchFn: FetchFn = fetch): Promise<{ checked: number; drops: number }> {
  const rows = await db.select<Watched>("finds",
    "select=id,user_id,agent_id,watch_price,listing:listings(id,title,brand,price,low_price,offers_checked_at),agent:agents(name)" +
    "&watching=eq.true&status=in.(open,liked)&order=created_at.desc&limit=400");
  const due = rows.filter((r) => r.listing && (!r.listing.offers_checked_at || now.getTime() - Date.parse(r.listing.offers_checked_at) > 12 * 3600_000)).slice(0, limit);
  const byUser = new Map<string, Drop[]>();
  let drops = 0;
  for (const r of due) {
    const l = r.listing!;
    const offers = await shoppingOffers(l.title, fetchFn, { brand: l.brand, price: l.price });
    await db.update("listings", `id=eq.${l.id}`, {
      offers, low_price: offers[0]?.price ?? l.low_price, low_store: offers[0]?.store ?? null, offers_checked_at: now.toISOString(),
    }).catch(() => {});
    const base = r.watch_price ?? l.low_price ?? l.price;
    const best = offers[0];
    if (base && best && best.price <= base * 0.95) {
      drops++;
      const off = Math.round(base - best.price);
      byUser.set(r.user_id, [...(byUser.get(r.user_id) ?? []), { r, title: l.title, price: best.price, store: best.store, off, pct: (base - best.price) / base }]);
      await db.update("finds", `id=eq.${r.id}`, { watch_price: best.price }).catch(() => {});
    } else if (!r.watch_price && base) {
      await db.update("finds", `id=eq.${r.id}`, { watch_price: base }).catch(() => {});
    }
  }
  for (const [userId, list] of byUser) {
    const [p] = await db.select<{ display_name: string; settings: Record<string, unknown> | null }>("profiles",
      `select=display_name,settings&id=eq.${userId}`).catch(() => []);
    const name = firstName(p?.display_name);
    const level = typeof p?.settings?.pushLevel === "string" ? p.settings.pushLevel as string : "daily";
    const agentIds = [...new Set(list.map((d) => d.r.agent_id).filter(Boolean))];
    const muted = new Set<string>();
    if (agentIds.length) {
      const agents = await db.select<{ id: string; alerts: string; paused: boolean }>("agents",
        `select=id,alerts,paused&id=in.(${agentIds.join(",")})`).catch(() => []);
      for (const a of agents) if (a.paused || a.alerts === "off") muted.add(a.id);
    }
    const loud = list
      .filter((d) => level !== "daily" && !(d.r.agent_id && muted.has(d.r.agent_id)) && (level === "all" || d.pct >= BIG_DROP))
      .sort((a, b) => b.off - a.off);
    const lead = loud[0];
    for (const d of list) {
      const isLead = d === lead;
      await db.insert("notes", {
        user_id: userId, agent_id: d.r.agent_id, sender_name: (isLead && loud.length > 1 ? "Baget" : d.r.agent?.name) ?? "Baget", kind: "drop", find_id: d.r.id,
        body: isLead ? dropsText(name, loud) : dropsText(name, [d]),
        // Only the lead buzzes; the rest go straight to the inbox.
        ...(isLead ? {} : { pushed_at: now.toISOString(), push_skipped: true }),
      }, false).catch((e) => console.error("drop note", e));
    }
  }
  return { checked: due.length, drops };
}

interface SoldOutWatch {
  id: string; user_id: string; agent_id: string | null;
  listing: { id: string; title: string; source: string; url: string | null; sold_out: boolean; stock_checked_at: string | null } | null;
  agent: { name: string } | null;
}

/** Sold-out finds someone is watching: open the store's page (at most hourly per product) and text everyone watching
 *  the moment it says it's back in stock. A page that doesn't say either way changes nothing. */
export async function restockCheck(limit = 15, now = new Date(), fetchFn: FetchFn = fetch): Promise<{ checked: number; restocked: number }> {
  const rows = await db.select<SoldOutWatch>("finds",
    "select=id,user_id,agent_id,listing:listings!inner(id,title,source,url,sold_out,stock_checked_at),agent:agents(name)" +
    "&watching=eq.true&status=in.(open,liked)&listing.sold_out=eq.true&order=created_at.desc&limit=200");
  const byListing = new Map<string, SoldOutWatch[]>();
  for (const r of rows) {
    const l = r.listing;
    if (!l?.url || !l.sold_out) continue;
    if (l.stock_checked_at && now.getTime() - Date.parse(l.stock_checked_at) < 3600_000) continue;
    byListing.set(l.id, [...(byListing.get(l.id) ?? []), r]);
  }
  let checked = 0, restocked = 0;
  for (const [lid, watchers] of [...byListing.entries()].slice(0, limit)) {
    const l = watchers[0].listing!;
    const stock = await pageStock(l.url!, fetchFn).catch(() => null);
    checked++;
    await db.update("listings", `id=eq.${lid}`, { stock_checked_at: now.toISOString(), ...(stock === "in" ? { sold_out: false, stock_seen_at: now.toISOString() } : {}) }).catch(() => {});
    if (stock !== "in") continue;
    restocked++;
    for (const r of watchers) {
      const [p] = await db.select<{ display_name: string }>("profiles", `select=display_name&id=eq.${r.user_id}`).catch(() => []);
      const name = firstName(p?.display_name);
      await db.insert("notes", {
        user_id: r.user_id, agent_id: r.agent_id, sender_name: r.agent?.name ?? "Baget", kind: "restock", find_id: r.id,
        body: `${name ? `${name}, the` : "The"} ${l.title} is back in stock at ${l.source}. You asked me to watch it, so grab it before it sells out again.`.slice(0, 480),
      }, false).catch((e) => console.error("restock note", e));
    }
  }
  return { checked, restocked };
}

/** Local date and hour for a timezone. */
export function localNow(tz: string, now = new Date()): { date: string; hour: number } {
  let parts: Intl.DateTimeFormatPart[];
  try {
    parts = new Intl.DateTimeFormat("en-CA", { timeZone: tz, year: "numeric", month: "2-digit", day: "2-digit", hour: "2-digit", hourCycle: "h23" }).formatToParts(now);
  } catch {
    parts = new Intl.DateTimeFormat("en-CA", { timeZone: "America/New_York", year: "numeric", month: "2-digit", day: "2-digit", hour: "2-digit", hourCycle: "h23" }).formatToParts(now);
  }
  const get = (t: string) => parts.find((p) => p.type === t)?.value ?? "";
  return { date: `${get("year")}-${get("month")}-${get("day")}`, hour: Number(get("hour")) };
}

interface Pick { id: string; score: number; why?: string[] | null; listing: { title: string; source?: string | null; price?: number | null } | null; agent: { name: string } | null }
interface Payoff { kind: string; find: { listing: { title: string } | null } | null }

const short = (t: string) => t.length > 38 ? t.slice(0, 37).trimEnd() + "…" : t;

/** "Morning Larry! Trading Card Scout found a 1963 Topps Ray Nitschke PSA 8 on eBay for $1,829. Since you like vintage
 *  graded cards." One find, from one scout, where and for how much, and why: like a friend texting, not a count.
 *  Without a top pick, the count. */
export function digestText(name: string, picks: number, scouts: number, payoff?: { kind: string; title: string },
                           firstDays?: { found: number },
                           top?: { title: string; why?: string; scout?: string | null; store?: string | null; price?: number | null }): string {
  const hi = name ? `Morning ${name}!` : "Morning!";
  if (top?.title) {
    const title = top.title.length > 60 ? top.title.slice(0, 59).trimEnd() + "…" : top.title;
    const where = top.store ? ` at ${top.store.replace(/\s*\(ships from [^)]*\)/i, "")}` : "";
    const cost = top.price && top.price > 0 ? ` for ${money(top.price)}` : "";
    const who = top.scout ? `${top.scout} found` : "Your scouts found";
    let why = (top.why ?? "").trim();
    // Whole sentences when they fit, so it never stops mid-thought.
    if (why.length > 110) {
      let kept = "";
      for (const part of why.split(/(?<=[.!?])\s+/)) { if ((kept + " " + part).trim().length > 150) break; kept = (kept + " " + part).trim(); }
      why = kept || why;
    }
    why = why.replace(/[.!]+$/, "");
    if (why.length > 150) why = why.slice(0, why.lastIndexOf(" ", 108)).replace(/[,;:]$/, "") + "…";
    const reason = why ? ` ${why[0].toUpperCase()}${why.slice(1)}${why.endsWith("…") ? "" : "."}` : "";
    const extra = !payoff ? "" : payoff.kind === "restock"
      ? ` And the ${short(payoff.title)} you're watching is back in stock.`
      : ` And the ${short(payoff.title)} you're watching dropped in price.`;
    return `${hi} ${who} ${title}${where}${cost}.${reason}${extra}`.slice(0, 480);
  }
  // Someone's first mornings: say what the scouts did while they were away, not just that a drop exists.
  if (firstDays && firstDays.found > picks) {
    const who = scouts === 1 ? "Your scout" : `Your ${scouts} scouts`;
    return `${hi} ${who} hunted overnight and found ${firstDays.found} things for you. Here are the best ${picks}.`.slice(0, 480);
  }
  const lead = picks === 1 ? "Your drop is in: 1 pick for you." :
    `Your drop is in: ${picks} picks from ${scouts === 1 ? "your scout" : `${scouts} scouts`}.`;
  const extra = !payoff ? "" : payoff.kind === "restock"
    ? ` Plus the ${short(payoff.title)} you're watching is back in stock.`
    : ` Plus the ${short(payoff.title)} you're watching dropped in price.`;
  return `${hi} ${lead}${extra}`.slice(0, 480);
}

/** At each person's drop time (9 AM local unless they changed it): make today's drop and send one text about it,
 *  leading with a payoff from yesterday when there is one. */
export async function morningDigest(now = new Date()): Promise<number> {
  const people = await db.select<{ id: string; tz: string; last_digest_on: string | null; display_name?: string; settings?: { dropHour?: number } | null; created_at?: string }>(
    "profiles", "select=id,tz,last_digest_on,display_name,settings,created_at&limit=1000");
  let sent = 0;
  for (const p of people) {
    const { date, hour } = localNow(p.tz || "America/New_York", now);
    const dropHour = typeof p.settings?.dropHour === "number" ? p.settings.dropHour : 9;
    if (hour !== dropHour || p.last_digest_on === date) continue;
    await db.update("profiles", `id=eq.${p.id}`, { last_digest_on: date }).catch(() => {});
    await db.rpc("make_drop", { p_user: p.id, p_date: date }).catch((e) => console.error("make_drop", e));
    const picks = await db.select<Pick>("finds",
      `select=id,score,why,listing:listings(title,source,price),agent:agents(name)&user_id=eq.${p.id}&drop_on=eq.${date}&order=score.desc`);
    if (!picks.length || !picks[0].listing) continue;
    const since = new Date(now.getTime() - 24 * 3600_000).toISOString();
    const [pay] = await db.select<Payoff>("notes",
      `select=kind,find:finds(listing:listings(title))&user_id=eq.${p.id}&kind=in.(drop,restock)&created_at=gt.${since}&order=created_at.desc&limit=1`).catch(() => []);
    const payoff = pay?.find?.listing?.title ? { kind: pay.kind, title: pay.find.listing.title } : undefined;
    const scouts = new Set(picks.map((x) => x.agent?.name ?? "")).size;
    // In their first three days: how many things the scouts found in the last day (the overnight hunt).
    let firstDays: { found: number } | undefined;
    if (p.created_at && now.getTime() - Date.parse(p.created_at) < 3 * 86400_000 && !payoff) {
      const recent = await db.select<{ id: string }>("finds", `select=id&user_id=eq.${p.id}&created_at=gt.${since}&limit=500`).catch(() => []);
      firstDays = { found: recent.length };
    }
    await db.insert("notes", {
      user_id: p.id, agent_id: null, sender_name: "Today's Drop", kind: "digest", find_id: picks[0].id,
      body: digestText(firstName(p.display_name), picks.length, scouts, payoff, firstDays,
                       { title: picks[0].listing.title, why: (picks[0].why ?? []).find((w) => !/^heads up/i.test(w)),
                         scout: picks[0].agent?.name, store: picks[0].listing.source, price: picks[0].listing.price }),
    }, false);
    sent++;
  }
  return sent;
}


/** "Leaving tomorrow" text: "Larry, 3 picks leave Finds tomorrow, including the Salomon XT-6 from Earth Tone Strider.
 *  Save the ones you want to keep." */
export function leavingText(name: string, n: number, title: string, scout?: string | null): string {
  const t = title.length > 48 ? title.slice(0, 47).trimEnd() + "…" : title;
  const from = scout ? ` from ${scout}` : "";
  const lead = n === 1 ? `the ${t}${from} leaves Finds tomorrow.` : `${n} picks leave Finds tomorrow, including the ${t}${from}.`;
  const hi = name ? `${name}, ${lead}` : lead[0].toUpperCase() + lead.slice(1);
  return `${hi} ${n === 1 ? "Save it if you want to keep it." : "Save the ones you want to keep."}`.slice(0, 480);
}

/** At 6 PM local, people with notifications on who didn't open Baget today hear once about unsaved picks that age out
 *  in the next day, at most every 3 days. */
export async function leavingNudges(now = new Date()): Promise<number> {
  const tokens = await db.select<{ user_id: string }>("device_tokens", "select=user_id&limit=2000").catch(() => []);
  const ids = [...new Set(tokens.map((t) => t.user_id))];
  if (!ids.length) return 0;
  const people = await db.select<{ id: string; tz: string; display_name?: string; last_leaving_on: string | null }>(
    "profiles", `select=id,tz,display_name,last_leaving_on&id=in.(${ids.join(",")})`);
  let sent = 0;
  for (const p of people) {
    const { date, hour } = localNow(p.tz || "America/New_York", now);
    if (hour !== 18) continue;
    if (p.last_leaving_on && Date.parse(date) - Date.parse(p.last_leaving_on) < 3 * 86400_000) continue;
    const opened = await db.select<{ day: string }>("activity_days", `select=day&user_id=eq.${p.id}&day=eq.${date}&limit=1`).catch(() => []);
    if (opened.length) continue;
    const pick = await db.rpc<{ n: number; find_id: string; title: string; scout: string | null } | null>("leaving_picks", { p_user: p.id }).catch(() => null);
    if (!pick?.find_id) continue;
    await db.update("profiles", `id=eq.${p.id}`, { last_leaving_on: date }).catch(() => {});
    await db.insert("notes", {
      user_id: p.id, agent_id: null, sender_name: "Leaving tomorrow", kind: "reminder", find_id: pick.find_id,
      body: leavingText(firstName(p.display_name), pick.n, pick.title, pick.scout),
    }, false);
    sent++;
  }
  return sent;
}
