# Daily concept Reels

Larry's bar (Dec 5 2026, after the first four): "that's the type of videos I like." Every day needs a new video. No two
days in a row use the same format, and no format comes back within a week unless its subject is clearly new. Never
restocks, drops, resale, retail or sneakers: Baget is an AI personal shopper. Every caption describes what is on screen
while it shows. Never put a claim on screen the footage doesn't show (no "Day 40" on a 10-day-old account, no made-up
prices or times).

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
   the App Store.", then hashtags (#baget #aishopping #aipersonalshopper + 4-6 for the subject). No sneaker or restock tags.
6. Add a line to LOG.md: date, format, subject, hook.

## Formats

- **Me vs. my AI** (`vs` segment): an hour of shopping tabs vs. the scout's real answer time, then its finds. Needs a
  chat. Hook: "I spent an hour shopping for X. My AI took N seconds."
- **Countdown**: "5 things my AI scouts found that I didn't know existed", #5 to #1, close-ups of finds (cards in the
  list with `hl`, or the find's own sheet), the wildest last. Caption each with what it is and its price as shown.
- **Roast my taste**: typing the ask, then close-ups of the roast (the scout's real words), then what it says to wear
  or carry instead. Quote its best line as a caption.
- **Day 1 vs. now**: a title card with what the scout knew on day 1 (only what's true), then "What I've learned about
  you" on its Scouts card, then picks whose "why" line shows it learned.
- **Guess the price**: a find's sheet with the price blurred (`blur`), "Guess the price", then the reveal. Three finds,
  rising price. Caption: "Comment your guess before the reveal."
- **Dating profile / rate my taste / hype me up**: a playful chat (the footage plans have them), close-ups of the answer,
  then the find it named.
- **The gift that isn't a guess**: a gift chat (dad, someone who has everything) and the scout's pick up close.
- **Same vibe for less**: two finds with the same notes or look at very different prices, side by side in sequence.
- **Dream vs. budget**: open on the scout's own call-out line (a roast or chat that names the dream piece vs. the budget),
  then the dream find up close with its price (plus "Cheaper elsewhere" if the sheet shows it), then the in-budget find,
  its "Watch Desk:" style verdict, and what the chat said to buy instead. Every price as shown on screen.
- **POV texting my scout**: the chat as a story, quick cuts of the ask, the answer, the find.

- **My AI wouldn't let me settle**: a budget chat where the scout answers honestly (the real thing costs more, the cheap
  one is only "-style"). Hook card "$500 / I gave my AI a budget. It told me the truth.", the ask up close, the answer in
  three highlighted close-ups (the reality check, the knockoff it passed on, its best line quoted), then the real finds
  with their prices as shown. End on a question ("Worth saving up for?").

New formats are welcome. Write them down here when one works.
