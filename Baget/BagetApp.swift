import SwiftUI
import UserNotifications

/// Receives the push-notification token from iOS and hands it to the server.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        let hex = deviceToken.map { String(format: "%02x", $0) }.joined()
        Task { @MainActor in await AppStore.shared.registerDevice(token: hex) }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        Task { @MainActor in AppStore.shared.pushRegistered = false }
    }

    /// A text from a scout wakes the app in the background for a moment: it syncs and prepares the photos,
    /// so the find is already there when the person opens Baget.
    func application(_ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any],
                     fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void) {
        Task { @MainActor in
            await AppStore.shared.backgroundRefresh()
            completionHandler(.newData)
        }
    }
}

@main
struct BagetApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var store = AppStore.shared
    @State private var router = Router()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        UNUserNotificationCenter.current().delegate = NotificationDelegate.shared
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .environment(router)
                .preferredColorScheme(.dark)
                // baget:// links, and website pages opened in the app from its "Open" banner.
                .onOpenURL { url in router.open(url, ready: store.isCloud && UserDefaults.standard.bool(forKey: "baget.onboarded")) }
                .task {
                    #if DEBUG
                    if SmokeTest.enabled { await SmokeTest.run(store: store, router: router); return }
                    // QA's language check walks the sample tour; people always sign in now ("Take a look first" is gone).
                    if ProcessInfo.processInfo.arguments.contains("-BagetSampleTour") && !store.isCloud {
                        store.exploreSamples()
                        // QA: a friend's invite link, as if it had just been tapped.
                        if ProcessInfo.processInfo.arguments.contains("-BagetInvite") { router.open(URL(string: "baget://add?u=alex")!, ready: true) }
                    }
                    if StoreShots.enabled { await StoreShots.run(store: store, router: router); return }
                    if StoreShots.demoSignedIn { await StoreShots.signInForDemo(store: store); return }
                    if PaywallView.screenshotMode { router.sheet = .pro; return }
                    #endif
                    // New accounts are asked during setup, when it means something ("text me when they find something").
                    if store.isCloud { await store.registerForPushIfAsked() }   // never a cold prompt at launch; setup asks with a reason
                    store.listenForProUpdates()
                    await store.syncProEntitlements()
                    await store.loadProProducts()
                    await store.loadPlan()
                    // While the app is open, keep everything fresh in the background, every 3 minutes.
                    while !Task.isCancelled {
                        try? await Task.sleep(for: .seconds(180))
                        if UIApplication.shared.applicationState == .active { await store.refreshQuietly() }
                    }
                }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                // Pick up what your scouts found while the app was closed.
                let gone = Date.now.timeIntervalSince(store.state.lastSeen) / 60
                Task { @MainActor in
                    await store.cameBack(afterMinutes: gone)
                    store.state.lastSeen = .now
                    store.save()
                }
                Analytics.track(.appOpened, ["minutesAway": Int(gone), "signedIn": store.isCloud])
                Analytics.flush()
            case .background:
                store.backgroundEpoch += 1
                store.state.lastSeen = .now
                store.saveNow()
                Notifier.setBadge(store.unreadCount)
                Notifier.scheduleRefresh(everyMinutes: store.state.settings.sweepMinutes)
                Analytics.flush()
            default:
                break
            }
        }
        // iOS wakes the app here for a background sweep; finds arrive as real notifications.
        .backgroundTask(.appRefresh(Notifier.refreshTaskID)) {
            await AppStore.shared.backgroundRefresh()
            let minutes = await MainActor.run { AppStore.shared.state.settings.sweepMinutes }
            Notifier.scheduleRefresh(everyMinutes: minutes)
            await Analytics.flushNow()
        }
    }
}

/// Which sheet is open. One place, so any screen can open any sheet.
enum ActiveSheet: Identifiable, Hashable {
    case inbox, deploy, customizeBar, profile
    case checkout(String)
    case share(itemID: String, friendID: String?, suggestion: Bool)
    case askFriend(itemID: String)
    case suggestFor(String)
    case tastePhoto(String)
    case chat(String)
    case agentIcon(String)
    case swipe, taste
    case ask(String)
    case pro
    case feedback
    case newScout, forYou
    case trending, trendingItem(String)
    case notifyAsk(String)

    var id: String {
        switch self {
        case .inbox: return "inbox"
        case .notifyAsk(let f): return "notify-\(f)"
        case .deploy: return "deploy"
        case .customizeBar: return "customize"
        case .profile: return "profile"
        case .checkout(let f): return "checkout-\(f)"
        case .share(let i, let f, let s): return "share-\(i)-\(f ?? "")-\(s)"
        case .askFriend(let i): return "ask-friend-\(i)"
        case .suggestFor(let f): return "suggest-\(f)"
        case .tastePhoto(let a): return "photo-\(a)"
        case .chat(let a): return "chat-\(a)"
        case .agentIcon(let a): return "icon-\(a)"
        case .swipe: return "swipe"
        case .taste: return "taste"
        case .ask(let f): return "ask-\(f)"
        case .pro: return "pro"
        case .feedback: return "feedback"
        case .newScout: return "newScout"
        case .forYou: return "forYou"
        case .trending: return "trending"
        case .trendingItem(let i): return "trending-\(i)"
        }
    }
}

enum AppTab: Hashable { case live, finds, squad, friends }

@Observable
final class Router {
    var tab: AppTab = .live
    var sheet: ActiveSheet?
    var deployPrefill: Mission?
    var toast: String?
    /// Set when Buy opens a store; when you come back, Baget asks whether you bought it.
    var buyOpened: String? { didSet { if buyOpened != nil { buyOpenedAt = .now } } }
    var buyOpenedAt = Date.distantPast
    var askBought: String?
    /// A find to scroll to and highlight on the Finds tab (from tapping an item on Live).
    var focusFind: String?
    /// Bumped when you tap Today while already on it: Today scrolls back to the top.
    var todayTop = 0
    /// The scout you just sent from "Send a new scout" (its confirmation card shows on Today).
    var scoutSent: (agentID: String, intro: String)?
    /// "Not my size" on a scout that doesn't know your size yet: Baget asks once (the alert lives in RootView).
    var askSize: String?
    /// Words to start "Send a new scout" with (from a link like baget://gift or a website gift guide).
    var newScoutPrefill: String?
    /// Someone's invite you opened: their username, until you say whether to add them (the alert lives in RootView).
    var addFriend: String?
    /// A link that arrived before you were signed in and set up; it opens once you are.
    var pendingLink: URL?
    /// Open Finds on Saved (from "See your saves" when Today's picks are done).
    var openSaved = false
    /// Where the Pro screen was opened from (for "paywall_shown").
    var paywallFrom = "other"

    /// Opens the Pro screen, noting where from.
    @MainActor func showPro(from: String) {
        paywallFrom = from
        sheet = .pro
    }

    /// The username in a friend's invite (baget://add?u=maya or shopbaget.com/add/?u=maya). Nil for any other link.
    nonisolated static func inviteFrom(_ url: URL) -> String? {
        let site = ["shopbaget.com", "www.shopbaget.com"].contains(url.host ?? "") && url.pathComponents.dropFirst().first == "add"
        guard site || (url.scheme == "baget" && url.host == "add") else { return nil }
        let u = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "u" }?.value ?? ""
        let h = u.trimmingCharacters(in: CharacterSet(charactersIn: "@ ")).lowercased()
        return h.range(of: "^[a-z0-9._]{3,24}$", options: .regularExpression) == nil ? nil : h
    }

    /// What a link asks for: a new scout to start (with its first words), or a tab. Handles baget:// links and
    /// shopbaget.com pages (passed in by the website's "Open" banner). Nil for links Baget doesn't know.
    nonisolated static func linkTarget(_ url: URL) -> (prefill: String?, tab: AppTab?)? {
        let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let q = comps?.queryItems?.first { $0.name == "q" }?.value.map { String($0.prefix(120)) }
        var key: String
        if url.scheme == "baget" {
            key = url.host ?? ""
        } else if ["shopbaget.com", "www.shopbaget.com"].contains(url.host ?? "") {
            key = url.pathComponents.dropFirst().first ?? ""
        } else { return nil }
        if key == "scout" { return (q ?? "", nil) }
        let starts: [String: String] = [
            "gift": String(localized: "Gifts for "), "gifts": String(localized: "Gifts for "), "ai-gift-finder": String(localized: "Gifts for "),
            "ai-perfume-finder": String(localized: "Perfume I'd love: "), "ai-sneaker-finder": String(localized: "Sneakers in my style: "),
            "ai-watch-finder": String(localized: "A watch for me: "), "ai-fashion-stylist": String(localized: "Clothes in my style: "),
            "ai-vintage-furniture-finder": String(localized: "Furniture and decor I'd love: "),
        ]
        if let s = starts[key] { return (q ?? s, nil) }
        if key == "finds" { return (nil, .finds) }
        return (nil, .live)
    }

    /// Opens a link now if you're signed in and set up, otherwise once you are.
    @MainActor func open(_ url: URL, ready: Bool) {
        guard let target = Self.linkTarget(url) else { return }
        guard ready else { pendingLink = url; return }
        pendingLink = nil
        Analytics.track(.linkOpened, ["to": url.scheme == "baget" ? (url.host ?? "") : (url.pathComponents.dropFirst().first ?? "home")])
        if let friend = Self.inviteFrom(url) {
            sheet = nil
            tab = .friends
            // Once any open sheet has closed: an alert can't show while one is leaving.
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(600))
                self.addFriend = friend
            }
        } else if let p = target.prefill {
            newScoutPrefill = p
            sheet = .newScout
        } else if let t = target.tab {
            sheet = nil
            tab = t
        }
    }

    /// The note after passing on a find (or the size question, for "Not my size" on a scout without a size).
    @MainActor func passed(_ r: AppStore.PassReason, agent: Agent?) {
        let name = agent?.name ?? String(localized: "Your scout")
        if r == .size, let a = agent {
            if a.size.trimmingCharacters(in: .whitespaces).isEmpty { askSize = a.id }
            else { say(String(localized: "Passed. \(name) will stick to size \(a.size)")) }
            return
        }
        switch r {
        case .price: say(String(localized: "Got it. \(name) will keep to lower prices"))
        case .style: say(String(localized: "Got it. \(name) will send fewer like this"))
        case .have: say(String(localized: "Got it. You won't see this one again"))
        case .brand: say(String(localized: "Got it. \(name) will steer clear of that brand"))
        case .product: say(String(localized: "Got it. \(name) will stay closer to what you asked for"))
        case .size, .later: say(String(localized: "Passed"))
        }
    }

    /// Opens an item in Finds. If it isn't there yet, its agent adds it first.
    @MainActor func openInFinds(_ story: Story, store: AppStore) {
        var find = store.state.finds.first { $0.itemID == story.item.id }
        if find == nil, let aid = story.agentID, !(story.match?.notInSize ?? false) {
            find = store.ensureFind(agentID: aid, itemID: story.item.id)
            if find != nil { Analytics.track(.storySentToAgent, ["category": story.item.category.rawValue, "from": "tap"]) }
        }
        guard let f = find else {
            say(story.agentID == nil ? String(localized: "Set up a \(story.item.category.info.label.lowercased()) scout to track this") : String(localized: "Not in your size, so it isn't in Finds"))
            return
        }
        switch f.status {
        case .passed: store.undoPass(f.id)            // you went looking for it, so bring it back
        case .removed: store.restoreFind(f.id)
        case .acquired: say(String(localized: "You bought this one")); return
        default: break
        }
        focusFind = f.id
        tab = .finds
    }

    @MainActor func say(_ text: String) {
        withAnimation { toast = text }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.6))
            if self.toast == text { withAnimation { self.toast = nil } }
        }
    }
}
