// Delivers notifications to iPhones (APNs) and Android phones (FCM).
//  * {note_id}: called by the database the moment a notification is saved.
//  * {release: true}: called hourly by the scheduler to send notes held overnight by quiet hours.
import { apnsConfigured, lastApns, pemToDer, sendPush, signJWT } from "../_shared/apns.ts";
import { fcmConfigured, lastFcm, sendFcm } from "../_shared/google.ts";
import { HttpError, db, env, handle, isScheduler, json } from "../_shared/platform.ts";
import { leavingNudges, morningDigest, watchCheck } from "../_shared/daily.ts";

interface Note { id: string; user_id: string; body: string; sender_name: string; kind: string; agent_id?: string | null; find_id: string | null; held_for_morning: boolean; pushed_at: string | null }

/** Kinds that always text: things you asked for or that can't wait. */
const ALWAYS = new Set(["friend", "digest", "bought", "feedback", "reminder"]);
/** News about things you're watching: price drops (already bundled and filtered by watchCheck), restocks and release dates.
 *  They text right away, but only a few a day so a burst can't flood the phone; the rest wait in the inbox. */
export const WATCH_KINDS = ["drop", "restock", "dated"];
export const WATCH_DAILY_CAP: Record<string, number> = { daily: 3, best: 3, all: 8 };
export const BEST_MIN_SCORE = 85;
export const BEST_DAILY_CAP = 6;
/** An agent set to "Quiet" texts only finds this strong. */
export const QUIET_MIN_SCORE = 90;

/** Whether a note should buzz the phone, by the person's "How often Baget texts you" setting. */
export async function shouldText(n: Note): Promise<boolean> {
  if (ALWAYS.has(n.kind)) return true;
  // The agent's own setting comes first: off never texts, quiet only for top finds.
  let agentAlerts = "normal";
  if (n.agent_id) {
    const [a] = await db.select<{ alerts: string; paused: boolean }>("agents", `select=alerts,paused&id=eq.${n.agent_id}`);
    if (a?.paused || a?.alerts === "off") return false;
    agentAlerts = a?.alerts ?? "normal";
  }
  if (WATCH_KINDS.includes(n.kind)) {
    const [p] = await db.select<{ settings: Record<string, unknown> | null }>("profiles", `select=settings&id=eq.${n.user_id}`);
    const level = typeof p?.settings?.pushLevel === "string" ? p.settings.pushLevel as string : "daily";
    const cap = WATCH_DAILY_CAP[level] ?? 3;
    const since = new Date(Date.now() - 24 * 3600_000).toISOString();
    const sent = await db.select<{ id: string }>("notes",
      `select=id&user_id=eq.${n.user_id}&pushed_at=gt.${since}&push_skipped=eq.false&kind=in.(${WATCH_KINDS.join(",")})&limit=${cap + 1}`);
    return sent.length < cap;
  }
  if (agentAlerts === "quiet") {
    if (!n.find_id) return false;
    const [f] = await db.select<{ score: number }>("finds", `select=score&id=eq.${n.find_id}`);
    return !!f && f.score >= QUIET_MIN_SCORE;
  }
  const [p] = await db.select<{ settings: Record<string, unknown> | null }>("profiles", `select=settings&id=eq.${n.user_id}`);
  const level = typeof p?.settings?.pushLevel === "string" ? p.settings.pushLevel as string : "daily";
  if (level === "all") return true;
  if (level === "daily") return false;
  // "best": strong matches only, and only a few a day.
  if (!n.find_id) return false;
  const [f] = await db.select<{ score: number }>("finds", `select=score&id=eq.${n.find_id}`);
  if (!f || f.score < BEST_MIN_SCORE) return false;
  const since = new Date(Date.now() - 24 * 3600_000).toISOString();
  const today = await db.select<{ id: string }>("notes",
    `select=id&user_id=eq.${n.user_id}&pushed_at=gt.${since}&push_skipped=eq.false&kind=in.(release,available,steal,watch)&limit=${BEST_DAILY_CAP + 1}`);
  return today.length < BEST_DAILY_CAP;
}

/** For a find's notification: the line under the agent's name ("Air Jordan 1 Low OG · $150 · Nike")
 *  and the product photo, which the app's notification extension downloads and attaches. */
export async function findInfo(findId: string): Promise<{ subtitle: string; image: string }> {
  const [f] = await db.select<{ listing: { title: string; price: number | null; source: string; image_url: string | null } | null }>(
    "finds", `select=listing:listings(title,price,source,image_url)&id=eq.${findId}`).catch(() => []);
  const l = f?.listing;
  if (!l?.title) return { subtitle: "", image: "" };
  const title = l.title.length > 44 ? l.title.slice(0, 43).trimEnd() + "…" : l.title;
  const subtitle = [title, l.price ? `$${Math.round(l.price).toLocaleString("en-US")}` : "", l.source].filter(Boolean).join(" · ").slice(0, 90);
  const image = l.image_url && /^https:\/\//.test(l.image_url) && l.image_url.length < 1000 ? l.image_url : "";
  return { subtitle, image };
}
export const findSubtitle = async (findId: string) => (await findInfo(findId)).subtitle;

export async function deliver(noteId: string): Promise<number> {
  const [n] = await db.select<Note>("notes", `select=*&id=eq.${noteId}`);
  if (!n || n.held_for_morning || n.pushed_at) return 0;
  if (n.kind === "learned") {   // the app already showed it; just mark it handled
    await db.update("notes", `id=eq.${n.id}`, { pushed_at: new Date().toISOString() });
    return 0;
  }
  if (!(await shouldText(n))) {
    // Stays in the inbox; just doesn't buzz the phone.
    await db.update("notes", `id=eq.${n.id}`, { pushed_at: new Date().toISOString(), push_skipped: true });
    return 0;
  }
  const tokens = (await db.select<{ token: string; environment: string; platform?: string }>("device_tokens", `select=token,environment,platform&user_id=eq.${n.user_id}`))
    .filter((t) => (t.platform === "android" ? fcmConfigured() : apnsConfigured()));
  if (!tokens.length) return 0;
  const unread = await db.select<{ id: string }>("notes", `select=id&user_id=eq.${n.user_id}&read=eq.false&limit=99`);
  const info = n.find_id ? await findInfo(n.find_id) : { subtitle: "", image: "" };
  const subtitle = n.kind === "digest" ? "" : info.subtitle;
  const payload = {
    ...(info.image ? { image: info.image } : {}),
    aps: { alert: { title: n.sender_name || "Baget", ...(subtitle ? { subtitle } : {}), body: n.body },
           ...(info.image ? { "mutable-content": 1 } : {}), "content-available": 1, sound: "default", badge: unread.length, "thread-id": n.kind === "friend" ? "friends" : "finds" },
    noteID: n.id,
    findID: n.find_id,
  };
  let sent = 0, failed = 0;
  // Android draws the notification itself from these fields (see BagetMessagingService).
  const data: Record<string, string> = {
    noteID: n.id, title: n.sender_name || "Baget", body: n.body, thread: n.kind === "friend" ? "friends" : "finds",
    ...(subtitle ? { subtitle } : {}), ...(info.image ? { image: info.image } : {}), ...(n.find_id ? { findID: n.find_id } : {}),
  };
  for (const t of tokens) {
    const r = t.platform === "android" ? await sendFcm(t.token, data, n.id) : await sendPush(t.token, t.environment, payload, n.id);
    if (r === "sent") sent++;
    if (r === "failed") failed++;
    if (r === "drop-token") await db.remove("device_tokens", `token=eq.${t.token}`);
  }
  // Only mark it done if it reached a phone (or there's nothing left to try); otherwise the hourly job retries it.
  if (sent > 0 || failed === 0) await db.update("notes", `id=eq.${n.id}`, { pushed_at: new Date().toISOString() });
  return sent;
}

/** For the Diagnose workflow: is the push key usable? Reports shapes and errors, never the key. */
async function diagnose() {
  const p8 = env("APNS_KEY_P8") ?? "", kid = env("APNS_KEY_ID") ?? "", team = env("APNS_TEAM_ID") ?? "";
  const out: Record<string, unknown> = { keyChars: p8.length, keyIdLength: kid.length, teamIdLength: team.length, topic: env("APNS_TOPIC") ?? null };
  try {
    out.derBytes = pemToDer(p8).length;
    await signJWT(p8, kid, team, Math.floor(Date.now() / 1000));
    out.signs = true;
    // Send one real test notification to the admins' own iPhones (never to testers) and report what Apple said.
    const devices = await db.select<{ token: string; environment: string }>("device_tokens", `select=token,environment&platform=eq.ios&user_id=in.(${await adminIDs()})&limit=3`);
    out.tests = [];
    for (const d of devices) {
      const r = await sendPush(d.token, d.environment, { aps: { alert: { title: "Baget", body: "Notifications are on. Your squad will text you here." }, sound: "default" } });
      (out.tests as unknown[]).push({ environment: d.environment, tokenLength: d.token.length, result: r, apple: lastApns });
    }
  } catch (e) {
    out.signs = false;
    out.error = String((e as Error).message).slice(0, 200);
  }
  // Android: send one test notification to each registered Android phone.
  out.fcm = fcmConfigured();
  if (fcmConfigured()) {
    try {
      const phones = await db.select<{ token: string }>("device_tokens", `select=token&platform=eq.android&user_id=in.(${await adminIDs()})&limit=3`);
      out.androidTests = [];
      for (const d of phones) {
        const r = await sendFcm(d.token, { title: "Baget", body: "Notifications are on. Your squad will text you here.", noteID: crypto.randomUUID() });
        (out.androidTests as unknown[]).push({ tokenLength: d.token.length, result: r, google: lastFcm });
      }
    } catch (e) { out.fcmError = String((e as Error).message).slice(0, 200); }
  }
  return out;
}

/** The admins' user ids (comma-separated, for a PostgREST in.() filter): test pushes only ever go to them. */
async function adminIDs(): Promise<string> {
  const admins = await db.select<{ user_id: string }>("app_admins", "select=user_id");
  return admins.map((a) => a.user_id).join(",") || "00000000-0000-0000-0000-000000000000";
}

export const handler = handle(async (req) => {
  if (!isScheduler(req)) throw new HttpError(401, "Not allowed");
  if (!apnsConfigured() && !fcmConfigured()) return json({ sent: 0, note: "Push not configured" });
  const body = await req.json().catch(() => ({})) as { note_id?: string; release?: boolean; diagnose?: boolean };
  if (body.diagnose) return json(await diagnose());
  if (body.release) {
    const ids = await db.rpc<string[]>("release_held_notes", {});
    let sent = 0, failed = 0;
    const tryDeliver = async (id: string) => { try { sent += await deliver(id); } catch (e) { failed++; console.error("push", (e as Error).message); } };
    for (const id of (ids ?? []).slice(0, 200)) await tryDeliver(typeof id === "string" ? id : (id as { release_held_notes: string }).release_held_notes);
    // Retry the newest few texts from the last 12 hours that never went out (for example while the push key was being fixed).
    const since = new Date(Date.now() - 12 * 3600_000).toISOString();
    const stuck = await db.select<{ id: string }>("notes",
      `select=id&pushed_at=is.null&held_for_morning=eq.false&kind=neq.learned&created_at=gt.${since}&order=created_at.desc&limit=5`);
    for (const n of stuck) await tryDeliver(n.id);
    // Hourly extras: the 8am "Today's Drop" text, and price checks on watched finds (each saves a note that pushes itself).
    const digests = await morningDigest().catch((e) => { console.error("digest", e); return 0; });
    const watch = await watchCheck().catch((e) => { console.error("watch", e); return { checked: 0, drops: 0 }; });
    const leaving = await leavingNudges().catch((e) => { console.error("leaving", e); return 0; });
    return json({ released: ids?.length ?? 0, retried: stuck.length, sent, failed, digests, watch, leaving });
  }
  if (!body.note_id || !/^[0-9a-f-]{36}$/i.test(body.note_id)) throw new HttpError(400, "note_id required");
  return json({ sent: await deliver(body.note_id) });
});
