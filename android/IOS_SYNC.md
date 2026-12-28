# iPhone → Android sync

The Android app mirrors the iPhone app. Every Monday a scheduled task ports the iPhone changes made since the
commit below, then moves this marker forward.

last-synced-ios-commit: 91eacbc01f8d91146b741543cb0d3b9eaa779ef3

## Not ported, on purpose

Things that only make sense on iPhone (Sign in with Apple, StoreKit, App Store Connect scripts, TestFlight,
iOS widgets and the notification extension) are covered by their Android counterparts instead
(Google sign-in, Play Billing, FCM). List anything else skipped here, with the reason.

- QA walkthrough UI test (BagetUITests, the BagetQA scheme, debug-only friend previews): iPhone test plumbing; Android's
  launch test in .github/workflows/android.yml covers the same screens.
- Pro monthly at $9.99: Android shows Google Play's own prices, nothing hard-coded to change.
- iPhone Duo (foldable) layouts: 4-column grids, side-by-side swipe card and buttons, icon-only sheet bars, the
  brand bar below the status bar. They're built on Apple's iPhone Duo fold APIs; Android keeps its phone layout.
- Daily drop / Today swipe-deck experiment (payoff cards, release countdowns, morning drop time): the iPhone app rolled
  it back to build 251's Today before this sync, so there was nothing to port. Today's swipe deck / grid and endless
  For You (the version that stayed) are ported.
- App Store screenshot script dropping the Pro screen (StoreShots): iPhone-only App Store listing plumbing, no app
  behavior change.
- Demo-account sign-in for Reels, the friend preview using the demo account's real finds, App Store panels/title
  (StoreShots, FriendPreview, listing scripts): iPhone-only marketing/QA plumbing, no app behavior change.
- Version bumps (1.1 on) and What's New text: App Store versioning. Android's version is set by the Play build.
- Photos showing before the background cut-out finishes: Android never ran a cut-out; its photos already show the moment
  they download, so there was nothing to change.
- Friend invite link: the iPhone invite links to the App Store; Android's links to the Google Play listing instead
  (only opens for testers until the app leaves closed testing).
- Friend preview sample data for Reels (fragrance/home instead of Pokémon/streetwear): iPhone-only Reels/QA plumbing,
  no app behavior change.
- Setup's notification-setting check moved off the path to 'Your scouts are hunting': on iPhone that check could stall;
  Android's check is instant, so setup already moves straight on.
- Trending line loading while empty: an iPhone SwiftUI fix; Android's strip already loads before it has anything to show.
- Welcome cover holding still under UI tests, and the feed-clearing check in SmokeTest: iPhone test plumbing.
- Settings "Language" row: it opens iOS's per-app language picker; see "Still to do" below.
- Setup's 'Next scout' / 'Done' bar above the keyboard: an iPhone fix for the keyboard covering Scout 2 and the
  starters. Android's setup already moves above the keyboard (imePadding) and the starters fill the next empty box.
- Store pictures jobs (single retakes, Xcode version, Finds leading with another scout, Google Play pictures job):
  listing plumbing, no app behavior change; Android's StoreShots got its own share of these in the same commits.

## Still to do

- Translations (Spanish, French, Korean, Vietnamese, Chinese, Japanese, Thai, Indonesian, Hindi, Filipino). The iPhone
  app's text lives in Baget/Localizable.xcstrings; Android's screens still use plain English strings and send
  "lang": "en" to the server. Porting means moving every screen's text into res/values*/strings.xml and adding
  Android's per-app language setting. Everything else up to the marker above is ported.
- iPhone app translations (11 languages for the welcome, notification ask, swipe Today, taste setup and test-report
  fixes, the magazine-cover first screen, and the 1.7 new look): the Android app is English-only so far, so there is no strings catalog to add them to.
- Rating/notification prompt "test run" guard (screenshot, demo and smoke-test launch flags, debug builds only):
  iPhone QA plumbing; Android has none of those launch modes.
- Duo open (Baget's own top bar, Duo layouts with the inner display sideways, Today card left of the fold with
  why-it-fits right of it): built on the iPhone Duo fold layout, like the other Duo items above.
