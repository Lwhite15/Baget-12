# Fresh Reel footage (recorded Dec 18, 2026)

Larry, Dec 22: "Baget is not a budget app and that means into a deal that's is not Baget. Baget is meant to provide users with items they might not have known where available expand their taste." No dupe, deal, budget or price-gap framing in any Reel built from these clips. The dupe clips are retired.

Real screen recordings of the Baget app on the demo account. The app types each ask into a scout chat itself and the scout answers live, so every answer and price on screen is real.

- One clip per scene in `scenes/`, each with a `.txt` beside it: the exact ask, the exact answer, and a timeline in seconds.
- Clips are already trimmed, constant 30 fps, 1206x2622, no audio. Times match build.py's timeline.
- `qa/steps.txt` has one SCENE line per clip with the key moments.
- Never reuse a scene that is in the run logs (scripts/reels/concepts/LOG.md and /mnt/project-files/baget-reels/LOG.md).

## Reserved scenes
- build-fit-1906r: fresh build-the-fit discovery chat (Norse Projects, Merz b. Schwanen, Gramicci). Crop out every price line.
- scent-unknown-house: fresh discovery chat (Argos Triumph of Bacchus), for Wed Dec 23. Use only the first answer paragraph.
- gift-scent-cozy: turned down by Larry Dec 20. Do not use.
- sneaker-knows-me-asics: built as the Dec 20 final; treat it as used.
- build-fit-samba: used Dec 21.
- dupe-aventus, dupe-loewe-ballet: RETIRED (Dec 22, Larry's rule). Do not use.


## Product photos in every Reel (Larry, Dec 23)
Every Reel shows product photos from the app. Each scene's .txt lists them under "Photos:" (files in Baget's public product-photos bucket).
After build.py makes the cut, run tools/photo_cards.py with a spec naming each card's photos and its time span; cards sit in rows 618..983,
between the headline and the chat close-up. If a scene has no Photos line, look its products up in Baget's listings before using it.
