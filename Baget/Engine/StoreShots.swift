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

    static let newDeck = Notification.Name("BagetShotsDeck")
    /// Setup's two boxes, already written (picture 3).
    static let setupTexts = ["Smoky, woody perfume. I love Tobacco Vanille. Nothing sweet or fruity.",
                             "Mid-century furniture, walnut and cane, for a small apartment."]
    /// The finds in the pictures, best first: real ones in the demo account, picked by the workflow (find ids, commas).
    private static var all: [String: Find] = [:]
    private static var picks: [String] {
        (ProcessInfo.processInfo.environment["BAGET_SHOT_FINDS"] ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
    }
    /// Texts left out of the pictures: old wording, sold out, or the same thing twice.
    private static let skip = ["—", "Gypsy", "Lorier", "back in stock", "Autoportrait"]
    private static var detail: String? { ProcessInfo.processInfo.environment["BAGET_SHOT_DETAIL"]?.lowercased() }
    /// Today's cards, in the order above.
    static func deck(_ store: AppStore) -> [String] { store.state.finds.map(\.id) }

    /// Shows only the picked finds, their scouts and those scouts' newest texts. On this phone only: nothing is sent or saved.
    private static func curate(_ store: AppStore, lead: Int = 0) {
        guard !picks.isEmpty else { return }
        for f in store.state.finds where all[f.id.lowercased()] == nil { all[f.id.lowercased()] = f }
        var finds = picks.compactMap { all[$0] }
        guard !finds.isEmpty else { return }
        for i in finds.indices { finds[i].score = i == lead ? 95 : max(61, 92 - i); finds[i].status = .open }
        let scouts = Set(finds.map(\.agentID))
        // Finds puts the scout with the most first: the lead's keeps all of its own, the others one each.
        let leadScout = finds.indices.contains(lead) ? finds[lead].agentID : nil
        var one = Set<String>()
        store.state.finds = finds.filter { lead == 0 || $0.agentID == leadScout || one.insert($0.agentID).inserted }
        store.state.agents = store.state.agents.filter { scouts.contains($0.id) }
        store.state.notes = Array(store.state.notes.filter { n in n.kind == .available && n.agentID.map { scouts.contains($0) } == true && !skip.contains(where: { n.body.contains($0) }) }
            .sorted { $0.date > $1.date }.prefix(7))
        for i in store.state.notes.indices { store.state.notes[i].read = i > 2 }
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

        UserDefaults.standard.set(9, forKey: "baget.findsTips")
        curate(store)
        await store.prefetchPhotos(limit: 40)
        try? await Task.sleep(for: .seconds(2))
        NotificationCenter.default.post(name: newDeck, object: nil)
        await shot("1-today", router) { curate(store); router.sheet = nil; router.tab = .live }
        await shot("2-finds", router) { curate(store, lead: 1); router.tab = .finds }
        await shot("5-texts", router) { curate(store); router.sheet = .inbox }
        await shot("6-squad", router) { curate(store); router.sheet = nil; router.tab = .squad }
        // Setup shows for an account with no scouts yet (only this phone's copy is emptied, never the account).
        let scouts = store.state.agents
        store.state.agents = []
        UserDefaults.standard.set(true, forKey: "baget.howToSeen")
        UserDefaults.standard.set(false, forKey: "baget.onboarded")
        await shot("3-describe", router) {}
        store.state.agents = scouts
        UserDefaults.standard.set(true, forKey: "baget.onboarded")
        try? await Task.sleep(for: .seconds(2))
        await shot("4-find", router) { curate(store); router.tab = .finds; router.focusFind = detail }
        // No Pro screen: App Review rejects screenshots that show the app's price (Guideline 2.3.7).
        mark("shots-done")
    }

    /// Shows a screen, lets photos load, then waits (up to a minute) for the workflow to take the picture.
    private static func shot(_ name: String, _ router: Router, _ show: () -> Void) async {
        // One picture on its own, when the rest are already good.
        if let only = ProcessInfo.processInfo.environment["BAGET_SHOT_ONLY"], !only.isEmpty, only != name { return }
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
