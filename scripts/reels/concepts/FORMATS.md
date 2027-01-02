# Daily concept Reels

Larry's bar (Dec 5 2026, after the first four): "that's the type of videos I like." Every day needs a new video. No two
days in a row use the same format, and no format comes back within a week unless its subject is clearly new. Never
restocks, drops, resale, retail or sneakers: Baget is an AI personal shopper. Every caption describes what is on screen
while it shows. Never put a claim on screen the footage doesn't show (no "Day 40" on a 10-day-old account, no made-up
prices or times).

**Larry, Dec 10 2026: no more "I asked my AI to roast me" humor, and no more watches.** Roast my taste, rate my taste,
dating profile and hype-me-up chats are retired: he's seen that joke too many times. Subjects should be things people
collect and hunt for, starting with rare/retired LEGO sets (Brick Vault) and Pokémon cards (Card Vault); keep watches,
fragrance and furniture out unless he asks for them back. Let the finds carry the video: what the scout found, how rare
it is, what it costs, how fast it found it. Collectibles are shown as things to own, build or display, never as
investments, flips or resale.

**Larry, Dec 16 2026: lean more into fragrance, sneaker and fashion culture** (after the LEGO gift Reel: "pretty good,
but..."). This replaces the "no sneakers" and "keep fragrance out" parts above. Most days: fits, sneakers, scents, and how they
go together; LEGO and Pokémon now and then. Still no restocks, drops, resale or retail talk, no watches, no roast humor.
He likes the photo-led style of the Dec 15 discontinued-fragrance Reel: open on a product photo, not a text card.

**Larry, Dec 17 2026: rotate among the topics.** The footage plans (features.json "concept_days") take turns: fragrance,
sneakers, fashion, then LEGO or Pokémon, and repeat. Cut the Reel on the day's topic (prompt.json has no topic field; the
scouts and chats show it). He also turned down "guess the price" and any blurred-price guessing, "what grey Dunks smell like"
and "$150 for pants": don't use those ideas, and don't reuse the Dec 16 outfit (grey Dunks, Denali jacket, Les Deux pants,
Bergamote 22).

**Larry, Dec 22 2026: Baget is for tastemaking, not budgets or dupes.** His words: "Stop making videos like Baget is a
budget app. This is an app for tastemaking." "Introducing people to items they didn't know existed." "Not for finding
dupes." So no budget, deal, dupe, "for less", "under $X", "went lower", "$X less", price-gap or look-for-less framing
anywhere: not in the hook, on screen, in the caption, the hashtags or the end question. Never compare two prices; a find's
price may show once as a plain fact. Every Reel leads with discovery: the scout learning your taste and finding things you
didn't know existed, makers you'd never have searched for. If an ask on screen names a budget, don't zoom in on it,
highlight it or repeat it. Retired for this reason: Under budget, My AI wouldn't let me settle, Same vibe for less, Dream
vs. budget, Skip this, buy that, The $X look for $Y, and any "$N" budget hook card.

**Larry, Dec 23 2026: legacy scouts, photo-led, every day.** After the Dec 23 "brands I'd never heard of" Reel (a fresh chat,
no photos): "No photos and still brand new scout material… I keep telling you the same things over and over again." Every
Reel is built on a long-hunting (legacy) scout's own finds and opens on a product photo. A brand-new chat is never the
subject; if the day's footage has no unused legacy find with a photo, record one (Daily reel with feature=scout) instead of
cutting a chat. Never repeat a find already in LOG.md.

**Larry, Dec 25 2026: what the numbers say (his Instagram report; small sample, 114 followers).** Fragrance carries the
account (5 of the top 10). Best: a 9.8 s "My AI scout really put me on 😭🔥" (193 plays) and the Dec 24 "started with
Byredo. 17 days later it's finding houses I'd never heard of" (141 plays in under a day, the fastest riser). Worst: the
Dec 23 Day 1 vs. now (9 plays: no audio, opened on houses nobody knows). So: open on a name viewers already know, then
the discovery ("started with X → houses I'd never heard of"); write hooks as a personal reaction; try shorter cuts
(10-15 s) now and then; remind Larry to add a trending sound. Furniture, watches, bags and LEGO sat at the bottom.
Comments are near zero, so make the end question easy to answer (pick A or B, name one). Full notes: project doc
claude/baget-instagram-performance.md.

**Larry, Dec 25 2026: Baget is live on Google Play.** Every Reel from now on names both stores: end card "Free on the
App Store & Google Play" (rl.py, desk.py and cut.py already say this), caption line "Free on the App Store and Google
Play.", and any CTA or carousel last slide the same. Never "App Store" alone, never "(US)" or "Android coming soon".

## How a day works

1. The scheduled "Daily reel" run records the day's footage plan (features.json "concept_days") onto the `footage`
   branch: `demo.mp4` (split into `demo.mp4.part-*` when big, join with `cat demo.mp4.part-* > demo.mp4`), `steps.txt`
   (scene markers and what was opened, including each find's title and price) and `prompt.json` (the plan).
2. Find the moments: `python3 scan.py demo.mp4` prints each change of on-screen text with its time. Look at frames with
   `scan.py demo.mp4 frame <t> f.png` and `strip <a> <b> s.png`, then Read the png. Chats: the scout's answer appears
   right after its "Thinking..." stops; the recording runs in real time while it thinks, so (answer - sent) is the real
   reply time. Rows for close-ups (`y0`, `h`, `hl`, `blur`) are on the full-size 1206x2622 frame: a frame saved at 600
   wide is scaled 2.01x.
3. Pick a format below (or invent one in the same spirit), write a spec, `python3 build.py spec.json`, then check it:
   `scan.py reel.mp4 sheet sheet.png` and Read the sheet. Fix anything where a caption doesn't match its picture.
4. Under 30 seconds with the end card. Hook in the first two seconds. Close-ups (zoom) over full phone shots whenever
   text has to be read.
5. Write the Instagram caption: a punchy first line (the hook), the Baget line, a question that begs comments, "Free on
   the App Store and Google Play.", then hashtags (#baget #aishopping #aipersonalshopper + 4-6 for the subject). No sneaker or restock tags.
6. Add a line to LOG.md: date, format, subject, hook.

## Formats

- **Me vs. my AI** (`vs` segment): an hour of shopping tabs vs. the scout's real answer time, then its finds. Needs a
  chat. Hook: "I spent an hour shopping for X. My AI took N seconds."
- **Countdown**: "5 things my AI scouts found that I didn't know existed", #5 to #1, close-ups of finds (cards in the
  list with `hl`, or the find's own sheet), the wildest last. Caption each with what it is and its price as shown.
- ~~**Roast my taste**~~ (retired Dec 10 2026): typing the ask, then close-ups of the roast (the scout's real words), then what it says to wear
  or carry instead. Quote its best line as a caption.
- **Day 1 vs. now**: a title card with what the scout knew on day 1 (only what's true), then "What I've learned about
  you" on its Scouts card, then picks whose "why" line shows it learned.
- ~~**Guess the price**~~ (retired Dec 17 2026): a find's sheet with the price blurred, then the reveal.
- ~~**Dating profile / rate my taste / hype me up**~~ (retired Dec 10 2026): a playful chat (the footage plans have them), close-ups of the answer,
  then the find it named.
- **The gift that isn't a guess**: a gift chat (dad, someone who has everything) and the scout's pick up close.
- ~~**Same vibe for less**~~ (retired Dec 22 2026: budget/dupe framing; Baget is for tastemaking): two finds with the same notes or look at very different prices, side by side in sequence.
- ~~**Dream vs. budget**~~ (retired Dec 22 2026: budget/dupe framing; Baget is for tastemaking): open on the scout's own call-out line (a roast or chat that names the dream piece vs. the budget),
  then the dream find up close with its price (plus "Cheaper elsewhere" if the sheet shows it), then the in-budget find,
  its "Watch Desk:" style verdict, and what the chat said to buy instead. Every price as shown on screen.
- **POV texting my scout**: the chat as a story, quick cuts of the ask, the answer, the find.

- ~~**My AI wouldn't let me settle**~~ (retired Dec 22 2026: budget/dupe framing; Baget is for tastemaking): a budget chat where the scout answers honestly (the real thing costs more, the cheap
  one is only "-style"). Hook card "$500 / I gave my AI a budget. It told me the truth.", the ask up close, the answer in
  three highlighted close-ups (the reality check, the knockoff it passed on, its best line quoted), then the real finds
  with their prices as shown. End on a question ("Worth saving up for?").

- **Rarest thing my AI found**: open on the find's sheet up close ("My AI scout found a LEGO set they stopped making
  in 20XX" only if the sheet or chat says so), then why it's rare in the scout's own words, then the price as shown.
- **First set / first pack**: a beginner chat ("my nephew just got into Pokémon") and the scout's real pick up close,
  with what it said to skip. Hook card "$60 / My nephew just got into Pokémon cards.", the ask up close, the thinking sped up
  (caption the real reply time), the pick held up close (name + price as shown, then what's in it), then one highlighted
  close-up per thing it said to skip, ending on its own price-check line. When the answer is only on screen for a frame
  before the chat scrolls (long replies), hold that frame: append it as a still to a trimmed source and cut from that,
  since a one-frame window with a tiny `speed` can pick up the next frame.

- **If I could only own one**: hook card "ONE / If I could only ever buy one X…", the ask sent (phone, sped up, caption
  the real reply time), the scout's single pick up close with its price as shown, then its honest caveat highlighted
  (reprint vs. original, condition). Second act: the other scout's "the one I'd chase first" pick. Short-lived sheet
  views can be held as a still with a tiny `speed` (e.g. a 0.04 s window at speed 0.0133 = 3 s).

- ~~**Skip this, buy that**~~ (retired Dec 22 2026: budget/dupe framing; Baget is for tastemaking): a price-check chat ("what should X cost, and what's the best one you found?"). Hook card
  "$68 vs $100 / Same kind of box. My AI scout told me which one to skip.", the ask up close, the thinking sped up
  (caption the reply time), then highlighted close-ups: the one it says to skip with its price, the best value with its
  price, its honest line quoted, and its offer to keep hunting. Crop out any line about restocks or resale.

- **Build it for me**: a "build me a set of N under $X" chat (binder page, display shelf). Hook card "$50 / I asked my AI
  scout to start my Pokémon binder", the ask up close, the thinking sped up (caption the real reply time), then one
  still of its numbered list held with a tiny `speed`, with the `hl` box moving #1 → #2 → #3 (name + price as shown, or
  its own words when it gave no price), its honest caveat highlighted, and one pick shown as a card on Today or Finds.

- **Discontinued, and what to wear instead**: open on the photo of a discontinued find the scout flagged, then its name,
  price and why line, its honest caveat (auction, fill level), and its reaction to a silly price. Second act: ask what
  still in stores smells close, the thinking sped up (caption the real reply time), then the closest one and its price as
  the scout saw it, stock caveat included. Needs chats that ask it to find one and add it to Finds; launching the app
  with `-baget.findsSort newest` puts the flagged find at the top of Finds, so it can be opened up close.

- ~~**Under budget**~~ (retired Dec 22 2026: budget/dupe framing; Baget is for tastemaking): a gift or "best X under $N" chat where the scout's pick costs well under the budget. Hook card "$150 / My
  budget for Dad's LEGO. My AI scout went lower.", its Scouts card, the ask up close, the thinking sped up (caption the real
  reply time), the answer with its price, the pricier option, then its honest
  caveat and what it offers to do next. Works with no finds on screen. For bigger text, crop the answer bubble out of the
  footage and enlarge it to 1206 wide first, then cut from that clip.

- **One sneaker, whole fit**: open on the sneaker's photo from Today ("I gave my AI one sneaker. It built the whole fit"),
  then each piece the scouts picked around it, photo first with its price as shown (jacket, pants, scent), the scout's line on why
  the scent goes with the shoe, then a 2x2 grid of the whole fit popping in piece by piece ("What would you swap?"). Needs
  chats that ask for one piece each and say "Add it to my Finds and tell me the price", so each has a photo to show.

- **It already knows me (legacy scout)**: open on the long-running scout's own card up close (its taste chips),
  "My AI scent scout already knows my taste", then "Taste profile 100%" and "What I've learned about you" highlighted,
  then an ask that uses what the card shows (same favorites, same budget), the thinking sped up (caption the real reply
  time), and the pick, why it fits and its honest caveat as highlighted close-ups. Footage from two recordings can be
  joined into one `src` (re-encode both to 30 fps 1206x2622, then concat); a chat cropped to ~1130 wide and scaled back
  up reads bigger without cutting off bubbles.

- ~~**The $X look for $Y**~~ (turned down Dec 19 2026: Larry, "Baget is not a budget app and that video positions it so"; no dupe/cheaper-than framing): a "this costs $890, find me the same look under $150" chat. Hook card "$890 / The X is $890. My AI
  scout found the look for $120.", the ask up close, the thinking sped up, then highlighted close-ups: the pick with its
  price and the gap it named, why the look matches (shape, materials) in its words, the too-cheap fakes it skipped, and
  its plan B with price. Crop out lines about sell-outs or resale prices. For bigger chat text, re-encode the answer part
  cropped to ~1000 wide and scaled back to 1206x2622, and concat it after the uncropped ask part so the ask bubble isn't cut.

- **Two style problems**: open on a Today pick's photo with its match and "You mentioned…" line ("My AI scout knows my
  sneaker taste"), its taste chips ("It learned what I wear"), then two style asks (what works with wide-leg trousers;
  a pair nobody else will be wearing), each answer as highlighted close-ups of the pick and its why in its own words.
  Lead with taste and fit, never the budget: crop any "cap" or "under your $X" line. A sent ask that is on screen for
  only a few frames can be held: export one frame as a 3 s still and concat it into the src.

- **Brands I'd never heard of**: one sneaker the viewer owns, a chat asking for a whole outfit "with brands I probably don't know
  yet". Hook card with the sneaker's name ("1906R / My AI scout built a fit around them from brands I'd never heard of"), the
  ask up close, the thinking sped up (caption the real reply time), then per piece a one-line close-up of the brand and a
  close-up of why it fits or what the brand is in the scout's words (crop every price line: zoom rows can stop just above one),
  then the "Flagged ... in your Finds" lines. Don't claim a piece was saved unless its flag shows. For bigger text, crop the
  answer column (~x 75-1015) and scale to 1206 wide; append an uncropped, padded copy of the ask for bubbles that run wider.

New formats are welcome. Write them down here when one works.

- **Texts on my monitor** (`desk.py`, Larry sent a TikTok in this style on Dec 25): a casual top line all the way through
  ("bro it knows my taste"), the app on a desk monitor as the hook, then a friend's iMessage thread that sets up the
  problem, one big kinetic word, the scout's finds on the monitor (product photo, brand, its own words, the date found),
  the thread again ("WAIT", the friend's reaction, "told u", a heart), "What's your next ___?" cycling words, then the
  logo. Everything stays in the safe zone (screen x 52-948, top line at y 280). Keep the texts true to what Baget does
  and the finds real; the texts are a scripted skit, never a quoted review. No audio: Larry adds a trending sound.

- **Collab ×** (Dec 29 2026, hype sneakers): real app hook with a sneaker photo, then one collab per beat (about 2.4 s): its own bold
  background color, the two names slam in from the left and right of a big cyan ×, the model name under them, the shoe photo in a
  rounded panel about 960x700, then "WHY MY SCOUT PICKED IT" and the scout's own words. Ends on a grid of every pair ("Which collab
  are you wearing first?") and the App Store & Google Play card. About 20 s. Only finds whose title names both sides of the collab.

- **This or that, split rounds** (Dec 30 2026): 3-4 rounds of two finds on the same theme ("JORDANS", "990 COLLABS"), each round
  on its own diagonal two-color split, A on top and B below on white photo cards with big A/B badges, a cyan OR badge
  in the middle, the find date and a short quote from the scout under each. About 4.5 s a round, then a grid of every
  pair labeled 1A/1B... with "Comment your picks, like “A B B A”". Pair an early find with a recent one in each round to
  get the legacy/new mix. Never compare prices.

- **Texts with share bubbles** (Dec 31 2026): the texts-on-a-monitor skit, but each find arrives inside the iMessage
  thread as a rich "me" bubble (white photo panel on the left; "<SCOUT> FOUND", brand, name, the scout's own words and
  the find date on the right), each led by a one-line text ("starts with names i know", "then it goes deeper"...). Give
  the room its own mood each time (Dec 31: night, gold string lights) and end on an A/B photo card ("Comment A or B").

- **One bottle, full story, in chapters** (Jan 2 2027): one rare find for the whole Reel, told in numbered chapters
  ("01 · THE FIND", "02 · THE HOUSE", "03 · HOW IT SMELLS", "WHY MY SCOUT PICKED IT"), each on a different close crop of the
  same product photo (whole bottle, label, stopper) with a slow push-in or pan. The facts come from listings.about and
  brand_about, the reason from finds.why. Ends on an A/B question about the object itself ("would you open it? / keep it
  sealed") and the App Store & Google Play card. About 25 s. Give each one its own mood (Jan 2: oxblood, gold, film grain).
