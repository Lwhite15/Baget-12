import XCTest

/// A new customer's first session, end to end, on the real backend. Run by the "QA walkthrough" workflow only.
/// Creates a brand-new email account, goes through setup, waits for the first hunt, then tours every screen.
/// Each step saves a screenshot and the screen's accessibility tree, and never stops the run if something is missing:
/// a missing button is itself a finding, logged in steps.txt.
final class QAWalkthrough: XCTestCase {
    private var app: XCUIApplication!
    private var out: URL!
    private var n = 0
    private var log = ""

    override func setUp() {
        continueAfterFailure = true
        let env = ProcessInfo.processInfo.environment
        out = URL(fileURLWithPath: env["QA_OUT"] ?? NSTemporaryDirectory()).appendingPathComponent("qa")
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        app = XCUIApplication()
        // Holds the welcome cover still: its story timer keeps the app busy, and UI tests wait for a still screen.
        app.launchArguments += ["-BagetUITest"]
    }

    // MARK: helpers

    /// The tester typed "no Jordans": none may show.
    private func noJordans(_ place: String) {
        let hit = app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] 'jordan'")).firstMatch
        if hit.exists { note("PROBLEM: \(place) shows \(hit.label) after 'no Jordans'") }
    }

    private func note(_ s: String) {
        let line = "[\(String(format: "%02d", n))] \(s)"
        log += line + "\n"
        print("QA: " + line)
        try? log.write(to: out.appendingPathComponent("steps.txt"), atomically: true, encoding: .utf8)
    }

    private func snap(_ name: String, wait: Double = 2) {
        if wait > 0 { Thread.sleep(forTimeInterval: wait) }
        n += 1
        let base = String(format: "%02d-%@", n, name)
        let shot = XCUIScreen.main.screenshot()
        try? shot.pngRepresentation.write(to: out.appendingPathComponent(base + ".png"))
        let a = XCTAttachment(screenshot: shot); a.name = base; a.lifetime = .keepAlways; add(a)
        try? app.debugDescription.write(to: out.appendingPathComponent(base + ".txt"), atomically: true, encoding: .utf8)
        note("snap \(base)")
    }

    /// Taps the first hittable element with this label (buttons first, then anything). Returns false and logs if missing.
    @discardableResult
    private func tap(_ label: String, timeout: Double = 8, last: Bool = false) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            for q in [app.buttons, app.staticTexts, app.descendants(matching: .any)] {
                let m = q.matching(NSPredicate(format: "label == %@", label))
                let found = (0..<min(m.count, 20)).map { m.element(boundBy: $0) }.filter { $0.exists && $0.frame.width > 0 }
                let all = found.filter { $0.isHittable }
                if let e = last ? all.last : all.first { e.tap(); note("tap \(label)"); return true }
                // On screen but covered (a keyboard, a glass bar): tap its middle anyway.
                if let e = last ? found.last : found.first, Date().addingTimeInterval(2) > deadline {
                    e.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap(); note("tap (forced) \(label)"); return true
                }
            }
            Thread.sleep(forTimeInterval: 0.5)
        } while Date() < deadline
        note("MISSING \(label)")
        return false
    }

    private func tapContaining(_ text: String, timeout: Double = 6) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            let m = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", text))
            for i in 0..<min(m.count, 20) where m.element(boundBy: i).isHittable { m.element(boundBy: i).tap(); note("tap ~\(text)"); return true }
            Thread.sleep(forTimeInterval: 0.5)
        } while Date() < deadline
        note("MISSING ~\(text)")
        return false
    }

    private func type(into field: XCUIElement, _ text: String) {
        guard field.waitForExistence(timeout: 6) else { note("MISSING field \(field)"); return }
        field.tap(); field.typeText(text)
    }

    private func closeSheet() {
        for l in ["Done", "Close", "Cancel"] where app.buttons[l].exists && app.buttons[l].isHittable { app.buttons[l].tap(); note("close via \(l)"); return }
        app.swipeDown(velocity: .fast); note("close via swipe")
    }

    private func timed(_ what: String, _ start: Date) { note(String(format: "TIME %@ %.1fs", what, Date().timeIntervalSince(start))) }

    // MARK: the session

    func testNewCustomer() {
        let env = ProcessInfo.processInfo.environment
        let email = env["QA_EMAIL"] ?? "qa@example.com", password = env["QA_PASSWORD"] ?? "change-me-123"
        let t0 = Date()
        app.launch()
        snap("welcome", wait: 3)
        app.swipeUp(); snap("welcome-scrolled", wait: 1)

        // Sign in with email. The workflow made the account through the same sign-up API the app uses; the simulator's
        // strong-password sheet (invisible to screenshots) blocks the in-app Create account button under automation.
        tap("Have an email account? Sign in")
        snap("email-sheet")
        type(into: app.textFields["Email"], email)
        type(into: app.secureTextFields.firstMatch, password)
        // Close the keyboard by tapping the heading (the redesigned sheet says "Welcome back.").
        let heading = app.staticTexts["Welcome back."].firstMatch
        if heading.waitForExistence(timeout: 3) { heading.tap() } else { note("MISSING heading Welcome back."); app.staticTexts["Password"].firstMatch.tap() }
        snap("email-filled", wait: 0.5)
        // The form's button is the lowest "Sign in" on screen.
        let submit = app.buttons.matching(NSPredicate(format: "label == 'Sign in'")).allElementsBoundByIndex
        if let b = submit.max(by: { $0.frame.minY < $1.frame.minY }), b.frame.minY > 300 {
            note("submit at y=\(Int(b.frame.minY)) enabled=\(b.isEnabled)")
            b.tap(); Thread.sleep(forTimeInterval: 1)
            // Still on the email form (the first tap only closed the keyboard): tap again.
            if app.textFields["Email"].exists, b.exists { b.tap(); note("tapped submit twice (first tap only closed the keyboard)") }
        } else { note("MISSING submit button: \(submit.map { Int($0.frame.minY) })") }
        Thread.sleep(forTimeInterval: 3)
        snap("after-submit", wait: 0)
        let signed = Date()
        _ = app.staticTexts["Tell your scouts what you're into"].waitForExistence(timeout: 25)
        timed("sign-up to setup", signed)
        snap("setup-1-boxes")

        // 1. Typed taste: Scout 1 by typing, Scout 2 started with a starter phrase and finished by typing.
        let box1 = app.textViews["scoutText1"]
        if box1.waitForExistence(timeout: 5) {
            box1.tap()
            box1.typeText("Niche fragrances, woody and smoky. Love Tobacco Vanille and Encre Noire, nothing too sweet.")
        } else { note("MISSING Scout 1 box") }
        snap("setup-1-scout1", wait: 0.5)
        // Close the keyboard with the bar above it ("Done"), so Scout 2 and the starters show.
        func keyboardDone(_ when: String) {
            let done = app.buttons["keyboardDone"]
            if done.waitForExistence(timeout: 3) { done.tap(); note("tap keyboard Done (\(when))") } else { note("MISSING keyboard Done (\(when))") }
            Thread.sleep(forTimeInterval: 1)
            if app.keyboards.count > 0 { note("PROBLEM: keyboard still open after Done (\(when))") }
        }
        keyboardDone("after Scout 1")
        snap("setup-1-keyboard-closed", wait: 0.3)
        if tapContaining("Sneakers in size") {
            let box2 = app.textViews["scoutText2"]
            if box2.waitForExistence(timeout: 3) { box2.typeText("10.5, New Balance 990s and Salomon trail runners in earth tones, no Jordans.") }
        } else { note("MISSING starter phrase") }
        snap("setup-1-typed", wait: 0.5)
        keyboardDone("after Scout 2")
        snap("setup-1-ready", wait: 0.3)
        // The photo step (optional), then build without photos.
        let photos = app.buttons["addPhotos"]
        if photos.waitForExistence(timeout: 3) && photos.isHittable { photos.tap() }
        else { note("MISSING photos link"); if app.buttons["startHunting"].exists { app.buttons["startHunting"].tap() } }
        snap("setup-4-photos")
        let build = Date()
        if !tap("Skip and build my scouts", timeout: 4) { tap("Build without photos") }
        if app.staticTexts["Tell your scouts what you're into"].exists { note("STUCK on the typed setup: it never started the hunt") }
        snap("setup-5-building", wait: 1)
        _ = app.staticTexts["Your scouts are hunting"].waitForExistence(timeout: 60) || app.staticTexts["First finds are in"].exists
        timed("build squad", build)
        snap("setup-5-first-hunt", wait: 1)
        // Watch the first hunt like a customer would.
        for s in [45, 90, 150] {
            Thread.sleep(forTimeInterval: Double(s) - Date().timeIntervalSince(build))
            if app.staticTexts["First finds are in"].exists { timed("first finds appeared", build); break }
            snap("setup-5-wait-\(s)s", wait: 0)
        }
        snap("setup-5-end", wait: 1)
        if !tap("Not now, see my finds", timeout: 3) && !tap("Not now, show me Today", timeout: 3) { _ = tap("See my finds", timeout: 2) || tap("Show me Today", timeout: 2) }

        // How Baget works, right after setup.
        if app.staticTexts["How Baget works"].waitForExistence(timeout: 6) {
            for i in 1...2 { snap("howto-\(i)", wait: 1.2); if i < 2 { tap("Next", timeout: 2) } }
            tap("Start exploring", timeout: 3)
        } else { note("MISSING how-to after setup") }

        // Today.
        snap("today", wait: 4)
        app.swipeUp(); snap("today-scroll-1", wait: 2)
        noJordans("Today")
        app.swipeUp(); snap("today-scroll-2", wait: 2)
        noJordans("Today")
        app.swipeUp(); snap("today-scroll-3", wait: 2)
        noJordans("Today")
        // The bottom of Today: the Load more / Check for new picks button must work without going back to the top.
        let bottomStart = Date()
        let footer = NSPredicate(format: "label IN %@", ["Load more picks", "Check for new picks"])
        var swipes = 0
        while swipes < 60, !(app.buttons.matching(footer).firstMatch.exists && app.buttons.matching(footer).firstMatch.isHittable) {
            app.swipeUp(velocity: .fast); swipes += 1
        }
        timed("scroll to bottom of Today (\(swipes) swipes)", bottomStart)
        let btn = app.buttons.matching(footer).firstMatch
        if btn.exists && btn.isHittable {
            let label = btn.label
            note("bottom button: \(label)")
            snap("today-bottom", wait: 1)
            let tapped = Date(); btn.tap(); note("tap \(label)")
            snap("today-bottom-loading", wait: 0.5)
            // Wait for it to finish (the button comes back), then make sure we're still down here, not at the top.
            _ = app.buttons.matching(footer).firstMatch.waitForExistence(timeout: 40)
            timed("bottom button finished", tapped)
            let stayed = app.buttons["Back to top"].exists
            note(stayed ? "stayed at the bottom after the button" : "PROBLEM: jumped back to the top after the button")
            snap("today-bottom-after", wait: 0.5)
            app.swipeUp(); snap("today-bottom-more", wait: 1.5)
            // Pulling up past the end does the same.
            let pull = Date(); app.swipeUp(velocity: .fast); app.swipeUp(velocity: .fast)
            snap("today-pull-up", wait: 0.5)
            _ = app.buttons.matching(footer).firstMatch.waitForExistence(timeout: 40)
            timed("pull-up finished", pull)
            note(app.buttons["Back to top"].exists ? "still at the bottom after pull-up" : "PROBLEM: jumped to the top after pull-up")
        } else { note("MISSING Load more / Check for new picks button at the bottom of Today") }
        // Re-tapping the Today tab goes back to the top.
        tap("Today", timeout: 2); snap("today-back-top", wait: 1.5)
        // Send a new scout: the button opens its sheet.
        if tap("New scout", timeout: 3) {
            snap("new-scout-sheet", wait: 2)
            if tap("Hunting one specific thing?", timeout: 3) { snap("new-scout-specific", wait: 1) } else { note("MISSING specific hunt option") }
            closeSheet()
        } else { note("MISSING New scout") }
        // Trending in your world: one slim line on Today opens the screen; a row opens why it's trending; Send a scout.
        let door = app.buttons["trending-door"]
        var tries = 0
        while !(door.exists && door.isHittable) && tries < 6 {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.88)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55)))
            tries += 1
        }
        if door.exists && door.isHittable {
            snap("trending-door", wait: 1.5)
            door.tap(); snap("trending-all", wait: 3)
            let row = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'scouts' OR label CONTAINS[c] 'Selling out' OR label CONTAINS[c] 'Releases' OR label CONTAINS[c] 'Dropped' OR label CONTAINS[c] 'Popular'")).firstMatch
            if row.waitForExistence(timeout: 3) && row.isHittable {
                row.tap(); snap("trending-detail", wait: 3)
                if tap("Send a scout after it", timeout: 3) { snap("trending-sent", wait: 2) } else { note("MISSING Send a scout after it") }
            } else { note("MISSING Trending row") }
            // The row's detail sits on top of the Trending list: close both (up to 3 sheets) until Today shows again.
            for _ in 0..<3 {
                Thread.sleep(forTimeInterval: 1)
                if !app.navigationBars["Trending in your world"].exists { break }
                closeSheet()
            }
            if app.navigationBars["Trending in your world"].exists { note("PROBLEM: Trending wouldn't close") }
        } else { note("trending: no door on Today (nothing trending in this account's world)") }
        tap("Today", timeout: 2)
        if tap("See all", timeout: 2) { snap("for-you-all", wait: 3); tap("Done", timeout: 2) }

        // Finds.
        tap("Finds"); snap("finds", wait: 3)
        noJordans("Finds")
        // The filter chips themselves ("New · 8", "♥ Saved"), not a section's "8 new" badge.
        for f in ["New", "♥ Saved", "Coming soon", "All"] {
            let chip = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", f)).firstMatch
            if chip.waitForExistence(timeout: 2) && chip.isHittable { chip.tap(); snap("finds-\(f.lowercased())", wait: 1.5) }
        }
        // Grid view, then back to the list.
        if tap("Grid", timeout: 2) { snap("finds-grid", wait: 2); if tap("Photos", timeout: 2) { snap("finds-photos", wait: 2) }; if tap("List", timeout: 2) { app.swipeUp(); snap("finds-mixed-scroll", wait: 2); app.swipeDown() } }
        _ = tap("New", timeout: 2)
        // Open the first product card.
        let card = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "% match")).firstMatch
        if card.waitForExistence(timeout: 4) && card.isHittable { card.tap(); snap("find-detail", wait: 3); app.swipeUp(); snap("find-detail-scroll", wait: 1.5); closeSheet() }
        else { note("MISSING product card image") }
        snap("finds-after-detail", wait: 1)
        // Pass with "Wrong size": a scout without a size asks for one.
        if tap("Pass", timeout: 3) {
            snap("pass-reasons", wait: 1)
            if tap("Wrong size", timeout: 3) {
                let field = app.alerts.textFields.firstMatch
                if field.waitForExistence(timeout: 4) {
                    snap("size-ask", wait: 0.5)
                    field.tap(); field.typeText("M")
                    tap("Save", timeout: 2)
                    snap("size-saved", wait: 1)
                } else { note("no size question (the scout already has a size)"); snap("size-pass", wait: 1) }
            } else { note("MISSING Wrong size (this find may not be clothing or shoes)"); closeSheet() }
        }

        // Squad.
        tap("Scouts"); snap("squad", wait: 3)
        if tap("Taste and settings", timeout: 3) { app.swipeUp(); snap("squad-open", wait: 1.5) }
        app.swipeUp(); snap("squad-scroll", wait: 1.5)
        app.swipeDown()

        // Friends.
        tap("Friends"); snap("friends", wait: 3)
        if tap("Pick another find", timeout: 3) { snap("friends-pick", wait: 1.5); tap("Cancel", timeout: 2) }
        if tap("Ask: should I get this?", timeout: 4) {
            snap("ask-sheet", wait: 2)
            tap("Copy link", timeout: 3); snap("ask-copied", wait: 2.5)
            if tap("Text it to a friend", timeout: 3) {
                snap("ask-share-sheet", wait: 5)
                // The system share sheet: close it with its own button, or by pulling it down.
                if app.buttons["Close"].exists && app.buttons["Close"].isHittable { app.buttons["Close"].tap() } else { app.swipeDown(velocity: .fast) }
                Thread.sleep(forTimeInterval: 1.5)
            }
            if app.buttons["Text it to a friend"].exists { closeSheet() }
            Thread.sleep(forTimeInterval: 1.5)
            for _ in 0..<3 where !app.staticTexts["You asked"].isHittable { app.swipeUp() }
            note(app.staticTexts["You asked"].exists ? "the ask shows under You asked" : "PROBLEM: the ask isn't on the Friends tab")
            snap("friends-asked", wait: 1)
            if tap("More options for this vote", timeout: 3), tap("Delete this vote", timeout: 3) { tap("Delete", timeout: 3); snap("friends-ask-deleted", wait: 2)
                note(app.staticTexts["You asked"].exists ? "PROBLEM: the vote is still there after Delete" : "vote deleted") }
        } else { note("PROBLEM: no Ask button on the Friends tab") }
        // The same ask from a find's own page.
        tap("Finds")
        let found = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "% match")).firstMatch
        if found.waitForExistence(timeout: 4) && found.isHittable {
            found.tap(); Thread.sleep(forTimeInterval: 2)
            for _ in 0..<3 where !(app.buttons["Ask a friend"].exists && app.buttons["Ask a friend"].isHittable) { app.swipeUp() }
            if tap("Ask a friend", timeout: 3) { snap("find-ask", wait: 2); tap("Close", timeout: 3) } else { note("PROBLEM: no Ask a friend on a find") }
            snap("find-after-ask", wait: 1); closeSheet()
        }

        // Notifications.
        if tapContaining("Notifications") { snap("inbox", wait: 3); closeSheet() }

        // Profile / settings.
        tap("You: icon, settings and account"); snap("profile", wait: 3)
        let bagetTab = app.segmentedControls.buttons["Baget"]
        if bagetTab.waitForExistence(timeout: 3) { bagetTab.tap(); snap("profile-baget-icons", wait: 1.5) }
        app.swipeUp(); snap("profile-scroll-1", wait: 1.5)
        app.swipeUp(); snap("profile-scroll-2", wait: 1.5)
        closeSheet()

        // Pro.
        tap("Scouts")
        if tapContaining("Go Pro") || tapContaining("Pro") { snap("paywall", wait: 3); app.swipeUp(); snap("paywall-scroll", wait: 1.5); closeSheet() }

        // A second look at Today/Finds after a few more minutes of hunting.
        Thread.sleep(forTimeInterval: 60)
        tap("Today"); app.swipeDown(); snap("today-later", wait: 5)
        tap("Finds"); snap("finds-later", wait: 3)
        timed("whole session", t0)
    }

    /// Language check: the sample tour in another language (QA_LANG, e.g. "ko"), tapping by position so it works in any
    /// language. Screenshots of the welcome screen, every tab and settings.
    func testLanguageTour() throws {
        let env = ProcessInfo.processInfo.environment
        guard let lang = env["QA_LANG"], !lang.isEmpty else { throw XCTSkip("no QA_LANG") }
        // The welcome screen first, then the sample tour (opened by a test-only launch flag: the app has no
        // "Take a look first" button any more).
        app.launchArguments += ["-AppleLanguages", "(\(lang))", "-AppleLocale", "\(lang)_US"]
        app.launch()
        snap("\(lang)-welcome", wait: 3)
        app.swipeUp(); snap("\(lang)-welcome-scrolled", wait: 1)
        app.terminate()
        app.launchArguments += ["-BagetSampleTour"]
        app.launch()
        Thread.sleep(forTimeInterval: 3)
        let tabs = app.tabBars.buttons
        for i in 0..<max(tabs.count, 1) {
            if tabs.count > i { tabs.element(boundBy: i).tap() }
            snap("\(lang)-tab\(i)", wait: 2.5)
            app.swipeUp(); snap("\(lang)-tab\(i)-scrolled", wait: 1.5)
            app.swipeDown(); app.swipeDown()
        }
        // Settings: the icon at the top left.
        if tabs.count > 0 { tabs.element(boundBy: 0).tap() }
        let you = app.navigationBars.buttons.firstMatch
        if you.waitForExistence(timeout: 3) { you.tap(); snap("\(lang)-you", wait: 2); app.swipeUp(); snap("\(lang)-you-scrolled", wait: 1.5) }
    }

    /// Friend profile and Taste Card with sample data (QA_FRIENDS=1).
    func testFriendPreview() throws {
        guard ProcessInfo.processInfo.environment["QA_FRIENDS"] == "1" else { throw XCTSkip("no QA_FRIENDS") }
        // The sample tour's Friends tab: a friend asking, a vote, and the rest of the tab.
        app.launchArguments += ["-BagetSampleTour"]
        app.launch()
        Thread.sleep(forTimeInterval: 4)
        // Today: a pass asks what was off about the item just passed, by name, and nothing below moves when it goes.
        if tap("Pass", timeout: 5) {
            let q = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "What was off about")).firstMatch
            note(q.waitForExistence(timeout: 2) ? "today pass asks: \(q.label)" : "PROBLEM: the pass question doesn't name the item")
            let below = app.staticTexts["New scout"].firstMatch
            let y1 = below.exists ? below.frame.minY : 0
            snap("today-pass", wait: 0.3)
            Thread.sleep(forTimeInterval: 4)
            let y2 = below.exists ? below.frame.minY : 0
            snap("today-pass-after", wait: 0.3)
            note(abs(y1 - y2) < 2 ? "today holds still after the question (\(y1), \(y2))" : "PROBLEM: Today moves when the pass question goes away (\(y1) to \(y2))")
        } else { note("MISSING Pass on Today") }
        // Two likes for the camera: the find flies to the Finds tab and the counts roll.
        if tap("Finds", timeout: 5) {
            for i in 1...2 {
                Thread.sleep(forTimeInterval: 2)
                let hearts = app.buttons.matching(identifier: "Like").allElementsBoundByIndex.filter { $0.isHittable }
                if let h = hearts.first { note(String(format: "LIKE %d %.2f", i, Date().timeIntervalSince1970)); h.tap() } else { note("MISSING a heart to film") }
            }
            snap("finds-liked", wait: 1.5)
        }
        if tap("Friends", timeout: 5) {
            snap("friends-1", wait: 2)
            tap("Get it", timeout: 3); snap("friends-voted", wait: 1)
            for i in 2...4 { app.swipeUp(); snap("friends-\(i)", wait: 1.2) }
            for _ in 0..<4 { app.swipeDown() }
            if tap("More options for this vote", timeout: 3), tap("Ask someone else", timeout: 3) { snap("ask-sheet", wait: 2) }
        }
        app.terminate()
        // A friend's invite link asks before adding them.
        app.launchArguments += ["-BagetInvite"]
        app.launch()
        if app.alerts.firstMatch.waitForExistence(timeout: 12) {
            note("invite asks: \(app.alerts.firstMatch.label)"); snap("friends-invite-alert", wait: 0.5)
            app.alerts.buttons["Add"].firstMatch.tap(); snap("friends-invite-added", wait: 1)
        } else { note("PROBLEM: an invite link didn't ask to add the friend"); snap("friends-invite-missing", wait: 0) }
        app.terminate()
        app.launchArguments.removeAll { $0 == "-BagetInvite" }
        // The friend profile, Taste Cards and the birthday card.
        app.launchArguments += ["-BagetFriendPreview"]
        app.launch()
        Thread.sleep(forTimeInterval: 3)
        snap("friend-1", wait: 2)
        for i in 2...4 { app.swipeUp(); snap("friend-\(i)", wait: 1.2) }
        if tap("Close", timeout: 3) { snap("friend-closed", wait: 1.5) }
        if tap("Friends", timeout: 3) { snap("friends-birthday", wait: 2) }
    }

    // MARK: Demo reel

    /// Marks where a scene starts, by wall clock, so the workflow can cut the screen recording into clips.
    private func scene(_ name: String) { note(String(format: "SCENE %@ %.2f", name, Date().timeIntervalSince1970)) }

    /// Types like a person: a few characters at a time.
    private func typeSlowly(_ el: XCUIElement, _ text: String) {
        var chunk = ""
        for ch in text {
            chunk.append(ch)
            if chunk.count >= 3 || ch == " " { el.typeText(chunk); chunk = ""; Thread.sleep(forTimeInterval: 0.05) }
        }
        if !chunk.isEmpty { el.typeText(chunk) }
    }

    private func slowScroll(_ times: Int, pause: Double = 1.6) {
        for _ in 0..<times { app.swipeUp(velocity: .slow); Thread.sleep(forTimeInterval: pause) }
    }

    /// Footage for Instagram (DEMO=1): a brand-new customer asks for esoteric, niche scents, the scout hunts, and we walk
    /// through the real finds (price, store, in stock), a find up close, and a chat with the scout. Paced for a viewer;
    /// the workflow records the screen and cuts it at the SCENE marks.
    func testDemoReel() throws {
        let env = ProcessInfo.processInfo.environment
        guard env["QA_DEMO"] == "1" else { throw XCTSkip("no QA_DEMO") }
        let email = env["QA_EMAIL"] ?? "", password = env["QA_PASSWORD"] ?? ""
        let pill = env["QA_PILL"] ?? "Fragrance"
        let ask = env["QA_PROMPT"] ?? "Esoteric niche scents nobody else wears. Smoky incense, resinous oud, green fig, indie perfume houses. Nothing mainstream or sweet."
        let followUp = env["QA_FOLLOWUP"] ?? "Go deeper. Rarer houses, small batches, under $150."
        app.launch()
        scene("welcome"); Thread.sleep(forTimeInterval: 3)
        tap("Have an email account? Sign in")
        type(into: app.textFields["Email"], email)
        type(into: app.secureTextFields.firstMatch, password)
        // Close the keyboard by tapping the heading (the redesigned sheet says "Welcome back.").
        let heading = app.staticTexts["Welcome back."].firstMatch
        if heading.waitForExistence(timeout: 3) { heading.tap() } else { note("MISSING heading Welcome back."); app.staticTexts["Password"].firstMatch.tap() }
        let submit = app.buttons.matching(NSPredicate(format: "label == 'Sign in'")).allElementsBoundByIndex
        if let b = submit.max(by: { $0.frame.minY < $1.frame.minY }), b.frame.minY > 300 {
            b.tap(); Thread.sleep(forTimeInterval: 1)
            if app.textFields["Email"].exists, b.exists { b.tap() }
        }
        _ = app.staticTexts["What should your scouts hunt?"].waitForExistence(timeout: 25)

        scene("ask"); Thread.sleep(forTimeInterval: 1.5)
        // The big tiles first; anything else (and the words box) is under "More interests".
        if !tap(pill, timeout: 3, last: true) { tap("+ More interests, or describe your own", timeout: 3); Thread.sleep(forTimeInterval: 0.8); tap(pill, timeout: 3, last: true) }
        Thread.sleep(forTimeInterval: 0.8)
        _ = tap("+ More interests, or describe your own", timeout: 2)
        app.swipeUp(velocity: .slow); Thread.sleep(forTimeInterval: 0.8)
        if tap("Describe your taste in your own words", timeout: 4) {
            let editor = app.textViews.firstMatch
            if editor.waitForExistence(timeout: 4) {
                Thread.sleep(forTimeInterval: 0.6)
                scene("typing")
                typeSlowly(editor, ask)
            }
            Thread.sleep(forTimeInterval: 1.5)
            tap("Done")
        }
        if app.keyboards.count > 0 { app.swipeDown() }
        Thread.sleep(forTimeInterval: 1)
        tap("Tune my taste first")
        scene("vibe"); Thread.sleep(forTimeInterval: 2)
        Thread.sleep(forTimeInterval: 1)
        if !tap("Next", timeout: 2) { tap("Skip") }

        scene("quiz"); Thread.sleep(forTimeInterval: 3)
        for i in 0..<6 { if !tap(i % 3 == 2 ? "Not for me" : "Love it", timeout: 4) { break }; Thread.sleep(forTimeInterval: 1.1) }
        if !tap("Next", timeout: 3) { tap("Done", timeout: 3) }
        Thread.sleep(forTimeInterval: 1.5)
        if !tap("Skip and build my scouts", timeout: 4) { tap("Build without photos") }

        scene("hunting")
        _ = app.staticTexts["First finds are in"].waitForExistence(timeout: 300)
        scene("found"); Thread.sleep(forTimeInterval: 3)
        if !tap("Not now, see my finds", timeout: 3) && !tap("Not now, show me Today", timeout: 3) { _ = tap("See my finds", timeout: 2) || tap("Show me Today", timeout: 2) }
        if app.staticTexts["How Baget works"].waitForExistence(timeout: 6) {
            for _ in 1...4 { tap("Next", timeout: 2) }
            tap("Start exploring", timeout: 3)
        }

        scene("today"); Thread.sleep(forTimeInterval: 4)
        slowScroll(3)
        app.swipeDown(); app.swipeDown(); Thread.sleep(forTimeInterval: 1)

        tap("Finds"); scene("finds"); Thread.sleep(forTimeInterval: 3.5)
        slowScroll(3, pause: 2)
        app.swipeDown(); app.swipeDown(); Thread.sleep(forTimeInterval: 1.2)

        let cards = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "% match"))
        for i in 0..<2 {
            let card = cards.element(boundBy: i)
            guard card.waitForExistence(timeout: 4), card.isHittable else { break }
            card.tap(); scene("detail\(i + 1)"); Thread.sleep(forTimeInterval: 4)
            app.swipeUp(velocity: .slow); Thread.sleep(forTimeInterval: 3)
            closeSheet(); Thread.sleep(forTimeInterval: 1.5)
        }

        tap("Scouts"); scene("scouts"); Thread.sleep(forTimeInterval: 3)
        if tapContaining("Talk to") {
            scene("chat"); Thread.sleep(forTimeInterval: 2)
            let field = app.textFields.firstMatch.exists ? app.textFields.firstMatch : app.textViews.firstMatch
            if field.waitForExistence(timeout: 4) {
                field.tap(); Thread.sleep(forTimeInterval: 0.6)
                typeSlowly(field, followUp)
                Thread.sleep(forTimeInterval: 1)
                tap("Send", timeout: 3)
                Thread.sleep(forTimeInterval: 25)
            }
            closeSheet(); Thread.sleep(forTimeInterval: 1)
        }
        if tapContaining("Notifications") { scene("inbox"); Thread.sleep(forTimeInterval: 3); slowScroll(2); closeSheet() }
        scene("end"); Thread.sleep(forTimeInterval: 2)
    }

    /// Footage for Instagram (QA_LONGTERM=1): the demo account that has had scouts hunting every day for weeks. Shows
    /// Today, the scouts, weeks of texts, the pile of finds, what's coming soon, and one find up close.
    func testLongTermReel() throws {
        let env = ProcessInfo.processInfo.environment
        guard env["QA_LONGTERM"] == "1" else { throw XCTSkip("no QA_LONGTERM") }
        app.launchArguments += ["-BagetDemoSignedIn"]
        app.launchEnvironment["BAGET_SHOT_EMAIL"] = env["QA_SHOT_EMAIL"] ?? ""
        app.launchEnvironment["BAGET_SHOT_PASSWORD"] = env["QA_SHOT_PASSWORD"] ?? ""
        app.launch()
        _ = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Good '")).firstMatch.waitForExistence(timeout: 60)
        Thread.sleep(forTimeInterval: 4)
        scene("today"); Thread.sleep(forTimeInterval: 3.5)
        slowScroll(2, pause: 2)
        app.swipeDown(); app.swipeDown(); Thread.sleep(forTimeInterval: 1)

        tap("Scouts"); scene("scouts"); Thread.sleep(forTimeInterval: 3.5)
        slowScroll(3, pause: 2)
        app.swipeDown(); app.swipeDown(); app.swipeDown(); Thread.sleep(forTimeInterval: 1)

        if tapContaining("Notifications") { scene("inbox"); Thread.sleep(forTimeInterval: 3.5); slowScroll(4, pause: 1.8); closeSheet(); Thread.sleep(forTimeInterval: 1) }

        tap("Finds"); scene("finds"); Thread.sleep(forTimeInterval: 3.5)
        slowScroll(3, pause: 1.8)
        app.swipeDown(); app.swipeDown(); app.swipeDown(); Thread.sleep(forTimeInterval: 1)
        if tap("Coming soon", timeout: 3) { scene("coming"); Thread.sleep(forTimeInterval: 3.5); slowScroll(2, pause: 2); app.swipeDown(); app.swipeDown(); Thread.sleep(forTimeInterval: 1) }
        if tap("All", timeout: 3) { scene("all"); Thread.sleep(forTimeInterval: 2.5) }

        if !showScoutFinds(env["QA_SCOUT"] ?? "") {
            let card = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "% match")).firstMatch
            if card.waitForExistence(timeout: 4), card.isHittable {
                card.tap(); scene("detail"); Thread.sleep(forTimeInterval: 4.5)
                app.swipeUp(velocity: .slow); Thread.sleep(forTimeInterval: 3)
                closeSheet(); Thread.sleep(forTimeInterval: 1)
            }
        }
        scene("end"); Thread.sleep(forTimeInterval: 2)
    }

    /// The day's spotlight scout (QA_SCOUT, one outside shoes and cologne): its section of Finds near the top, a slow
    /// look down it, then one of its finds up close. False (nothing shown) when there's no such scout or section.
    private func showScoutFinds(_ scout: String) -> Bool {
        guard !scout.isEmpty, scrollToScoutFinds(scout) else { return false }
        scene("scoutfinds"); Thread.sleep(forTimeInterval: 4)
        app.swipeUp(velocity: .slow); Thread.sleep(forTimeInterval: 2.5)
        app.swipeDown(velocity: .slow); Thread.sleep(forTimeInterval: 1.2)
        // One of this scout's finds: the first card below its section header.
        let header = app.staticTexts.matching(NSPredicate(format: "label == %@", scout)).firstMatch
        let top = header.exists ? header.frame.maxY : 0
        let cards = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "% match")).allElementsBoundByIndex
        if let card = cards.first(where: { $0.isHittable && $0.frame.minY > top }) {
            card.tap(); scene("detail"); Thread.sleep(forTimeInterval: 4.5)
            app.swipeUp(velocity: .slow); Thread.sleep(forTimeInterval: 3)
            closeSheet(); Thread.sleep(forTimeInterval: 1)
        }
        return true
    }

    // MARK: Feature reels (one part of the app per day, on the long-running demo account)

    /// Signs in to the long-running demo account (weeks of hunting) and waits for Today.
    private func launchDemoAccount(extra: [String] = []) {
        let env = ProcessInfo.processInfo.environment
        app.launchArguments += ["-BagetDemoSignedIn"] + extra
        app.launchEnvironment["BAGET_SHOT_EMAIL"] = env["QA_SHOT_EMAIL"] ?? ""
        app.launchEnvironment["BAGET_SHOT_PASSWORD"] = env["QA_SHOT_PASSWORD"] ?? ""
        app.launch()
        _ = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Good '")).firstMatch.waitForExistence(timeout: 60)
        Thread.sleep(forTimeInterval: 3)
    }

    /// Footage for the scout Reel (QA_FEATURE=scout): one scout that has been hunting for a long time (QA_SCOUT). Its card
    /// on Scouts, its section of Finds and a slow look down it, then one find up close (the first whose title has a word
    /// from QA_PICK, else its top find) and the find's photo and why it was picked.
    func testScoutReel() throws {
        let env = ProcessInfo.processInfo.environment
        guard env["QA_FEATURE"] == "scout", let scout = env["QA_SCOUT"], !scout.isEmpty else { throw XCTSkip("no QA_FEATURE=scout") }
        let picks = (env["QA_PICK"] ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        launchDemoAccount()
        tap("Scouts"); Thread.sleep(forTimeInterval: 1.5)
        // Its card near the top of Scouts.
        let name = app.staticTexts.matching(NSPredicate(format: "label == %@", scout)).firstMatch
        for _ in 0..<10 where !(name.exists && name.isHittable && name.frame.minY > 120) {
            app.swipeUp(velocity: .slow); Thread.sleep(forTimeInterval: 0.6)
        }
        if name.exists && name.isHittable && name.frame.minY > 320 {
            name.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0)).withOffset(CGVector(dx: 0, dy: 260)))
            Thread.sleep(forTimeInterval: 1.2)
        }
        scene("scout"); Thread.sleep(forTimeInterval: 4)

        tap("Finds"); Thread.sleep(forTimeInterval: 2)
        guard scrollToScoutFinds(scout) else { note("no finds section for \(scout)"); scene("end"); return }
        scene("scoutfinds"); Thread.sleep(forTimeInterval: 4)
        app.swipeUp(velocity: .slow); scene("scroll"); Thread.sleep(forTimeInterval: 3)

        // The find to open: below this scout's header (if it is still on screen), matching a QA_PICK word if any does.
        let header = app.staticTexts.matching(NSPredicate(format: "label == %@", scout)).firstMatch
        let top = header.exists && header.isHittable ? header.frame.maxY : 100
        var card: XCUIElement?
        // Up to 20 slow swipes: niche picks can sit well below the scout's top matches.
        for _ in 0..<20 where card == nil && !picks.isEmpty {
            for w in picks {
                let hits = app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", w)).allElementsBoundByIndex
                if let c = hits.first(where: { $0.isHittable && $0.frame.minY > top && $0.frame.maxY < self.app.frame.height - 120 }) { card = c; break }
            }
            if card == nil { app.swipeUp(velocity: .slow); Thread.sleep(forTimeInterval: 1.5) }
        }
        if card == nil {
            card = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "% match")).allElementsBoundByIndex
                .first(where: { $0.isHittable && $0.frame.minY > top })
        }
        if let card {
            note("open \(card.label)")
            card.tap(); scene("detail"); Thread.sleep(forTimeInterval: 5)
            app.swipeUp(velocity: .slow); scene("photo"); Thread.sleep(forTimeInterval: 4)
            closeSheet(); Thread.sleep(forTimeInterval: 1)
        }
        scene("end"); Thread.sleep(forTimeInterval: 2)
    }

    /// Raw footage for one-off Reels (QA_FEATURE=concepts): QA_SCOUT's card on Scouts, then each find in QA_ITEMS
    /// ("Scout|word;..."), up close and then its photo. The app restarts before each find so Finds starts fresh.
    func testConceptsReel() throws {
        let env = ProcessInfo.processInfo.environment
        guard env["QA_FEATURE"] == "concepts" else { throw XCTSkip("no QA_FEATURE=concepts") }
        launchDemoAccount()
        if let scout = env["QA_SCOUT"], !scout.isEmpty {
            tap("Scouts"); Thread.sleep(forTimeInterval: 1.5)
            let name = app.staticTexts.matching(NSPredicate(format: "label == %@", scout)).firstMatch
            for _ in 0..<10 where !(name.exists && name.isHittable && name.frame.minY > 120) {
                app.swipeUp(velocity: .slow); Thread.sleep(forTimeInterval: 0.6)
            }
            if name.exists && name.isHittable && name.frame.minY > 320 {
                name.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                    .press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0)).withOffset(CGVector(dx: 0, dy: 260)))
                Thread.sleep(forTimeInterval: 1.2)
            }
            scene("card"); Thread.sleep(forTimeInterval: 5)
        }
        // Chats ("Scout|ask||Scout|ask"): ask the scout, read its answer from the top, then its section of Finds.
        let chats = (env["QA_CHATS"] ?? "").components(separatedBy: "||").map { $0.split(separator: "|", maxSplits: 1).map(String.init) }.filter { $0.count == 2 }
        var flagged: [String] = []
        for (k, c) in chats.enumerated() {
            app.terminate(); launchDemoAccount()
            tap("Scouts"); Thread.sleep(forTimeInterval: 2)
            var opened = false
            for _ in 0..<24 {
                if tapContaining("Talk to \(c[0])", timeout: 1) { opened = true; break }
                app.swipeUp(velocity: .slow); Thread.sleep(forTimeInterval: 0.8)
            }
            guard opened else { note("no chat with \(c[0])"); continue }
            scene("chat\(k)"); Thread.sleep(forTimeInterval: 2.5)
            let field = app.textFields.firstMatch.exists ? app.textFields.firstMatch : app.textViews.firstMatch
            guard field.waitForExistence(timeout: 4) else { closeSheet(); continue }
            field.tap(); Thread.sleep(forTimeInterval: 0.6)
            typeSlowly(field, c[1]); Thread.sleep(forTimeInterval: 1)
            let long = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "(?s).{61,}"))
            let before = long.count
            tap("Send", timeout: 3); scene("send\(k)")
            let deadline = Date().addingTimeInterval(120)
            var answered = false
            while Date() < deadline && !answered { Thread.sleep(forTimeInterval: 1); answered = long.count >= before + 2 }
            scene(answered ? "answer\(k)" : "noanswer\(k)"); Thread.sleep(forTimeInterval: 3)
            let list = app.scrollViews.firstMatch
            if list.exists {
                list.swipeDown(velocity: .slow); scene("readtop\(k)"); Thread.sleep(forTimeInterval: 6)
                list.swipeUp(velocity: .slow); scene("readmore\(k)"); Thread.sleep(forTimeInterval: 5)
            }
            for l in app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Flagged ' AND label ENDSWITH 'in your Finds'")).allElementsBoundByIndex.map(\.label) {
                let title = String(l.dropFirst(8).dropLast(14))
                if !flagged.contains(title) { flagged.append(title); note("flagged\(k): \(title)") }
            }
            closeSheet(); Thread.sleep(forTimeInterval: 1)
            tap("Finds"); Thread.sleep(forTimeInterval: 2)
            if scrollToScoutFinds(c[0]) {
                scene("finds\(k)"); Thread.sleep(forTimeInterval: 4)
                app.swipeUp(velocity: .slow); Thread.sleep(forTimeInterval: 3)
            }
        }
        let items = (env["QA_ITEMS"] ?? "").split(separator: ";").map { $0.split(separator: "|").map(String.init) }.filter { $0.count == 2 }
        for (k, it) in items.enumerated() {
            app.terminate(); launchDemoAccount()
            tap("Finds"); Thread.sleep(forTimeInterval: 2)
            // Every find, not just the new ones.
            tap("All", timeout: 3); Thread.sleep(forTimeInterval: 1.5)
            guard scrollToScoutFinds(it[0]) else { note("no section for \(it[0])"); continue }
            var card: XCUIElement?
            if it[1].hasPrefix("#"), let pos = Int(it[1].dropFirst()) {
                // The scout's k-th find: the k-th card below its section header (scrolling on for the later ones).
                let header = app.staticTexts.matching(NSPredicate(format: "label == %@", it[0])).firstMatch
                let top = header.exists && header.isHittable ? header.frame.maxY : 140
                let bottom = app.frame.height - 140
                var cards = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "% match")).allElementsBoundByIndex
                    .filter { $0.isHittable && $0.frame.minY > top && $0.frame.maxY < bottom }.sorted { $0.frame.minY < $1.frame.minY }
                var k = pos - 1
                if k >= cards.count {
                    k -= max(0, cards.count - 1)
                    app.swipeUp(velocity: .slow); Thread.sleep(forTimeInterval: 1.5)
                    cards = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "% match")).allElementsBoundByIndex
                        .filter { $0.isHittable && $0.frame.minY > 140 && $0.frame.maxY < bottom }.sorted { $0.frame.minY < $1.frame.minY }
                }
                if !cards.isEmpty { card = cards[min(k, cards.count - 1)] }
            }
            for _ in 0..<30 where card == nil {
                let hits = app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", it[1])).allElementsBoundByIndex
                if let c = hits.first(where: { $0.isHittable && $0.frame.minY > 140 && $0.frame.maxY < self.app.frame.height - 140 }) { card = c; break }
                app.swipeUp(velocity: .slow); Thread.sleep(forTimeInterval: 0.7)
            }
            guard let card else { note("not found: \(it[1])"); continue }
            note("open \(card.label)")
            card.tap(); scene("item\(k)"); Thread.sleep(forTimeInterval: 1.5)
            // What the find is (for the captions): its title and price line as the sheet shows them.
            let lines = app.staticTexts.allElementsBoundByIndex.prefix(12).map(\.label).filter { $0.contains("$") || $0.count > 12 }.prefix(4)
            note("item\(k) text: " + lines.joined(separator: " | "))
            Thread.sleep(forTimeInterval: 3)
            app.swipeUp(velocity: .slow); scene("photo\(k)"); Thread.sleep(forTimeInterval: 4.5)
            closeSheet(); Thread.sleep(forTimeInterval: 1)
        }
        // The flagged finds up close: Finds as one flat list, newest first, each opened from a fresh start.
        for (k, title) in flagged.prefix(4).enumerated() {
            app.terminate(); launchDemoAccount(extra: k == 0 ? ["-baget.findsSort", "newest"] : [])
            tap("Finds"); Thread.sleep(forTimeInterval: 2)
            var card: XCUIElement?
            for _ in 0..<8 where card == nil {
                let e = app.staticTexts.matching(NSPredicate(format: "label == %@", title)).firstMatch
                if e.exists && e.isHittable && e.frame.minY > 140 && e.frame.maxY < app.frame.height - 140 { card = e; break }
                app.swipeUp(velocity: .slow); Thread.sleep(forTimeInterval: 0.7)
            }
            guard let card else { note("not found: \(title)"); continue }
            scene("flaglist\(k)"); Thread.sleep(forTimeInterval: 4)
            card.tap(); scene("flagitem\(k)"); Thread.sleep(forTimeInterval: 5)
            note("flagitem\(k) text: " + app.staticTexts.allElementsBoundByIndex.prefix(14).map(\.label).joined(separator: " | "))
            app.swipeUp(velocity: .slow); scene("flagphoto\(k)"); Thread.sleep(forTimeInterval: 5)
            closeSheet(); Thread.sleep(forTimeInterval: 1)
        }
        scene("end"); Thread.sleep(forTimeInterval: 2)
    }

    /// Footage for the Friends reel (QA_FEATURE=friends): a friend's profile with sample data (taste match, shared taste
    /// DNA, their grails, twin finds, gift radar for their birthday), then swapping Taste Cards.
    func testFriendsReel() throws {
        guard ProcessInfo.processInfo.environment["QA_FEATURE"] == "friends" else { throw XCTSkip("no QA_FEATURE=friends") }
        launchDemoAccount(extra: ["-BagetFriendPreview"])
        _ = app.staticTexts["Taste DNA"].waitForExistence(timeout: 15)
        scene("profile"); Thread.sleep(forTimeInterval: 3.5)
        for i in 1...5 { app.swipeUp(velocity: .slow); scene("scroll\(i)"); Thread.sleep(forTimeInterval: 2.2) }
        // The Swap Taste Cards button sits at the bottom of the profile, on screen after the scroll.
        if !tap("Swap Taste Cards", timeout: 3) { app.swipeUp(); tap("Swap Taste Cards", timeout: 3) }
        scene("card"); Thread.sleep(forTimeInterval: 3.5)
        if tap("See mine", timeout: 3) { scene("mine"); Thread.sleep(forTimeInterval: 3) }
        closeSheet(); Thread.sleep(forTimeInterval: 1)
        closeSheet(); Thread.sleep(forTimeInterval: 1)
        if tap("Friends", timeout: 3) { scene("friends"); Thread.sleep(forTimeInterval: 3.5); slowScroll(1, pause: 2) }
        scene("end"); Thread.sleep(forTimeInterval: 2)
    }

    /// Footage for the Chat reel (QA_FEATURE=chat): the scouts, then asking one for something in plain words and its reply.
    func testChatReel() throws {
        let env = ProcessInfo.processInfo.environment
        guard env["QA_FEATURE"] == "chat" else { throw XCTSkip("no QA_FEATURE=chat") }
        let ask = env["QA_PROMPT"] ?? "Find me something like this but under $200, in stock in my size."
        launchDemoAccount()
        tap("Scouts"); scene("scouts"); Thread.sleep(forTimeInterval: 3.5)
        slowScroll(1, pause: 2); app.swipeDown(); app.swipeDown(); Thread.sleep(forTimeInterval: 1)
        // Talk to the scout that fits the ask (QA_SCOUT, e.g. "Sneaker Scout"), scrolling to its card; else the first one.
        var opened = false
        if let scout = env["QA_SCOUT"], !scout.isEmpty {
            for _ in 0..<24 {
                if tapContaining("Talk to \(scout)", timeout: 1) { opened = true; break }
                app.swipeUp(velocity: .slow); Thread.sleep(forTimeInterval: 0.8)
            }
        }
        if !opened { opened = tapContaining("Talk to") }
        if opened {
            scene("chat"); Thread.sleep(forTimeInterval: 2.5)
            let field = app.textFields.firstMatch.exists ? app.textFields.firstMatch : app.textViews.firstMatch
            if field.waitForExistence(timeout: 4) {
                field.tap(); Thread.sleep(forTimeInterval: 0.6)
                typeSlowly(field, ask)
                Thread.sleep(forTimeInterval: 1)
                // Long texts on screen: the ask adds one, the scout's answer another.
                let long = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "(?s).{61,}"))
                let before = long.count
                tap("Send", timeout: 3)
                scene("reply")
                // Wait for the scout's answer (up to 2 minutes), then give it time on screen.
                let deadline = Date().addingTimeInterval(120)
                var answered = false
                while Date() < deadline && !answered {
                    Thread.sleep(forTimeInterval: 3)
                    answered = long.count >= before + 2
                }
                note(answered ? "reply in" : "no reply in 2 minutes")
                Thread.sleep(forTimeInterval: 3)
                // The chat jumps to the end of a long answer: scroll back up so its start is on screen and readable,
                // then read on down.
                let list = app.scrollViews.firstMatch
                if list.exists {
                    list.swipeDown(velocity: .slow); scene("readtop"); Thread.sleep(forTimeInterval: 5)
                    list.swipeUp(velocity: .slow); scene("readmore"); Thread.sleep(forTimeInterval: 5)
                } else { Thread.sleep(forTimeInterval: 5); slowScroll(1, pause: 3) }
            }
            closeSheet(); Thread.sleep(forTimeInterval: 1)
        }
        tap("Finds"); scene("finds"); Thread.sleep(forTimeInterval: 1.5)
        if let scout = env["QA_SCOUT"], !scout.isEmpty, scrollToScoutFinds(scout) {
            // Only what this scout found: its section of Finds at the top of the screen.
            scene("scoutfinds"); Thread.sleep(forTimeInterval: 4)
            app.swipeUp(velocity: .slow); Thread.sleep(forTimeInterval: 2.5)
            // On down its section: what it has found over the weeks, not just today.
            scene("seasoned"); slowScroll(3, pause: 2)
        } else { Thread.sleep(forTimeInterval: 2); slowScroll(1, pause: 2) }
        scene("end"); Thread.sleep(forTimeInterval: 2)
    }

    /// Scrolls Finds (grouped by scout) until the named scout's section header sits near the top. False if not found.
    private func scrollToScoutFinds(_ scout: String) -> Bool {
        // Finds lists scouts with the most new finds first: collapse the sections above this scout's (tap their headers).
        let others = (ProcessInfo.processInfo.environment["QA_ALL_SCOUTS"] ?? "").split(separator: ",").map(String.init).filter { $0 != scout }
        let header = app.staticTexts.matching(NSPredicate(format: "label == %@", scout)).firstMatch
        var done: Set<String> = []
        for _ in 0..<16 {
            if !(header.exists && header.isHittable) {
                if let name = others.first(where: { n in
                    let e = self.app.staticTexts.matching(NSPredicate(format: "label == %@", n)).firstMatch
                    return !done.contains(n) && e.exists && e.isHittable && e.frame.minY > 150 }) {
                    app.staticTexts.matching(NSPredicate(format: "label == %@", name)).firstMatch.tap()
                    done.insert(name); Thread.sleep(forTimeInterval: 0.8); continue
                }
                app.swipeUp(velocity: .slow); Thread.sleep(forTimeInterval: 0.6); continue
            }
            if header.exists && header.isHittable {
                if header.frame.minY > 260 {
                    let from = header.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                    let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0)).withOffset(CGVector(dx: 0, dy: 200))
                    from.press(forDuration: 0.1, thenDragTo: to)
                    Thread.sleep(forTimeInterval: 1.2)
                }
                note("finds of \(scout)")
                return true
            }
            app.swipeUp(velocity: .fast); Thread.sleep(forTimeInterval: 0.5)
        }
        return false
    }

    /// Footage for the Drops reel (QA_FEATURE=drops): what's coming soon, the texts (restocks, price drops, new drops),
    /// and one find up close with its price and stock.
    func testDropsReel() throws {
        guard ProcessInfo.processInfo.environment["QA_FEATURE"] == "drops" else { throw XCTSkip("no QA_FEATURE=drops") }
        launchDemoAccount()
        tap("Finds"); Thread.sleep(forTimeInterval: 2)
        if tapContaining("Notifications") { scene("inbox"); Thread.sleep(forTimeInterval: 3.5); slowScroll(4, pause: 2); closeSheet(); Thread.sleep(forTimeInterval: 1) }
        // The finds themselves, with photos (the Coming soon list is often empty, so it isn't shown).
        scene("finds"); Thread.sleep(forTimeInterval: 3); slowScroll(2, pause: 2); app.swipeDown(); app.swipeDown(); Thread.sleep(forTimeInterval: 1.5)
        if !showScoutFinds(ProcessInfo.processInfo.environment["QA_SCOUT"] ?? "") {
            let card = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "% match")).firstMatch
            if card.waitForExistence(timeout: 4), card.isHittable {
                card.tap(); scene("detail"); Thread.sleep(forTimeInterval: 4.5)
                app.swipeUp(velocity: .slow); Thread.sleep(forTimeInterval: 3)
                closeSheet(); Thread.sleep(forTimeInterval: 1)
            }
        }
        scene("end"); Thread.sleep(forTimeInterval: 2)
    }
}
