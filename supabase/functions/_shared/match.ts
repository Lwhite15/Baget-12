// Matching, sizes and friend-style texts. Mirrors Baget/Engine/Engine.swift so the phone and the server
// score finds the same way. Plain TypeScript (its one import is plain too): runs on Supabase (Deno) and in tests (Node).
import { isAdultListing } from "./adult.ts";
import { isWeapon } from "./weapons.ts";

export type Category = "sneakers" | "apparel" | "fragrance" | "watches" | "cars" | "furniture" | "accessories" | "collectibles";
export const CATEGORIES: Category[] = ["sneakers", "apparel", "fragrance", "watches", "cars", "furniture", "accessories", "collectibles"];

export interface Agent {
  id: string;
  user_id: string;
  name: string;
  mission_category: Category | null;
  mission_custom: string | null;
  keywords: string[];
  traits: string[];
  makers: string[];
  creators: string[];
  size: string;
  mode: "alert" | "ask" | "auto";
  voice: "hype" | "chill" | "straight";
  learned: Record<string, number>;
  /** Style details learned from "Not this product" passes (counts 1-3; see style_details in the database). */
  avoid?: Record<string, number>;
  /** Things they ruled out in their own words ("no Jordans"): never shown. */
  never?: string[] | null;
  price_note: number;
  /** Exact products they said they already love or own: taste clues, never finds (interest scouts only). */
  loves?: string[] | null;
  /** "interest" (default) hunts wide; "specific" stays tight on one thing. */
  focus?: "interest" | "specific";
}

export interface Listing {
  title: string;
  brand: string;
  category: string;
  price: number | null;
  market: number | null;
  source: string;
  url?: string | null;
  drop_at?: string | null;
  sold_out?: boolean;
  creator?: string | null;
  traits: string[];
  tags: string[];
  sizes_in_stock?: string[] | null;
}

export interface Match { score: number; why: string[]; notInSize?: boolean }

interface Info { label: string; sizeRequired: boolean; traitNoun: string; makerNoun: string; creatorVerb: string; creatorNoun: string }
const INFO: Record<Category, Info> = {
  sneakers: { label: "Sneakers", sizeRequired: true, traitNoun: "details", makerNoun: "brand", creatorVerb: "Made with", creatorNoun: "a collaborator" },
  apparel: { label: "Clothing", sizeRequired: true, traitNoun: "details", makerNoun: "label", creatorVerb: "Made with", creatorNoun: "a collaborator" },
  fragrance: { label: "Fragrance", sizeRequired: false, traitNoun: "notes", makerNoun: "house", creatorVerb: "Composed by", creatorNoun: "a perfumer" },
  watches: { label: "Watches", sizeRequired: false, traitNoun: "specs", makerNoun: "manufacture", creatorVerb: "Designed by", creatorNoun: "a designer" },
  cars: { label: "Cars", sizeRequired: false, traitNoun: "specs", makerNoun: "make", creatorVerb: "Built by", creatorNoun: "a builder" },
  furniture: { label: "Furniture", sizeRequired: false, traitNoun: "details", makerNoun: "maker", creatorVerb: "Designed by", creatorNoun: "a designer" },
  accessories: { label: "Accessories", sizeRequired: false, traitNoun: "details", makerNoun: "maker", creatorVerb: "Designed by", creatorNoun: "a designer" },
  collectibles: { label: "Collectibles", sizeRequired: false, traitNoun: "details", makerNoun: "brand", creatorVerb: "By", creatorNoun: "an artist" },
};
const CUSTOM: Info = { label: "Custom", sizeRequired: false, traitNoun: "traits", makerNoun: "maker", creatorVerb: "By", creatorNoun: "a creator" };

export function info(c: string | null | undefined): Info {
  return c && (CATEGORIES as string[]).includes(c) ? INFO[c as Category] : CUSTOM;
}
export function missionLabel(a: Agent): string { return a.mission_category ? INFO[a.mission_category].label : (a.mission_custom ?? ""); }

// ── text ──
const STOP = new Set(["the", "and", "for", "any", "all", "with", "new", "old", "from", "that", "stuff", "things"]);
export function norm(s: string): string {
  return (s ?? "").normalize("NFD").replace(/[̀-ͯ]/g, "").toLowerCase().trim();
}
export function loose(a: string, b: string): boolean {
  const x = norm(a), y = norm(b);
  return !!x && !!y && (x.includes(y) || y.includes(x));
}
/** A product's style tag matches a style the scout looks for only if it says at least as much: every word of the scout's
 *  ("bitty pop") must be in the product's ("bitty pop 4-pack"). The old two-way substring check let a record's
 *  genre "pop" count as the scout's "bitty pop". */
/** A real style word ("kool grey", "true retro"), not a store's internal tag ("filter-gender_men", "dev-season-aw26",
 *  "brand_nike jordan"). Store tags leaked into scouts' taste and into reasons like "Shares your brand_new balance details". */
export function realTrait(t: string): boolean {
  const s = t.trim();
  return s.length >= 2 && s.length <= 30 && !/[_:=|/]/.test(s) && !/^\d+$/.test(s)
    && !/^(dev|filter|seg|alttext|attribute|category|department|color|colour|brand|collection|drop|tag|type|size|gender|style|sku|season|swatch|[a-z])-/i.test(s)
    // Store bookkeeping ("exclude", "in-stock-lexington", "raffles", "no-discount", "bfcm"), never a style.
    && !STORE_TAG.test(s) && (s.match(/-/g) ?? []).length < 2;
}
const STORE_TAG = /^(#.*|all .*|(?:sealed|original|new sealed) box|\d+(?:\.\d+)? ?(?:fl ?)?(?:oz|ml)|exclude[ds]?|excluded?-.*|hidden|hide|hide-.*|raffles?|raffle-.*|in-?stock.*|instock.*|out-?of-?stock.*|sold-?out|pre-?order.*|backorder.*|restock.*|launch.*|release.*|online.*|in-?store.*|store-.*|clearance|final-?sale|no-?discount.*|nodiscount|no-?sale|sale|on-?sale|new|new-?arrivals?|bfcm|black-?friday|cyber-?monday|vip.*|wholesale.*|gift-?card.*|yotpo.*|badge.*|label-.*|promo.*|limit-.*|max-.*|qty.*|shipping.*|ships-.*|free-?shipping|oversized-?shipping|returns?.*|non-?returnable|meta.*|feed.*|google.*|facebook.*|klaviyo.*|searchanise.*|boost.*|algolia.*|judgeme.*|reviews?.*|pf-.*|spo-.*|__.*)$/i;

/** Made for kids: youth, grade school (GS), preschool (PS), toddler (TD), infant, little/big kids, boys', girls'. */
export function kidsItem(text: string): boolean {
  return /\b(youth|grade ?school|pre-?school|toddlers?|infants?|little kids?|big kids?|kids'?|children'?s|boys'?|girls'?)\b|\((?:gs|ps|td|bp)\)|\b(?:gs|ps|td)\b(?= |$)/i.test(text);
}
/** A scout hunting for a child (or gifts for one), so kids' products are what it wants. */
export function wantsKids(a: Agent): boolean {
  return kidsItem([a.mission_custom ?? "", a.size ?? "", ...a.keywords, ...a.traits].join(" ")) || /\b(son|daughter|nephew|niece|grandkid|grandson|granddaughter|kid|child)\b/i.test(a.mission_custom ?? "");
}

export function traitMatch(scoutTrait: string, productTrait: string): boolean {
  const need = traitWords(scoutTrait), have = traitWords(productTrait);
  return need.size > 0 && [...need].every((w) => have.has(w));
}
/** A style tag's words, remembered: a store catalog compares the same few hundred tags with every scout, and splitting
 *  them again for each pair was half the CPU of reading the catalogs. */
const traitWordsSeen = new Map<string, Set<string>>();
function traitWords(t: string): Set<string> {
  let w = traitWordsSeen.get(t);
  if (!w) {
    if (traitWordsSeen.size >= 5000) traitWordsSeen.clear();
    traitWordsSeen.set(t, w = new Set(words(t)));
  }
  return w;
}
export function words(q: string): string[] {
  return norm(q).split(/[\s,]+/).filter((w) => w.length > 1 && !STOP.has(w)).map((w) => (w.endsWith("s") && w.length > 2 ? w.slice(0, -1) : w));
}
function haystack(l: Listing): string {
  return norm([l.title, l.brand, info(l.category).label, l.creator ?? "", ...l.traits, ...l.tags].join(" "));
}

// ── sizes ──
const EU_US: Record<string, number> = { "36": 4, "36.5": 4.5, "37.5": 5, "38": 5.5, "38.5": 6, "39": 6.5, "40": 7, "40.5": 7.5, "41": 8, "42": 8.5,
  "42.5": 9, "43": 9.5, "44": 10, "44.5": 10.5, "45": 11, "45.5": 11.5, "46": 12, "47": 12.5, "47.5": 13, "48": 13.5, "48.5": 14, "49": 15 };
/** "US M 10.5", "US W 12", "UK 9.5", "EU 44.5", "10.5" → US men's. */
export function shoeUS(s: string | null | undefined): number | null {
  const up = (s ?? "").toUpperCase();
  const m = up.match(/(\d+(?:\.5)?)/);
  if (!m) return null;
  const n = parseFloat(m[1]);
  if (up.includes("EU")) return EU_US[m[1]] ?? null;
  if (up.includes("UK")) return n + 1;
  if (/\bW\b|WOMEN|WMNS/.test(up)) return n - 1.5;
  return n;
}
export function topSize(s: string | null | undefined): string | null {
  const m = (s ?? "").toUpperCase().replace("2XL", "XXL").match(/\b(XXS|XS|S|M|L|XL|XXL)\b/);
  return m ? m[1] : null;
}
export function sizeRequired(a: Agent): boolean { return !!a.mission_category && INFO[a.mission_category].sizeRequired; }
export function hasSize(a: Agent): boolean {
  if (a.mission_category === "sneakers") return shoeUS(a.size) !== null;
  if (a.mission_category === "apparel") return topSize(a.size) !== null || /\d+\s*x\s*\d+/i.test(a.size ?? "");
  return true;
}
/** true = in stock in your size, false = not, null = unknown or not applicable. */
export function sizeFit(a: Agent, l: Listing): boolean | null {
  const stock = l.sizes_in_stock;
  if (!stock || stock.length === 0) return null;
  if (l.category === "sneakers") {
    const mine = shoeUS(a.size);
    if (mine === null) return null;
    return stock.some((s) => shoeUS(s) === mine);
  }
  if (l.category === "apparel") {
    const mine = topSize(a.size);
    if (!mine) return null;
    return stock.some((s) => topSize(s) === mine);
  }
  return null;
}

// ── matching ──
/** Words that say little about WHAT someone wants (colors, sizes, conditions): they can't carry a match alone. */
const GENERIC = new Set(["black", "white", "red", "blue", "green", "grey", "gray", "brown", "pink", "purple", "orange", "yellow", "gold",
  "silver", "beige", "cream", "tan", "navy", "dark", "light", "new", "used", "vintage", "rare", "cheap", "best", "good", "nice", "small",
  "large", "big", "mini", "size", "men", "women", "mens", "womens", "man", "woman", "kid", "kids", "pair", "set", "deal", "sale", "find",
  "finds", "classic", "original", "authentic", "limited", "edition", "style", "look", "like", "cool"].map((w) => w.endsWith("s") && w.length > 2 ? w.slice(0, -1) : w));

/** A typed-in mission covers a product only when its distinctive words are in the product, whole words only:
 *  both of them for a one- or two-word mission ("Dior glasses"), at least two for longer ones. */
const tokens = (s: string) => words(norm(s).replace(/[^a-z0-9.]+/g, " "));
export function missionCovers(mission: string, hay: string): boolean {
  const all = tokens(mission);
  const sig = all.filter((w) => !GENERIC.has(w));
  const have = new Set(tokens(hay));
  const use = sig.length ? sig : all;
  if (!use.length) return false;
  const hits = use.filter((w) => have.has(w)).length;
  return hits >= Math.min(use.length, 2);
}

export function covers(a: Agent, l: Listing): boolean {
  if (a.mission_category) return a.mission_category === l.category;
  return missionCovers(a.mission_custom ?? "", haystack(l));
}
/** The app's language, for what scouts write to them. English is the default (null). */
export const LANG_NAMES: Record<string, string> = {
  es: "Spanish", fr: "French", ko: "Korean", vi: "Vietnamese", "zh-Hans": "Simplified Chinese", "zh-Hant": "Traditional Chinese",
  ja: "Japanese", th: "Thai", id: "Indonesian", hi: "Hindi", fil: "Filipino",
};
/** "zh-Hans-US", "zh_TW", "fil-PH", "es-MX" → the app's language codes. */
export function langCode(v: unknown): string {
  const c = typeof v === "string" ? v.trim().replace(/_/g, "-").toLowerCase() : "";
  if (!c) return "en";
  if (c.startsWith("zh")) return /hant|-tw|-hk|-mo/.test(c) ? "zh-Hant" : "zh-Hans";
  if (c.startsWith("fil") || c.startsWith("tl")) return "fil";
  return c.slice(0, 2);
}
export function langOf(v: unknown): string | null {
  return LANG_NAMES[langCode(v)] ?? null;
}

/** Who they shop for, from setup (their Men's/Women's pick, or what they said and showed). */
export type Dept = "women" | "men" | null;
export function deptOf(settings: Record<string, unknown> | null | undefined): Dept {
  const d = settings?.department;
  return d === "women" || d === "men" ? d : null;
}
/** Categories where a product is made for one department. */
const GENDERED = new Set(["sneakers", "apparel", "accessories", "fragrance"]);
/** A product clearly for the other department ("Men's", "WMNS", "for women"…); unisex is fine for everyone. */
export function wrongDept(text: string, dept: Dept, category?: string | null): boolean {
  if (!dept || (category && !GENDERED.has(category))) return false;
  const t = norm(text);
  if (/\bunisex\b/.test(t)) return false;
  return dept === "women"
    ? /\b(men'?s|mens|for men|for him|homme|man's)\b/.test(t)
    : /\b(women'?s|womens|wmns|for women|for her|ladies|lady's|femme|girls'?)\b/.test(t);
}

/** The most they'd spend on one item: the budget picked in setup, else "under $80" / "under $6k" in their own words. */
export function budgetOf(a: Agent): number | null {
  if (a.price_note > 0) return a.price_note;
  const text = [a.mission_custom ?? "", ...a.keywords, ...a.traits].join(" ").toLowerCase();
  const m = text.match(/\b(?:under|below|less than|max|up to)\s*\$\s?(\d[\d,]*(?:\.\d+)?)\s*(k)?\b/);
  if (!m) return null;
  const n = parseFloat(m[1].replace(/,/g, "")) * (m[2] ? 1000 : 1);
  return n >= 5 ? n : null;
}
/** The least they want to spend on one item, when they said one ("$250 and up", "over $250", "$250+", "at least $250"). */
export function minBudgetOf(a: Agent): number | null {
  const text = [a.mission_custom ?? "", ...a.keywords, ...a.traits].join(" ").toLowerCase();
  const m = text.match(/\$\s?(\d[\d,]*(?:\.\d+)?)\s*(k)?\s*(?:\+|and up|or more|and above|plus)/)
    ?? text.match(/\b(?:over|above|at least|min(?:imum)?|starting at|from)\s*\$\s?(\d[\d,]*(?:\.\d+)?)\s*(k)?\b/);
  if (!m) return null;
  const n = parseFloat(m[1].replace(/,/g, "")) * (m[2] ? 1000 : 1);
  return n >= 5 ? n : null;
}

/** A product page's path as words ("/products/serene-santal-sample-decants" → "products serene santal sample decants"). */
export function pagePath(url: string | null | undefined): string {
  try { return new URL(url ?? "").pathname.replace(/[-_/]+/g, " ").trim(); } catch { return ""; }
}

/** Style details a pass or a like can teach (same list as public.style_details in the database). */
export const STYLE_DETAILS: string[] = ["black", "white", "red", "blue", "green", "pink", "purple", "yellow", "orange", "brown", "beige", "cream", "grey", "gray", "navy", "olive", "tan", "gold", "silver", "burgundy", "camo", "neon", "multicolor", "leather", "suede", "canvas", "mesh", "knit", "nylon", "denim", "wool", "cotton", "fleece", "velvet", "patent", "gore-tex", "rubber", "titanium", "ceramic", "linen", "corduroy", "sherpa", "cashmere", "chunky", "slim", "oversized", "cropped", "high-top", "low-top", "platform", "retro", "vintage", "minimalist", "graphic", "logo", "distressed", "tie-dye", "floral", "striped", "plaid", "sporty", "puffer", "quilted", "hooded", "slip-on", "boots", "sandals", "clogs", "loafers", "oud", "vanilla", "rose", "musk", "amber", "citrus", "tobacco", "patchouli", "sandalwood", "vetiver", "lavender", "jasmine", "coffee", "gourmand", "aquatic", "powdery", "smoky", "sweet", "fruity", "woody", "spicy", "leathery", "incense", "cherry", "coconut", "chronograph", "diver", "dress watch", "quartz", "automatic", "gmt", "field watch", "smartwatch", "skeleton"];

/** The style details in a product's title and tags ("Black suede high-top" → black, high-top, suede). */
export function styleDetails(title: string, traits: string[] = []): string[] {
  const text = `${title} ${traits.join(" ")}`;
  let d = detailsSeen.get(text);
  if (!d) {
    const hay = ` ${text.toLowerCase().replace(/[^a-z0-9-]+/g, " ")} `;
    d = [...new Set(STYLE_DETAILS.filter((w) => hay.includes(` ${w} `)).map((w) => w === "gray" ? "grey" : w))].sort();
    if (detailsSeen.size >= 2000) detailsSeen.clear();
    detailsSeen.set(text, d);
  }
  return [...d];
}
/** Remembered per product for the same reason as traitWords: every scout that has passed on things asks about each one. */
const detailsSeen = new Map<string, string[]>();

/** Samples, decants, minis and travel sizes: not the product itself, unless that's what they're hunting. */
const PARTIAL = /\b(samples?|decants?|decanted|vials?|minis?|miniatures?|travel[- ]size|travel spray|atomi[sz]ers?|sampler|discovery set|\d+\s?x\s?\d+(?:\.\d+)?\s?ml|[1-9](?:\.\d+)?\s?ml)\b/i;
/** Words that describe a whole category, not a taste ("perfume", "men", "low top sneakers"): true of nearly everything
 *  in it, so they say nothing about fit. Stores' own tags are full of them, and they were pushing plain catalog items to 98. */
const CATEGORY_WORDS = new Set(["perfume", "perfumes", "perfume & cologne", "cologne", "colognes", "fragrance", "fragrances", "eau de parfum", "eau de toilette", "edp", "edt",
  "men", "mens", "men's", "women", "womens", "women's", "unisex", "adult", "adults", "footwear", "shoe", "shoes", "sneaker", "sneakers", "low top sneaker", "low top sneakers",
  "high top sneakers", "clothing", "clothes", "apparel", "accessories", "watch", "watches", "furniture", "collectible", "collectibles", "toy", "toys",
  "primary", "inventory", "affordable", "top rated", "new release", "gift ready"]);
export const genericWord = (t: string) => CATEGORY_WORDS.has(t.trim().toLowerCase());

/** The very product they told us they already love: finding it for them isn't a find. */
export function alreadyLoved(a: Agent, title: string): boolean {
  if (a.focus === "specific" || !a.loves?.length) return false;
  const have = new Set(norm(title).split(/[^\p{L}\p{N}]+/u));
  return a.loves.some((p) => {
    const w = norm(p).split(/[^\p{L}\p{N}]+/u).filter(Boolean);
    return (w.length >= 2 || (w[0]?.length ?? 0) >= 5) && w.every((x) => have.has(x));
  });
}

export function partialProduct(a: Agent, title: string): boolean {
  if (!PARTIAL.test(title)) return false;
  return !PARTIAL.test([a.mission_custom ?? "", ...a.keywords, ...a.traits].join(" "));
}

/** How much the scout knows that a product could actually match: keywords, brands, styles. */
export function specifics(a: Agent): number {
  return a.keywords.filter(Boolean).length + a.makers.length + a.traits.length;
}

export function intel(a: Agent): number {
  let k = 26 + Math.min(a.keywords.length, 5) * 6 + ((a.size || !sizeRequired(a)) ? 10 : 0) +
    Math.min(a.traits.length, 5) * 6 + Math.min(a.makers.length, 3) * 5 + Math.min(a.creators.length, 2) * 5;
  return Math.min(100, k);
}
/** own: the scout found this on its own hunt for this mission (not a store feed or another scout's product). A typed-in
 *  mission ("outdoor gear") then counts as covered: the scout searched for exactly that, and demanding the mission's own
 *  words in every product title left whole scouts with nothing. Without a size yet, sneaker and clothing scouts still
 *  find things (fit unknown) instead of going silent; the app keeps asking for the size. */
/** "jordans" rules out "Air Jordan 1"; "field watches" rules out "Seiko Field Watch". Whole words in the title or brand,
 *  one or many, the same as never_pattern in the database. Not if the scout was also asked for it. */
export function ruledOut(a: Agent, l: { title: string; brand: string }): boolean {
  if (!a.never?.length) return false;
  const plain = (s: string) => norm(s).replace(/[^\p{L}\p{N}]+/gu, " ").trim();
  const hay = ` ${plain(`${l.title} ${l.brand}`)} `;
  const asked = ` ${plain([...a.keywords, ...a.traits, ...a.makers, ...(a.loves ?? []), a.mission_custom ?? ""].join(" , "))} `;
  return a.never.some((n) => {
    const w = plain(n).replace(/(ch|sh|x|ss)es$|([^s])s$/, "$1$2");
    if (w.length < 3) return false;
    const has = (text: string) => ["", "s", "es"].some((end) => text.includes(` ${w}${end} `));
    return has(hay) && !has(asked);
  });
}

export function match(a: Agent, l: Listing, photoTags: string[] = [], opts: { own?: boolean; dept?: Dept } = {}): Match | null {
  if (isWeapon(l)) return null;         // nor guns, suppressors, ammo or gun parts (app store rules)
  if (isAdultListing(l)) return null;   // never adult content, whatever the scout asked for
  if (ruledOut(a, l)) return null;      // nor anything they said they never want
  if (!(opts.own && !a.mission_category) && !covers(a, l)) return null;
  if (wrongDept(`${l.title} ${l.traits.join(" ")}`, opts.dept ?? null, a.mission_category)) return null;
  // Youth and grade-school pairs for a scout hunting adult sizes (a men's 10) are noise; kids' scouts still get them.
  if (kidsItem(`${l.title} ${pagePath(l.url)}`) && !wantsKids(a)) return null;
  const fit = sizeFit(a, l);
  if (fit === false) return { score: 0, why: [`Not in stock in your size (${a.size})`], notInSize: true };
  // Their budget is a real limit: well over it is out; a little over (a standout deal) is allowed but ranks lower.
  const cap = budgetOf(a);
  if (cap && l.price && l.price > cap * 1.5) return null;
  // A floor they set ("$250 and up") is a real limit too.
  const floor = minBudgetOf(a);
  if (floor && l.price && l.price < floor * 0.85) return null;
  // The page counts too: a store's "…-sample-decants" page shows the sample sizes first, whatever the title says.
  if ((a.mission_category === "fragrance" || l.category === "fragrance") && partialProduct(a, `${l.title} ${pagePath(l.url)} ${/decant/i.test(`${l.source} ${l.traits.join(" ")}`) ? "decant" : ""}`)) return null;
  if (alreadyLoved(a, l.title)) return null;
  const inf = info(l.category);
  const why: string[] = [];
  let pts = 0;
  const hay = norm([l.title, l.brand, ...l.tags, ...l.traits].join(" "));
  const hits = a.keywords.filter((k) => k && !genericWord(k) && hay.includes(norm(k)));
  if (hits.length) { pts += hits.length * 12; why.push(`Matches your keywords: ${hits.slice(0, 3).join(", ")}`); }
  if (a.makers.some((m) => loose(m, l.brand))) { pts += 20; why.push(`From ${l.brand}, a ${inf.makerNoun} you like`); }
  if (l.creator && a.creators.some((c) => loose(c, l.creator!))) { pts += 18; why.push(`${inf.creatorVerb} ${l.creator}, ${inf.creatorNoun} you follow`); }
  // The word check comes first: it's remembered, and it rules out nearly every pair.
  const sharedAll = a.traits.filter((t) => l.traits.some((x) => traitMatch(t, x) && realTrait(x)) && realTrait(t));
  const shared = sharedAll.filter((t) => !genericWord(t));
  // Category words only prove it's the right kind of thing: a little credit once, and never a reason.
  const rightKind = shared.length < sharedAll.length || a.keywords.some((k) => k && genericWord(k) && hay.includes(norm(k)));
  if (rightKind) pts += 9;
  if (shared.length) {
    pts += shared.length * 9;
    const photo = new Set(photoTags.map(norm));
    const fromPhotos = shared.filter((t) => photo.has(norm(t)));
    const fromBrief = shared.filter((t) => !photo.has(norm(t)));
    if (fromBrief.length) why.push(`Shares your ${fromBrief.join(", ")} ${inf.traitNoun}`);
    if (fromPhotos.length) why.push(`Like your taste photos: ${fromPhotos.join(", ")}`);
  }
  if (a.mission_custom && why.length === 0) { pts += 14; why.push(`Fits your mission: ${a.mission_custom}`); }
  const learned = a.learned ?? {};
  // Each tag is looked up once, and not at all for a scout that hasn't learned anything yet.
  const keys = Object.keys(learned).length ? [...l.traits, l.brand].map((k) => ({ k, n: learned[norm(k)] ?? 0 })) : [];
  const liked = keys.filter((x) => x.n > 0), disliked = keys.filter((x) => x.n < 0);
  if (liked.length) { pts += liked.reduce((t, x) => t + Math.min(3, x.n) * 6, 0); why.push(`You've gone for ${liked.slice(0, 3).map((x) => x.k).join(", ")} before`); }
  // One pass is a nudge; from two on it counts in full.
  if (disliked.length) pts += disliked.reduce((t, x) => t + (x.n > -2 ? -3 : Math.max(-3, x.n) * 8), 0);
  const twice = disliked.filter((x) => x.n <= -2);
  if (twice.length) { why.push(`Heads up: you passed on ${twice.slice(0, 2).map((x) => x.k).join(", ")} before`); }
  // Details they've passed on more than once ("Not this product" on two black, suede things): steer away from them.
  const avoid = a.avoid ?? {};
  const avoided = Object.values(avoid).some((n) => n >= 2) ? styleDetails(l.title, l.traits).filter((d) => (avoid[d] ?? 0) >= 2) : [];
  if (avoided.length) pts -= avoided.reduce((t, d) => t + (Math.min(3, avoid[d]) - 1) * 10, 0);
  if (fit === true) why.push(`In stock in your size, ${a.size}`);
  if (cap && l.price && l.price > cap * 1.1) { pts -= 25; why.push(`A bit over your $${Math.round(cap).toLocaleString("en-US")} budget`); }
  const boost = intel(a);
  if (why.length === 0 || (why.length === 1 && fit === true)) {
    // Nothing about it matches what they told the scout. A scout with specific taste (Funko chase variants) shouldn't
    // be handed whatever else shares the category (vinyl records labeled "collectibles"); only a scout that knows
    // little yet takes broad matches.
    if (specifics(a) >= 3 && !rightKind) return null;
    if (rightKind) return { score: Math.max(5, Math.min(98, Math.round(35 + pts * 0.55 + boost * 0.1))), why: ["Broad mission match only", ...why] };
    return { score: Math.round(28 + boost * 0.12), why: ["Broad mission match only", ...why] };
  }
  return { score: Math.max(5, Math.min(98, Math.round(35 + pts * 0.55 + boost * 0.1))), why };
}

// ── friend-style texts ──
export type Kind = "release" | "available" | "steal" | "watch" | "restock" | "bought" | "budget" | "learned";
export function kindFor(l: Listing, now = Date.now()): Kind {
  if (l.sold_out) return "watch";
  if (l.drop_at && Date.parse(l.drop_at) > now) return "release";
  if (l.price && l.market && l.market > l.price * 1.2) return "steal";
  return "available";
}
export function whenText(l: Listing, now = Date.now()): string {
  if (!l.drop_at) return "soon";
  const m = (Date.parse(l.drop_at) - now) / 60000;
  if (m <= 0) return "right now";
  if (m < 60) return `in ${Math.ceil(m)} minutes`;
  if (m < 1440) return `in about ${Math.round(m / 60)} hours`;
  return m < 2880 ? "tomorrow" : "this week";
}
function money(v: number | null): string {
  return v == null ? "price TBA" : "$" + Math.round(v).toLocaleString("en-US");
}
export function hookFor(a: Agent, l: Listing): string {
  const t = l.traits.find((x) => a.traits.some((y) => loose(x, y)));
  if (t) return t;
  if (a.makers.some((m) => loose(m, l.brand))) return l.brand;
  return l.traits[0] ?? l.brand;
}
/** First name only, and only when it looks like a name (no handles, emails or "The ..."). */
export function firstName(display?: string | null): string {
  const w = (display ?? "").trim().split(/\s+/).find((x) => !/^(the|mr|mrs|ms|dr)\.?$/i.test(x)) ?? "";
  return /^[A-Za-zÀ-ÿ'’-]{2,20}$/.test(w) ? w[0].toUpperCase() + w.slice(1) : "";
}

export function friendLine(a: Agent, kind: Kind, l: Listing, score = 0, now = Date.now()): string {
  const t = l.title, src = l.source, price = money(l.price), when = whenText(l, now);
  const pct = l.price && l.market ? Math.round((1 - l.price / l.market) * 100) : 0;
  const v = a.voice;
  switch (kind) {
    case "release":
      return v === "hype" ? `The ${t} drops ${when} at ${src}. Get ready. Want a text when it does?`
        : v === "straight" ? `${t} releases ${when} at ${src}, ${price}.`
        : `Heads up, the ${t} drops ${when} at ${src}. Want a text when it does?`;
    case "steal":
      return v === "hype" ? `Okay this is a steal: the ${t} is ${price}, about ${pct}% under what it trades for. Don't sleep on it.`
        : v === "straight" ? `${t}: asking ${price}, market ${money(l.market)}. About ${pct}% under.`
        : `The ${t} is going for ${price}, roughly ${pct}% under market. Worth a look if you still want one.`;
    case "watch":
      return v === "hype" ? `Ugh, the ${t} is sold out right now. I'm camped out for the restock.`
        : v === "straight" ? `${t} is sold out. Restock watch is on.`
        : `The ${t} is sold out right now. I'll keep watching and tell you the second it's back.`;
    case "restock":
      return v === "hype" ? `IT'S BACK. The ${t} just restocked at ${src}. Want me to grab it before it's gone again?`
        : v === "straight" ? `Restock: ${t} at ${src}, ${price}. Tap to review.`
        : `Good news, the ${t} is back in stock at ${src}. Want it?`;
    default:
      return v === "hype" ? `The ${t} is up right now at ${src} for ${price}. Go look!`
        : v === "straight" ? `${t} is available at ${src} for ${price}.${score ? ` ${score}% match.` : ""}`
        : `Spotted the ${t}, ${price} at ${src}.`;
  }
}

/** Hour of day in a timezone, for quiet hours. */
export function localHour(tz: string, now = new Date()): number {
  try {
    return Number(new Intl.DateTimeFormat("en-US", { hour: "numeric", hourCycle: "h23", timeZone: tz }).format(now));
  } catch {
    return now.getUTCHours();
  }
}
export function heldForMorning(kind: Kind, l: Listing, tz: string, quietHours: boolean, now = new Date()): boolean {
  if (!quietHours) return false;
  const urgent = kind === "restock" || (kind === "release" && !!l.drop_at && Date.parse(l.drop_at) - now.getTime() < 90 * 60000);
  if (urgent) return false;
  const h = localHour(tz, now);
  return h >= 22 || h < 8;
}
export const GROUP_OF: Record<Kind, string> = {
  release: "finds", available: "finds", watch: "restocks", restock: "restocks", steal: "steals", bought: "money", budget: "money", learned: "learning",
};
