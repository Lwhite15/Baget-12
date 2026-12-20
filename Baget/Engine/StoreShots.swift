#if DEBUG
import Foundation

/// Debug builds only. Launched with -BagetStoreShots by the "Store screenshots" workflow on the large iPhone simulator:
/// signs into the screenshots account (credentials come from the workflow, never stored in the app), then shows each
/// screen and writes Documents/shot-<name>. The workflow takes the screenshot and answers with Documents/taken-<name>.
@MainActor
enum StoreShots {
    static var enabled: Bool { ProcessInfo.processInfo.arguments.contains("-BagetStoreShots") }
    /// Demo footage: sign in to the long-running demo account the same way, then hand the app to the UI test.
    static var demoSignedIn: Bool { ProcessInfo.processInfo.arguments.contains("-BagetDemoSignedIn") }

    static func signInForDemo(store: AppStore) async {
        Analytics.enabled = false
        UserDefaults.standard.set(true, forKey: "baget.onboarded")
        let env = ProcessInfo.processInfo.environment
        guard let email = env["BAGET_SHOT_EMAIL"], let password = env["BAGET_SHOT_PASSWORD"] else { return }
        do {
            try await Backend.shared.signInWithEmail(email: email, password: password)
            guard let uid = Backend.shared.userID else { return }
            store.state = AppState()
            store.state.accountID = uid
            Catalog.cloud = [:]
            Catalog.useCloud = true
            store.save()
        } catch { return }
        await store.pull()
        await store.loadPlan()
        await store.loadForYou()
        // Photos ready before the camera rolls.
        await store.prefetchPhotos(limit: 60)
    }

    /// Demo footage without UI tests (they hung for 40+ minutes on Dec 17): with BAGET_AUTOPLAY="Scout|message" the app
    /// goes to Scouts, opens that scout's chat and types the message itself. Writes Documents/autoplay-done at the end.
    static var autoplayText: String?
    static func runAutoplay(store: AppStore, router: Router) async {
        let parts = (ProcessInfo.processInfo.environment["BAGET_AUTOPLAY"] ?? "").split(separator: "|", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return }
        mark("autoplay-start")
        try? await Task.sleep(for: .seconds(4))
        router.tab = .squad
        try? await Task.sleep(for: .seconds(4))
        if parts[0] == "tour" { await runTour(store: store, router: router, pick: parts[1]); return }
        // The scouts can load a few seconds after sign-in (Dec 20: "no scout named Scent Hunter" twice), so wait for them.
        for _ in 0..<40 where !store.state.agents.contains(where: { $0.name == parts[0] }) { try? await Task.sleep(for: .milliseconds(500)) }
        guard let a = store.state.agents.first(where: { $0.name == parts[0] }) else { mark("autoplay-done", "no scout named \(parts[0])"); return }
        autoplayText = parts[1]
        router.sheet = .chat(a.id)
    }
    static func autoplayMark(_ name: String, _ text: String = "") { mark(name, text) }

    /// The long-running scouts tour (BAGET_AUTOPLAY="tour|<words of the find to open>", BAGET_TOUR_NOTE=<words of the text
    /// to stop on>): Today, then Notifications scrolled from today back to the oldest text and to that one text, then
    /// Finds and the picked find up close. Real data only; it reads and shows, and changes nothing.
    static var tourNote: String? {
        let env = ProcessInfo.processInfo.environment
        guard env["BAGET_AUTOPLAY"]?.hasPrefix("tour|") == true else { return nil }
        return env["BAGET_TOUR_NOTE"] ?? "same family"
    }
    static var tourInboxDone = false
    static func runTour(store: AppStore, router: Router, pick: String) async {
        mark("tour-today")
        try? await Task.sleep(for: .seconds(5))
        mark("tour-inbox")
        router.sheet = .inbox
        for _ in 0..<120 where !tourInboxDone { try? await Task.sleep(for: .milliseconds(500)) }
        router.sheet = nil
        try? await Task.sleep(for: .seconds(1.2))
        mark("tour-finds")
        router.tab = .finds
        try? await Task.sleep(for: .seconds(5))
        let words = pick.lowercased().split(separator: " ").map(String.init)
        let f = store.state.finds.first { f in
            guard f.status == .open || f.status == .liked, let t = Catalog.item(f.itemID)?.title.lowercased() else { return false }
            return words.allSatisfy { t.contains($0) }
        }
        if let f {
            mark("tour-detail")
            router.focusFind = f.id
            try? await Task.sleep(for: .seconds(10))
        }
        mark("autoplay-done", "notes \(store.state.notes.count), finds \(store.state.finds.count), scouts \(store.state.agents.count), pick \(f == nil ? "not found" : "found")")
    }

    private static var docs: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }
    private static func mark(_ name: String, _ text: String = "") { FileManager.default.createFile(atPath: docs.appendingPathComponent(name).path, contents: Data(text.utf8)) }
    private static func exists(_ name: String) -> Bool { FileManager.default.fileExists(atPath: docs.appendingPathComponent(name).path) }

    static func run(store: AppStore, router: Router) async {
        Analytics.enabled = false
        UserDefaults.standard.set(true, forKey: "baget.onboarded")
        let env = ProcessInfo.processInfo.environment
        await shot("welcome", router) {}   // the sign-in screen, before signing in (for review, not the store set)
        guard let email = env["BAGET_SHOT_EMAIL"], let password = env["BAGET_SHOT_PASSWORD"] else { mark("shots-error", "no credentials in the launch environment"); return }
        do {
            try await Backend.shared.signInWithEmail(email: email, password: password)
            // What didSignIn does, minus the notification permission prompt (nobody is there to tap it).
            guard let uid = Backend.shared.userID else { mark("shots-error", "signed in but no user id"); return }
            store.state = AppState()
            store.state.accountID = uid
            Catalog.cloud = [:]
            Catalog.useCloud = true
            store.save()
            mark("stage-signed-in")
        } catch { mark("shots-error", "sign-in: \((error as? LocalizedError)?.errorDescription ?? String(describing: error))"); return }
        await store.pull()
        mark("stage-pulled")
        await store.loadPlan()
        await store.loadForYou()
        mark("stage-loaded")
        try? await Task.sleep(for: .seconds(3))

        await shot("1-today", router) { router.sheet = nil; router.tab = .live }
        await shot("2-finds", router) { router.sheet = nil; router.tab = .finds }
        await shot("3-swipe", router) { router.sheet = .swipe }
        await shot("4-texts", router) { router.sheet = .inbox }
        await shot("5-squad", router) { router.sheet = nil; router.tab = .squad }
        // No Pro screen: App Review rejects screenshots that show the app's price (Guideline 2.3.7).
        mark("shots-done")
    }

    /// Shows a screen, lets photos load, then waits (up to a minute) for the workflow to take the picture.
    private static func shot(_ name: String, _ router: Router, _ show: () -> Void) async {
        if router.sheet != nil { router.sheet = nil; try? await Task.sleep(for: .seconds(1.2)) }
        show()
        try? await Task.sleep(for: .seconds(6))
        mark("shot-\(name)")
        for _ in 0..<120 {
            if exists("taken-\(name)") { return }
            try? await Task.sleep(for: .milliseconds(500))
        }
    }
}
#endif
