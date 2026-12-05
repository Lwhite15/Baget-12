# Daily Reel playbook

Every Reel the "Daily reel" workflow makes should follow these rules. `cut.py` applies them.

## What Baget is in a Reel

Baget is an AI personal shopper: scouts that learn your taste, keep hunting, and turn up things you didn't know you
wanted. Reels show that. **Never restocks, drops, resale vs. retail, or sneaker and streetwear culture** (Larry, Dec 2026).

## Rules

- **Captions match the screen.** Each caption describes what is on screen while it shows, and its clip ends before the
  screen changes (`cut.py` stops every caption at the next screen it detects). No price claims read from somewhere
  else on the page.
- **Hook in the first 2 seconds.** A counter-take or a feeling ("I never knew what cologne to wear"), never a slow intro.
- **Mostly the scout's finds, barely any setup.** Product photos and one find up close are the Reel.
- **Taste over hype.** Fragrance, home and furniture, watches, bags, gifts: things people choose by taste, where a
  scout that learns you is the point.
- **Under 30 seconds**, end card included.
- **Phone-native look.** The real app screen, quick cuts. No stock footage and no voiceover explainers.
- **Ask a question at the end of the caption.** Comments are what get a Reel shown to new people.

## Daily: hand-cut concept Reels

Since Dec 5 2026 every day is a new concept (Me vs. my AI, countdown, roast, Day 1 vs. now, guess the price, ...)
cut by Claude from the day's footage: see `concepts/FORMATS.md`. The episodes below are the older automatic cuts.

## The episodes (automatic cuts)

1. **scout**: one scout that has been hunting for a long time, its finds, and the one it turned up
   (features.json "scouts": cologne you'd never have found, the rare table you didn't know you needed, ...).
2. **friends**: a friend's profile and Taste Card: how your taste lines up, and what to get them.
3. **chat**: telling a scout your taste in plain words; it answers and goes hunting.
4. **reply**: hunting what a follower commented.

## Emotional triggers

- Discovery: "I'd never have found this on my own."
- Being understood: a scout that knows your taste.
- Trust: the AI finds, you decide.
- Connection: friends and Taste Cards, gifts they actually want.
