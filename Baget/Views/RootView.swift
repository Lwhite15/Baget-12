import StoreKit
import SwiftUI

struct RootView: View {
    @Environment(\.requestReview) private var requestReview
    @Environment(AppStore.self) private var store
    @Environment(Router.self) private var router
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("baget.onboarded") private var onboarded = false
    @AppStorage("baget.howToSeen") private var howToSeen = false
    @State private var showHowTo = false
    /// iPhone Duo, and whether its window is wider than tall (the inner display turned on its side).
    @State private var duo = false
    @State private var wide = false
    /// Setup is on screen (kept open until it's finished, see the cover below).
    @State private var setupOpen = false
    #if DEBUG
    @State private var friendPreview = FriendPreview.enabled
    #endif

    var body: some View {
        @Bindable var router = router
        // Tapping Today again while on it scrolls Today back to the top.
        TabView(selection: Binding(get: { router.tab }, set: { t in
            if t == .live && router.tab == .live { router.todayTop += 1 }
            router.tab = t
        })) {
            screen(TodayView()).tabItem { Label("Today", systemImage: "sun.max.fill") }.tag(AppTab.live)
            screen(FindsView()).tabItem { Label("Finds", systemImage: "bag.fill") }.tag(AppTab.finds)
                .badge(store.state.finds.filter { $0.status == .open }.count)
            screen(SquadView()).tabItem { Label("Scouts", systemImage: "binoculars.fill") }.tag(AppTab.squad)
            screen(FriendsView()).tabItem { Label("Friends", systemImage: "heart.circle.fill") }.tag(AppTab.friends)
                .badge(friendsWaiting)
        }
        .tint(Theme.accent)
        .environment(\.duoWide, wide)
        .onGeometryChange(for: Bool.self) { $0.size.width > $0.size.height } action: { wide = $0 }
        .onAppear { duo = Duo.detect() }
        .overlay { if !wide { FlightLayer() } }
        .overlay(alignment: .top) { bannerView }
        .overlay(alignment: .bottom) { toastView }
        .sheet(item: $router.sheet) { sheet in
            Group {
                sheetContent(sheet)
            }
            .environment(store)
            .environment(router)
            .environment(\.duoWide, wide)
            .preferredColorScheme(.dark)
            .presentationBackground(Theme.panel)
        }
        .onChange(of: store.openNoteFromSystem) { _, id in
            guard let id else { return }
            store.openNoteFromSystem = nil
            Task { @MainActor in
                if store.isCloud && !store.state.notes.contains(where: { $0.id == id }) { await store.pull() }
                open(noteID: id)
            }
        }
        .onChange(of: store.syncProblem) { _, problem in
            guard let problem else { return }
            store.syncProblem = nil
            router.say(problem)
        }
        // After a like: offer texts about it. If a sheet (the swipe deck, say) is open, it waits until that closes.
        .onChange(of: store.askPush) { _, _ in showPushAsk() }
        .onChange(of: router.sheet) { _, s in if s == nil { showPushAsk() } }
        // After a win: Apple's rating prompt, a moment later so it doesn't land mid-swipe.
        .onChange(of: store.askForReview) { _, ask in
            guard ask else { return }
            store.askForReview = false
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(1200))
                guard router.sheet == nil else { return }
                requestReview()
                Analytics.track(.reviewAsked)
            }
        }
        // Back from a store after tapping Buy: did you buy it? A yes is logged and teaches the agent.
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active, let id = router.buyOpened else { return }
            router.buyOpened = nil
            // Only after a real look at the store (20 seconds or more), and only once per find.
            guard Date.now.timeIntervalSince(router.buyOpenedAt) >= 20 else { return }
            var asked = UserDefaults.standard.stringArray(forKey: "baget.askedBought") ?? []
            guard !asked.contains(id) else { return }
            asked.append(id)
            UserDefaults.standard.set(Array(asked.suffix(300)), forKey: "baget.askedBought")
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(700))
                if store.state.finds.contains(where: { $0.id == id && $0.status != .acquired }) { router.askBought = id }
            }
        }
        .alert(boughtTitle, isPresented: Binding(get: { router.askBought != nil }, set: { if !$0 { router.askBought = nil } })) {
            Button("Yes, I bought it") {
                if let id = router.askBought, let f = store.state.finds.first(where: { $0.id == id }), let item = Catalog.item(f.itemID) {
                    let amount = item.priceKnown ? item.price : 0
                    store.confirmPurchase(id, amount: amount)
                    Analytics.track(.purchaseConfirmed, ["amount": amount, "category": item.category.rawValue, "score": f.score, "from": "buy"])
                    router.say(String(localized: "Nice. It's off your list, and \(store.agent(f.agentID)?.name ?? "your agent") will find more like it."))
                }
                router.askBought = nil
            }
            Button("Not yet", role: .cancel) { router.askBought = nil }
        } message: {
            Text("Your scout learns the most from what you actually buy.")
        }
        .modifier(SizeAlert())
        .modifier(InviteAlert())
        // First run after signing in with no agents yet: the 30-second setup.
        // Once open, it stays open until they finish: the new scouts arriving mid-setup mustn't close it before "Your scouts are hunting".
        .fullScreenCover(isPresented: Binding(get: { needsSetup },
                                              set: { if !$0 { setupOpen = false; onboarded = true } })) {
            OnboardingView().environment(store).onAppear { setupOpen = true }
        }
        // Right after setup, before Today: a short "How Baget works", once.
        .onChange(of: onboarded) { _, done in
            guard done, !howToSeen, store.isCloud else { return }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(0.7))
                showHowTo = true
            }
        }
        .fullScreenCover(isPresented: $showHowTo, onDismiss: { howToSeen = true }) {
            HowToView()
        }
        #if DEBUG
        // After the account's finds load, so the sample friend shows real product photos.
        .sheet(isPresented: Binding(get: { friendPreview && !store.needsWelcome && !store.state.finds.isEmpty }, set: { friendPreview = $0 })) {
            FriendProfileView(friend: FriendPreview.friend, preview: FriendPreview.profile).environment(store).environment(router)
                .presentationDetents([.large]).presentationBackground(Theme.panel).preferredColorScheme(.dark)
        }
        #endif
        .onChange(of: store.ringEarned) { _, code in
            guard let code, let ring = Ring(rawValue: code) else { return }
            router.say(String(localized: "Ring earned: \(ring.name). Wear it from your icon in Settings."))
            store.ringEarned = nil
        }
        .onReceive(NotificationCenter.default.publisher(for: FeedbackCapture.shake)) { _ in
            // Shake anywhere: send feedback with a screenshot of what was on screen.
            guard store.isCloud, router.sheet == nil else { return }
            FeedbackCapture.pending = FeedbackCapture.snapshot()
            router.sheet = .feedback
        }
        .fullScreenCover(isPresented: Binding(get: { store.needsWelcome }, set: { _ in })) {
            WelcomeView().environment(store)
        }
        // A link that came in before sign-in or setup opens once you're in.
        .onChange(of: store.isCloud && onboarded && !store.needsWelcome, initial: true) { _, ready in
            if ready, let url = router.pendingLink {
                Task { @MainActor in try? await Task.sleep(for: .seconds(0.8)); router.open(url, ready: true) }
            }
        }
    }

    /// What friends sent you, and who's asking you something.
    private var friendsWaiting: Int {
        store.state.suggestions.filter { $0.status == .new }.count + store.incomingAsks.filter { $0.answer == nil }.count
    }

    @ViewBuilder private func sheetContent(_ sheet: ActiveSheet) -> some View {
        switch sheet {
        case .inbox: InboxView()
        case .deploy: DeployAgentView(prefill: router.deployPrefill)
        case .customizeBar: CustomizeBarView()
        case .profile: ProfileView()
        case .checkout(let id): CheckoutView(findID: id)
        case .share(let itemID, let friendID, let suggestion): ShareView(itemID: itemID, preselect: friendID, isSuggestion: suggestion)
        case .askFriend(let itemID): AskFriendView(itemID: itemID)
        case .suggestFor(let fid): SuggestForView(friendID: fid)
        case .tastePhoto(let aid): TastePhotoView(agentID: aid)
        case .chat(let aid): ChatView(agentID: aid)
        case .agentIcon(let aid): AgentIconView(agentID: aid)
        case .swipe: SwipeDeckView()
        case .taste: TasteView()
        case .pro: PaywallView()
        case .feedback: FeedbackView()
        case .newScout: NewScoutSheet()
        case .forYou: ForYouScreen()
        case .trending: TrendingScreen()
        case .notifyAsk(let fid): NotifyAskSheet(findID: fid)
        case .trendingItem(let id): NavigationStack { TrendingDetail(itemID: id) }
        case .ask(let fid):
            if let f = store.state.finds.first(where: { $0.id == fid }) {
                // The scout that found it may have been deleted: ask whichever current scout fits best.
                if let a = store.scoutFor(f) { ChatView(agentID: a.id, aboutFindID: fid) }
                else { NoScoutView() }
            }
        }
    }

    private var needsSetup: Bool {
        guard !onboarded, store.isCloud else { return false }
        if setupOpen { return true }
        return !store.needsWelcome && store.state.agents.isEmpty && store.state.lastSynced != nil
    }

    private func screen<V: View>(_ content: V) -> some View {
        NavigationStack {
            ZStack {
                LitBackground()
                // Baget is a portrait iPhone app, so a window wider than tall is the Duo's inner display on its side.
                // iOS still calls that compact width (like any phone in landscape), which switched off the Duo layouts
                // (fold-aware rows, 4-column grids, card sizes). The content is told it's wide; the bars aren't.
                content.environment(\.horizontalSizeClass, wide ? .regular : nil)
            }
            // No large-title band: each screen has its own heading, so content starts right under the bar.
            .navigationBarTitleDisplayMode(.inline)
            .modifier(BrandBar(duo: duo || wide, avatar: avatarButton, brand: brandMark, bell: bellButton))
        }
    }

    private var avatarButton: some View {
        Button { router.sheet = .profile } label: { AvatarView(size: 30) }
            .accessibilityLabel("You: icon, settings and account")
    }

    private var brandMark: some View {
        HStack(spacing: 0) {
            AppIcon(size: 26).padding(.trailing, 8)
            Text("Baget").foregroundStyle(Theme.ink)
            Text(".").gradientText()
        }
        .font(.system(size: 22, weight: .heavy))
        .tracking(-0.8)
        .fixedSize()
        .accessibilityAddTraits(.isHeader)
    }

    private var bellButton: some View {
        Button { router.sheet = .inbox } label: {
            Image(systemName: "bell.fill")
                .foregroundStyle(Theme.ink)
                .overlay(alignment: .topTrailing) {
                    if store.unreadCount > 0 {
                        Text(store.unreadCount > 9 ? "9+" : "\(store.unreadCount)")
                            .font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
                            .padding(.horizontal, 3).frame(minWidth: 14, minHeight: 14)
                            // Inside the round button: iOS 26 cuts off anything past its edge.
                            .background(Capsule().fill(Theme.hot)).offset(x: 4, y: -5)
                    }
                }
        }
        .accessibilityLabel("Notifications, \(store.unreadCount) unread")
    }


    private var boughtTitle: String {
        guard let id = router.askBought, let f = store.state.finds.first(where: { $0.id == id }),
              let item = Catalog.item(f.itemID) else { return String(localized: "Did you buy it?") }
        return String(localized: "Did you buy the \(item.title)?")
    }

    @ViewBuilder private var bannerView: some View {
        if let n = store.banner {
            Button {
                store.banner = nil
                router.sheet = .inbox
            } label: {
                HStack(alignment: .top, spacing: 11) {
                    NoteIcon(note: n)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(store.noteSender(n)).font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink)
                            Spacer()
                            Text("now").font(.caption2).foregroundStyle(Theme.muted)
                        }
                        Text(n.body).font(.subheadline).foregroundStyle(Theme.ink).multilineTextAlignment(.leading).lineLimit(3)
                    }
                }
                .padding(12)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Theme.line))
                .padding(.horizontal, 12)
            }
            .buttonStyle(.plain)
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    @ViewBuilder private var toastView: some View {
        if let t = router.toast {
            Text(t)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.ink)
                .padding(.horizontal, 16).padding(.vertical, 11)
                .background(Theme.panel, in: Capsule())
                .overlay(Capsule().strokeBorder(Theme.line))
                .padding(.bottom, 64)
                .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    /// Shows the texts offer for the find just liked, a beat after the like so its "Saved" note shows first.
    private func showPushAsk() {
        guard let id = store.askPush, router.sheet == nil else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(900))
            guard store.askPush == id, router.sheet == nil else { return }
            store.askPush = nil
            router.sheet = .notifyAsk(id)
        }
    }

    private func open(noteID: String) {
        guard let n = store.state.notes.first(where: { $0.id == noteID }) else { return }
        store.markRead([noteID])
        Analytics.track(.notificationOpened, ["kind": n.kind.rawValue])
        if n.friendID != nil || n.kind == .friend { router.tab = .friends; return }
        if n.kind == .digest { router.tab = .live; return }   // Today's Drop
        if let fid = n.findID, store.state.finds.contains(where: { $0.id == fid }) {
            router.focusFind = fid
            router.tab = .finds
        } else {
            router.tab = n.kind == .learned ? .squad : .finds
        }
    }
}

/// Baget's logo, the "Agent b": a lowercase b whose bowl wears an orange visor. Same drawing as the home-screen icon.
struct AppIcon: View {
    var size: CGFloat = 36
    static let ground = Color(red: 0x2B / 255, green: 0x3B / 255, blue: 1.0)
    static let visor = Color(red: 1.0, green: 0x6A / 255, blue: 0x1A / 255)
    var body: some View {
        Canvas { ctx, sz in
            let k = sz.width / 100
            func r(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
                CGRect(x: x * k, y: y * k, width: w * k, height: h * k)
            }
            ctx.fill(Path(roundedRect: r(23, 17, 12, 66), cornerRadius: 6 * k), with: .color(.white))
            ctx.fill(Path(ellipseIn: r(25, 31, 52, 52)), with: .color(.white))
            ctx.fill(Path(ellipseIn: r(37, 43, 28, 28)), with: .color(Self.ground))
            ctx.fill(Path(roundedRect: r(40, 53, 22, 8), cornerRadius: 4 * k), with: .color(Self.visor))
        }
        .frame(width: size, height: size)
        .background(Self.ground)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.224, style: .continuous))
        .accessibilityHidden(true)
    }
}

/// The sender's icon on a notification: the agent's own icon, or Baget's.
struct NoteIcon: View {
    @Environment(AppStore.self) private var store
    let note: AppNote
    var body: some View {
        if note.friendID == nil, let id = note.agentID, let a = store.agent(id) {
            AgentAvatarView(agent: a, size: 36)
        } else {
            AppIcon()
        }
    }
}

/// The bar along the top of each tab: your icon, the Baget mark and the bell. On a regular iPhone it's the navigation
/// bar. On the iPhone Duo, iOS puts the navigation bar in the status bar's row, right up against the clock, so Baget
/// draws the same bar itself just below the status bar instead.
private struct BrandBar<A: View, B: View, C: View>: ViewModifier {
    let duo: Bool
    let avatar: A
    let brand: B
    let bell: C

    func body(content: Content) -> some View {
        if duo {
            content
                .toolbar(.hidden, for: .navigationBar)
                .safeAreaInset(edge: .top, spacing: 0) {
                    HStack {
                        avatar.buttonStyle(.plain)
                        Spacer(minLength: 8)
                        brand
                        Spacer(minLength: 8)
                        bell.buttonStyle(.plain).font(.system(size: 19)).frame(width: 44, height: 44)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial)
                }
        } else {
            content
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) { avatar }
                    // The name sits in the middle; on iOS 26 a leading text item gets squeezed into a glass bubble.
                    ToolbarItem(placement: .principal) { brand }
                    ToolbarItemGroup(placement: .topBarTrailing) { bell }
                }
                .toolbarBackground(.ultraThinMaterial, for: .navigationBar)
        }
    }
}

/// Opened a friend's invite link: asks before sending them a request.
private struct InviteAlert: ViewModifier {
    @Environment(AppStore.self) private var store
    @Environment(Router.self) private var router

    func body(content: Content) -> some View {
        content.alert(String(localized: "Add @\(router.addFriend ?? "") as a friend?"),
                      isPresented: Binding(get: { router.addFriend != nil }, set: { if !$0 { router.addFriend = nil } })) {
            Button("Add") {
                guard let h = router.addFriend else { return }
                Task { @MainActor in router.say(await store.addFriendCloud(h).message) }
            }
            Button("Not now", role: .cancel) {}
        } message: {
            Text("Once they accept, you can see how close your taste is and send each other finds.")
        }
    }
}

/// "Not my size" on a scout that doesn't know your size yet: asks once.
private struct SizeAlert: ViewModifier {
    @Environment(AppStore.self) private var store
    @Environment(Router.self) private var router
    @State private var sizeText = ""

    func body(content: Content) -> some View {
        content
        .alert(String(localized: "What size should \(store.agent(router.askSize ?? "")?.name ?? "your scout") look for?"),
               isPresented: Binding(get: { router.askSize != nil }, set: { if !$0 { router.askSize = nil } })) {
            TextField(String(localized: "e.g. M, 32x30, 10.5"), text: $sizeText)
            Button("Save") {
                if let id = router.askSize, !sizeText.trimmingCharacters(in: .whitespaces).isEmpty {
                    store.setSize(id, sizeText)
                    router.say(String(localized: "Got it. \(store.agent(id)?.name ?? "Your scout") will stick to size \(store.agent(id)?.size ?? sizeText)"))
                }
                router.askSize = nil; sizeText = ""
            }
            Button("Skip", role: .cancel) { router.askSize = nil; sizeText = "" }
        } message: {
            Text("It'll only bring you things that come in your size. You can change it any time.")
        }
    }
}
