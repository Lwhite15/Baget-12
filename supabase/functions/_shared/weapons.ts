// Apple (guideline 1.1.3) and Google Play (Dangerous Products) don't allow apps that help sell guns or ammunition, so
// Baget never brings back guns, suppressors, ammo, magazines or gun parts. Sights, slings, lights, holsters, clothing,
// toys and books are fine. The database has the same check (public.is_weapon) as a backstop: keep the lists the same.

/** Always a weapon, part or ammunition, whatever else the title says. */
export const HARD = String.raw`suppressors?|silencers?|fmj|(?:full|total) metal jacket|jacketed hollow ?point|ammunition|pmags?|bump ?stocks?|auto ?sears?|` +
  String.raw`forced reset triggers?|bolt carriers?|flash hiders?|muzzle (?:brakes?|devices?)|hand ?guards?|(?:upper|lower) receivers?|complete (?:uppers?|lowers?)|` +
  String.raw`(?:pistol|rifle|shotgun|carbine|ar-?15) (?:stocks?|barrels?|braces?|magazines?|mags?|triggers?|slides?|kits?|builds?|uppers?|lowers?)|` +
  String.raw`(?:semi-?auto(?:matic)?|bolt[- ]action|lever[- ]action|braced|braceless|ar|ar-?15) (?:pistols?|rifles?|carbines?|shotguns?)|` +
  String.raw`magazine extensions?|(?:grain|gr\.?|centerfire|rimfire|handgun|pistol|rifle|shotgun|9 ?mm|luger|bulk) ammo|\d+-?(?:rounds?|rds?) (?:mags?|magazines?)|` +
  String.raw`direct thread|1/2-?x-?28|5/8-?x-?24|end caps? 9 ?mm|9 ?mm luger|300 ?(?:blk|blackout|aac blackout)|338 arc|5\.56(?:x45)?(?:mm)? nato|223 (?:rem|remington|wylde)`;
/** A gun, unless the title is about something that goes with one, or a toy, print or piece of clothing. */
export const SOFT = String.raw`firearms?|handguns?|pistols?|rifles?|shotguns?|revolvers?|carbines?|ar-?1[05]s?|ak-?47s?|ammo|glock \d+|precision stock`;
/** Makers of guns, suppressors and gun parts and nothing else. */
export const MAKERS = String.raw`silencerco|dead air(?: silencers| armament)?|gemtech|rugged suppressors|thunder ?beast(?: arms)?(?: corp(?:oration)?)?|canik|griffin armament|otter creek labs|huxwrx|yhm|yankee hill(?: machine)?|` +
  String.raw`dpms(?: panther arms)?|panther arms|noveske|cmmg|radical firearms|diamondback firearms|radian weapons|triarc systems|primary weapons systems|sons of liberty gun works|` +
  String.raw`black rain ordnance|andro corp industries|lmt defense|bcm|bravo company|geissele(?: automatics)?|palmetto state armory|banish|silencer central|jk armament|precision armament|` +
  String.raw`diligent defense|radical defense|exigent defense|silent steel(?: usa)?|tuna cans|advanced armament(?: company)?|aac|.*suppress.*|.*silencer.*|energetic armament|aero precision|daniel defense|maxim defense|lwrc|fiocchi|maxxtech|magtech|sellier & bellot|prvi partizan|zsr|igman|cci(?: ammo)?`;
/** Shops that sell guns: anything from them is a weapon unless it's clearly an accessory. */
export const SHOPS = String.raw`silencer|suppressor|firearm|gunbroker|grabagun|budsgun|gunprime|gunmag|guns\.com|gunsamerica|gun\.deals|impactguns|classicfirearms|palmettostatearmory|capitolarmory|` +
  String.raw`ammo(?:man|depot|togo|forsale)|bulkammo|sgammo|luckygunner|ammunition|gemtech\.com|thunderbeastarms|huxwrx|ottercreeklabs|hansohnbrothers`;
/** Makers of sights and lights: fine even from a gun shop. */
export const OPTICS = String.raw`trijicon|vortex(?: optics)?|aimpoint|holosun|streamlight|leupold|eotech`;
/** Goes with a gun but isn't one (or a part of one), or has nothing to do with one. */
export const FINE = String.raw`holsters?|slings?|optics?|red dots?|reflex|sights?|(?:rifle)?scopes?|magnifiers?|risers?|lights?|weapon ?lights?|flashlights?|lasers?|remote switch|bipods?|rail sections?|cleaning|` +
  String.raw`gun safes?|safes?|cases?|bags?|backpacks?|pouch(?:es)?|crates?|cans? (?:cooler|holder)|targets?|ear ?(?:muffs?|plugs?|pro)|toys?|nerf|lego|airsoft|bb|cap guns?|water (?:guns?|pistols?)|squirt|` +
  String.raw`gundam|gunpla|funko|figures?|figurines?|statues?|replicas?|props?|model kits?|star wars|blasters?|sex pistols|paddles?|posters?|prints?|patch(?:es)?|stickers?|pins?|keychains?|ornaments?|` +
  String.raw`books?|cards?|decks?|games?|vinyl|lp|cds?|records?|mugs?|glass(?:es)?|knives|knife|watch(?:es)?|lighters?|cufflinks?|necklaces?|bracelets?|rings?|earrings?|pendants?|` +
  String.raw`shirts?|t-?shirts?|tees?|hood(?:ie|y|ies)s?|sweat(?:shirts?|pants?)|jackets?|vests?|pants?|jeans?|shorts?|belts?|socks?|hats?|caps?|beanies?|gloves?|boots?|shoes?|sneakers?`;

const w = (p: string) => new RegExp(String.raw`\b(?:${p})\b`, "i");
const [hard, soft, fine, shops] = [w(HARD), w(SOFT), w(FINE), new RegExp(SHOPS, "i")];
const optics = new RegExp(String.raw`^(?:${OPTICS})$`, "i");
const makers = new RegExp(String.raw`^(?:${MAKERS})$`, "i");
/** Words that make a "hard" match innocent: clothes and prints, an exhaust or guitar pedal, a jacket made of metal. */
export const NOT_HARD = String.raw`t-?shirts?|tees?|hood(?:ie|y|ies)s?|posters?|vinyl|lp|blu-?ray|dvd|4k|exhausts?|mufflers?|motorcycles?|pedals?|noise|surge|airsoft|nerf|lego|toys?|appetite`;
const notHard = w(NOT_HARD);
/** Never one of these, so words like "pistol" in a sneaker's or a fragrance's name are safe. */
const SKIP = new Set(["sneakers", "fragrance", "watches", "cars", "homes", "apparel"]);

export function isWeapon(l: { title: string; brand?: string | null; category?: string | null; url?: string | null }): boolean {
  if (SKIP.has(l.category ?? "")) return false;
  const t = l.title;
  if (hard.test(t)) return !notHard.test(t);
  if (fine.test(t) || optics.test((l.brand ?? "").trim())) return false;
  if (soft.test(t)) return true;
  if (makers.test((l.brand ?? "").trim())) return true;
  const host = l.url?.match(/^https?:\/\/([^/?#]+)/)?.[1] ?? "";
  return shops.test(host);
}

/** A hunt for the weapon itself ("suppressors from licensed dealers"), not for what goes with one ("rifle slings and optics"). */
export function weaponHunt(...parts: (string | null | undefined)[]): boolean {
  const s = parts.filter(Boolean).join(" ");
  if (hard.test(s) || /\b(?:buy|for|find)\b.{0,20}\b(?:guns|ammo)\b/i.test(s)) return !notHard.test(s) && !w(String.raw`holsters?|slings?|optics?|sights?|scopes?|weapon ?lights?|flashlights?`).test(s);
  return soft.test(s) && !fine.test(s);
}

export const WEAPON_REFUSAL = "Baget can't hunt guns, suppressors, ammo or gun parts: the app stores don't allow it. Try something else you're into.";
