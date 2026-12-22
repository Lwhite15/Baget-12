import SwiftUI
import AuthenticationServices
import ImageIO

/// First screen before sign-in (Dec 18 redesign): a magazine cover that cycles through recent finds like stories,
/// one bold line, then Continue with Apple. Existing email accounts sign in from the small link at the bottom.
struct WelcomeView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var nonce = Backend.makeNonce()
    @State private var working = false
    @State private var error: String?
    @State private var showEmail = false
    @State private var covers: [WelcomeCover] = [WelcomeCover.loading]
    @State private var photos: [URL: UIImage] = [:]
    @State private var index = 0
    @State private var progress: CGFloat = 0

    private static let dwell: Double = 3.5
    /// UI tests wait for a still screen, so under test the cover doesn't cycle.
    private static let still = ProcessInfo.processInfo.arguments.contains("-BagetUITest")

    var body: some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                cover(covers[index % covers.count])
                    .frame(height: max(300, geo.size.height * 0.56))
                    .contentShape(Rectangle())
                    .onTapGesture { next() }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityHint(Text("Shows the next find"))
                ScrollView {
                    bottom.padding(.horizontal, 24).padding(.top, 20).padding(.bottom, 12)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            .ignoresSafeArea(edges: .top)
        }
        .background(Theme.bg.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showEmail) { EmailSignInView().presentationDetents([.large]) }
        .task { showCached(); await loadLiveCovers() }
        .task(id: index) {
            guard !Self.still else { return }
            restartBar()
            try? await Task.sleep(for: .seconds(Self.dwell))
            if !Task.isCancelled, !working, !showEmail { next() }
        }
    }

    // MARK: Cover

    private func cover(_ c: WelcomeCover) -> some View {
        ZStack {
            c.tint
            if let url = c.image, let photo = photos[url] {
                // The store's own photo, framed: the background cut-out used elsewhere leaves scraps on some photos.
                Image(uiImage: photo).resizable().interpolation(.high).scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .shadow(color: .black.opacity(0.3), radius: 18, y: 10)
                    .padding(.horizontal, 48).padding(.top, 104).padding(.bottom, 138)
                    .id(url)
                    .transition(.opacity)
            } else if c.id == WelcomeCover.loading.id {
                // First launch, finds still on their way: a quiet spinner, never an empty icon.
                ProgressView().tint(.white).controlSize(.large).padding(.bottom, 40)
            } else {
                Image(systemName: c.symbol)
                    .font(.system(size: 92, weight: .light)).foregroundStyle(.white.opacity(0.85))
                    .padding(.bottom, 40)
                    .id(c.id)
                    .transition(.opacity)
            }
            VStack(spacing: 0) {
                storyBars.padding(.top, 58).padding(.horizontal, 14)
                HStack {
                    HStack(spacing: 0) {
                        Text("Baget").foregroundStyle(.white)
                        Text(".").foregroundStyle(Theme.cyan)
                    }
                    .font(.system(size: 20, weight: .heavy)).tracking(-0.5)
                    Spacer()
                    if c.id != WelcomeCover.loading.id { Text(c.categoryName)
                        .font(.caption.weight(.semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(Theme.bg.opacity(0.55), in: Capsule()) }
                }
                .padding(.horizontal, 18).padding(.top, 12)
                Spacer()
                if c.id != WelcomeCover.loading.id { caption(c).padding(14) }
            }
        }
        .clipped()
        .animation(reduceMotion || Self.still ? nil : .easeInOut(duration: 0.45), value: index)
    }

    private var storyBars: some View {
        HStack(spacing: 4) {
            ForEach(covers.indices, id: \.self) { i in
                GeometryReader { g in
                    Capsule().fill(.white.opacity(0.28))
                        .overlay(alignment: .leading) {
                            Capsule().fill(.white)
                                .frame(width: g.size.width * (i < index ? 1 : i == index ? progress : 0))
                        }
                }
                .frame(height: 3)
            }
        }
        .accessibilityHidden(true)
    }

    private func caption(_ c: WelcomeCover) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(c.foundFor).font(.caption.weight(.semibold)).foregroundStyle(Theme.cyan)
            Text(c.title).font(.headline).foregroundStyle(Theme.ink).lineLimit(2)
            Text(c.note).font(.caption).foregroundStyle(Theme.muted).lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            if let store = c.store {
                Text("Found on \(store)").font(.caption2).foregroundStyle(Theme.muted.opacity(0.8)).padding(.top, 1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Theme.bg.opacity(0.92), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: Bottom

    private var bottom: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Things you'll love. Including ones you didn't know to look for.")
                .font(.system(size: 28, weight: .bold)).tracking(-0.5).foregroundStyle(.white)
                .fixedSize(horizontal: false, vertical: true)
            Text("Your AI personal shopper.")
                .font(.subheadline).foregroundStyle(Theme.muted).padding(.top, 8)
            actions.padding(.top, 20)
        }
    }

    private var actions: some View {
        VStack(spacing: 12) {
            if working {
                ProgressView().tint(Theme.cyan).frame(height: 52).frame(maxWidth: .infinity)
            } else {
                SignInWithAppleButton(.continue) { req in
                    nonce = Backend.makeNonce()
                    req.requestedScopes = [.fullName]
                    req.nonce = Backend.sha256(nonce)
                } onCompletion: { result in
                    Task { await handle(result) }
                }
                .signInWithAppleButtonStyle(.white)
                .frame(height: 52)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            if let error { Text(error).font(.footnote).foregroundStyle(Theme.hot).multilineTextAlignment(.center) }
            Text(Self.legal)
                .font(.caption2).foregroundStyle(Theme.muted).tint(Theme.accent)
                .multilineTextAlignment(.center)
            Button { showEmail = true } label: {
                (Text("Have an email account? ").foregroundStyle(Theme.muted) + Text("Sign in").foregroundStyle(Theme.cyan).bold())
                    .font(.footnote)
                    .frame(maxWidth: .infinity).frame(minHeight: 36)
            }
            .accessibilityLabel(Text("Have an email account? Sign in"))
        }
    }

    // MARK: Covers

    private func next() {
        guard covers.count > 1 else { restartBar(); return }
        index = (index + 1) % covers.count
    }

    private func restartBar() {
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) { progress = 0 }
        if reduceMotion { progress = 1; return }
        withAnimation(.linear(duration: Self.dwell)) { progress = 1 }
    }

    /// Recent finds from Baget's public cover feed, with their photos. Only finds whose photo loads are shown, and only
    /// real finds: the built-in category covers (an icon, no photo) appear only offline on a phone that has never
    /// loaded any. The last set is kept on the phone, so the next launch opens on real photos straight away.
    private func loadLiveCovers() async {
        guard !AppStore.testRun else { covers = WelcomeCover.builtIn; return }
        let feed: WelcomeCover.Feed? = await {
            guard let data = try? await Backend.shared.raw("GET", "/functions/v1/found",
                                                          query: [URLQueryItem(name: "kind", value: "cover"), URLQueryItem(name: "per", value: "8")],
                                                          authorized: false) else { return nil }
            return try? JSONDecoder().decode(WelcomeCover.Feed.self, from: data)
        }()
        var live: [WelcomeCover] = []
        var loaded: [URL: UIImage] = [:]
        if let feed {
            await withTaskGroup(of: (WelcomeCover, UIImage?).self) { group in
                for c in feed.finds.compactMap(WelcomeCover.init(live:)) {
                    group.addTask { (c, await Self.photo(c.image!)) }
                }
                for await (c, photo) in group { if let photo { live.append(c); loaded[c.image!] = photo } }
            }
            let order = feed.finds.map(\.id)
            live.sort { (order.firstIndex(of: $0.id) ?? 0) < (order.firstIndex(of: $1.id) ?? 0) }
        }
        guard !live.isEmpty else {
            // Nothing loaded: keep what's showing if it's real (cached), otherwise the built-in covers.
            if covers.first?.isLive != true { covers = WelcomeCover.builtIn; index = 0 }
            return
        }
        let wasLive = covers.first?.isLive == true
        photos.merge(loaded) { _, new in new }
        covers = live
        if !wasLive { index = 0 } else { index = index % live.count }
        WelcomeCoverCache.save(live, loaded)
    }

    /// The covers from last time, if any, so the screen opens on real photos while fresh ones load.
    private func showCached() {
        guard !AppStore.testRun, covers.first?.isLive != true, let (cached, images) = WelcomeCoverCache.load(), !cached.isEmpty else { return }
        photos = images
        covers = cached
        index = 0
    }

    /// A cover photo as the store shows it, downsized for the screen.
    nonisolated private static func photo(_ url: URL) async -> UIImage? {
        var req = URLRequest(url: url, timeoutInterval: 12)
        req.setValue("image/jpeg,image/png,image/webp,image/*;q=0.8", forHTTPHeaderField: "Accept")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? false,
              let src = CGImageSourceCreateWithData(data as CFData, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                                   kCGImageSourceThumbnailMaxPixelSize: 1200,
                                                                   kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary)
        else { return nil }
        return UIImage(cgImage: cg)
    }

    /// The AI notice, then "By continuing, you agree to the Terms of Use and Privacy Policy", both as links.
    private static let legal: AttributedString = {
        // AI notice first: what goes to an outside AI, before anything is shared (App Store guideline 5.1.2(i)).
        let notice = AttributedString(String(localized: "Your scouts run on AI from Anthropic and Google. They get what you share with your scouts, never your email.") + " ")
        let md = String(localized: "By continuing, you agree to the [Terms of Use](\(AppStore.termsURL.absoluteString)) and [Privacy Policy](\(AppStore.privacyURL.absoluteString)).")
        return notice + ((try? AttributedString(markdown: md)) ?? AttributedString(String(localized: "By continuing, you agree to the Terms of Use and Privacy Policy.")))
    }()

    @MainActor private func handle(_ result: Result<ASAuthorization, Error>) async {
        error = nil
        switch result {
        case .failure(let e):
            if (e as? ASAuthorizationError)?.code != .canceled { error = String(localized: "Sign in with Apple didn't finish. Try again.") }
        case .success(let auth):
            guard let cred = auth.credential as? ASAuthorizationAppleIDCredential,
                  let tokenData = cred.identityToken, let token = String(data: tokenData, encoding: .utf8) else {
                error = String(localized: "Apple didn't send a sign-in token. Try again.")
                return
            }
            working = true
            defer { working = false }
            do {
                try await Backend.shared.signInWithApple(idToken: token, nonce: nonce)
                let name = [cred.fullName?.givenName, cred.fullName?.familyName].compactMap { $0 }.joined(separator: " ")
                await store.didSignIn(fullName: name.isEmpty ? nil : name)
            } catch {
                self.error = (error as? LocalizedError)?.errorDescription ?? String(localized: "Couldn't sign in. Try again.")
            }
        }
    }
}

/// Sign in or create an account with an email address and password.
struct EmailSignInView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var creating = false
    @State private var name = ""
    @State private var email = ""
    @State private var password = ""
    @State private var showPassword = false
    @State private var working = false
    @State private var error: String?
    @State private var nonce = Backend.makeNonce()
    @FocusState private var focus: Field?

    private enum Field { case email, password }

    private var valid: Bool {
        email.contains("@") && email.contains(".") && password.count >= (creating ? 8 : 1)
    }

    /// For accounts made with an email and password before Dec 16. New accounts start with Apple or Google: email
    /// sign-ups couldn't prove the address was theirs.
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                Text("Welcome back.")
                    .font(.system(size: 30, weight: .bold)).tracking(-0.5).foregroundStyle(.white)
                    .padding(.top, 32)
                Text("Sign in to the account you made with your email. Your scouts and finds are right where you left them.")
                    .font(.subheadline).foregroundStyle(Theme.muted).padding(.top, 6)
                    .fixedSize(horizontal: false, vertical: true)

                label("Email")
                field(icon: "envelope", focused: focus == .email) {
                    TextField("", text: $email, prompt: Text("you@example.com").foregroundStyle(Theme.muted.opacity(0.7)))
                        .textContentType(.emailAddress).keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .focused($focus, equals: .email).submitLabel(.next)
                        .onSubmit { focus = .password }
                        .accessibilityLabel(Text("Email")).accessibilityIdentifier("Email")
                }

                label("Password")
                field(icon: "lock", focused: focus == .password) {
                    Group {
                        if showPassword {
                            TextField("", text: $password, prompt: Text("Your password").foregroundStyle(Theme.muted.opacity(0.7)))
                                .textInputAutocapitalization(.never).autocorrectionDisabled()
                        } else {
                            SecureField("", text: $password, prompt: Text("Your password").foregroundStyle(Theme.muted.opacity(0.7)))
                        }
                    }
                    .textContentType(.password)
                    .focused($focus, equals: .password).submitLabel(.go)
                    .onSubmit { if valid { Task { await submit() } } }
                    .accessibilityLabel(Text("Password"))
                    Button { showPassword.toggle() } label: {
                        Image(systemName: showPassword ? "eye.slash" : "eye").foregroundStyle(Theme.muted)
                    }
                    .accessibilityLabel(showPassword ? Text("Hide password") : Text("Show password"))
                }

                if let error {
                    Text(error).font(.footnote).foregroundStyle(Theme.hot).padding(.top, 10)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Button { Task { await submit() } } label: {
                    ZStack {
                        if working { ProgressView().tint(Color(red: 0.02, green: 0.13, blue: 0.16)) }
                        else { Text("Sign in").font(.headline) }
                    }
                    .frame(maxWidth: .infinity).frame(height: 52)
                    .foregroundStyle(valid ? Color(red: 0.02, green: 0.13, blue: 0.16) : Theme.muted)
                    .background(valid ? Theme.cyan : Theme.cyan.opacity(0.18), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .disabled(!valid || working)
                .padding(.top, 22)

                HStack(spacing: 10) {
                    Rectangle().fill(Theme.muted.opacity(0.3)).frame(height: 0.5)
                    Text("New to Baget?").font(.caption).foregroundStyle(Theme.muted).fixedSize()
                    Rectangle().fill(Theme.muted.opacity(0.3)).frame(height: 0.5)
                }
                .padding(.top, 30)

                SignInWithAppleButton(.signUp) { req in
                    nonce = Backend.makeNonce()
                    req.requestedScopes = [.fullName]
                    req.nonce = Backend.sha256(nonce)
                } onCompletion: { result in
                    Task { await apple(result) }
                }
                .signInWithAppleButtonStyle(.white)
                .frame(height: 50)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .padding(.top, 16)
            }
            .padding(.horizontal, 24).padding(.bottom, 32)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        .background(Theme.bg.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .onAppear { focus = .email }
    }

    private var header: some View {
        ZStack {
            HStack(spacing: 8) {
                Image("BagetMark").resizable().frame(width: 28, height: 28)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                HStack(spacing: 0) {
                    Text("Baget").foregroundStyle(.white)
                    Text(".").foregroundStyle(Theme.cyan)
                }
                .font(.system(size: 20, weight: .heavy)).tracking(-0.5)
            }
            .accessibilityElement(children: .ignore).accessibilityLabel(Text("Baget"))
            HStack {
                CloseButton { dismiss() }
                Spacer()
            }
        }
        .padding(.top, 16)
    }

    private func label(_ text: LocalizedStringKey) -> some View {
        Text(text).font(.footnote.weight(.medium)).foregroundStyle(Theme.muted).padding(.top, 18).padding(.bottom, 6)
            .accessibilityHidden(true)
    }

    private func field<Content: View>(icon: String, focused: Bool, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).foregroundStyle(focused ? Theme.cyan : Theme.muted).frame(width: 20)
                .accessibilityHidden(true)
            content()
        }
        .font(.body).foregroundStyle(.white)
        .padding(.horizontal, 14).frame(height: 52)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(focused ? Theme.cyan : Color.white.opacity(0.12), lineWidth: focused ? 1.5 : 0.5))
    }

    /// New here: create the account with Apple from this screen too.
    @MainActor private func apple(_ result: Result<ASAuthorization, Error>) async {
        guard case .success(let auth) = result,
              let cred = auth.credential as? ASAuthorizationAppleIDCredential,
              let tokenData = cred.identityToken, let token = String(data: tokenData, encoding: .utf8) else {
            if case .failure(let e) = result, (e as? ASAuthorizationError)?.code == .canceled { return }
            error = String(localized: "Couldn't sign in with Apple. Try again.")
            return
        }
        working = true
        defer { working = false }
        do {
            try await Backend.shared.signInWithApple(idToken: token, nonce: nonce)
            let full = [cred.fullName?.givenName, cred.fullName?.familyName].compactMap { $0 }.joined(separator: " ")
            dismiss()
            await store.didSignIn(fullName: full.isEmpty ? nil : full)
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? String(localized: "Couldn't sign in with Apple. Try again.")
        }
    }

    @MainActor private func submit() async {
        error = nil
        working = true
        defer { working = false }
        let address = email.trimmingCharacters(in: .whitespaces).lowercased()
        let fullName = name.trimmingCharacters(in: .whitespaces)
        do {
            if creating {
                try await Backend.shared.signUpWithEmail(email: address, password: password, name: fullName)
            } else {
                try await Backend.shared.signInWithEmail(email: address, password: password)
            }
            dismiss()
            await store.didSignIn(fullName: creating && !fullName.isEmpty ? fullName : nil)
        } catch {
            let m = (error as? LocalizedError)?.errorDescription ?? String(localized: "Couldn't sign in. Try again.")
            if m.localizedCaseInsensitiveContains("invalid login") {
                self.error = String(localized: "That email and password don't match. Check them, or switch to Create account.")
            } else if m.localizedCaseInsensitiveContains("already registered") {
                self.error = String(localized: "There's already an account with that email. Switch to Sign in.")
            } else {
                self.error = m
            }
        }
    }
}

/// Talk to an agent. It learns from the conversation, searches the web, and can flag finds or line up checkout.
/// "Ask about this" when there's no scout left to ask.
struct NoScoutView: View {
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "person.crop.circle.badge.questionmark").font(.system(size: 40)).foregroundStyle(Theme.muted)
            Text("Set up a scout to ask about this").font(.headline).foregroundStyle(Theme.ink)
            Text("The scout that found it is gone. Add a scout and you can ask it anything about your finds.")
                .font(.subheadline).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
            Button("Set up a scout") { dismiss(); router.sheet = .deploy }.buttonStyle(PrimaryButton())
        }
        .padding(28)
    }
}

struct ChatView: View {
    @Environment(AppStore.self) private var store
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss
    let agentID: String
    /// Set when opened from "Ask about this" on a find: the chat is about that item.
    var aboutFindID: String? = nil
    @State private var draft = ""
    @State private var sentContext = false

    private var aboutItem: Item? {
        guard let id = aboutFindID, let f = store.state.finds.first(where: { $0.id == id }) else { return nil }
        return Catalog.item(f.itemID)
    }

    var body: some View {
        let a = store.agent(agentID)
        let turns = store.state.chats[agentID] ?? []
        let busy = store.chatBusy == agentID
        NavigationStack {
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            if let item = aboutItem {
                                HStack(spacing: 10) {
                                    ProductThumb(item: item, size: 48)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("Asking about").font(.caption2.weight(.bold)).foregroundStyle(Theme.muted)
                                        Text(item.title).font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(2)
                                    }
                                }
                                .padding(10)
                                .background(Theme.glass, in: RoundedRectangle(cornerRadius: 14))
                            }
                            bubble(text: aboutItem != nil ? String(localized: "What do you want to know about it?") : greeting(a), mine: false)
                            ForEach(turns) { t in
                                bubble(text: t.text, mine: t.role == "user")
                                ForEach(Array(t.actions.enumerated()), id: \.offset) { _, act in actionChip(act) }
                            }
                            if busy {
                                HStack(spacing: 8) { ProgressView().tint(Theme.cyan); Text("Thinking…").foregroundStyle(Theme.muted) }
                                    .font(.subheadline).id("busy")
                            }
                            Color.clear.frame(height: 1).id("end")
                        }
                        .padding(16)
                    }
                    .onChange(of: turns.count) { _, _ in withAnimation { proxy.scrollTo("end") } }
                    .onChange(of: busy) { _, _ in withAnimation { proxy.scrollTo("end") } }
                }
                if turns.isEmpty || (aboutItem != nil && !sentContext) {
                    ScrollView(.horizontal) {
                        HStack {
                            ForEach(aboutItem != nil ? [String(localized: "Is this a good price?"), String(localized: "Find it cheaper"), String(localized: "Will it restock in my size?"), String(localized: "Show me similar")]
                                                     : [String(localized: "Find me something new"), String(localized: "What have you learned about me?"), String(localized: "Anything worth buying this week?")], id: \.self) { s in
                                Button { send(s) } label: { Pill(text: s) }.buttonStyle(.plain)
                            }
                        }.padding(.horizontal, 16)
                    }.scrollIndicators(.hidden).padding(.bottom, 8)
                }
                HStack(spacing: 8) {
                    TextField("Tell me what you're into, or ask me to find something", text: $draft, axis: .vertical)
                        .lineLimit(1...4)
                        .padding(10).background(Theme.bg.opacity(0.6), in: RoundedRectangle(cornerRadius: 14))
                        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.line))
                    Button { send(draft) } label: { Image(systemName: "arrow.up").font(.headline) }
                        .buttonStyle(PrimaryButton()).frame(width: 54)
                        .disabled(busy || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityLabel("Send")
                }
                .padding(12)
                .background(.ultraThinMaterial)
            }
            .background(LitBackground())
            .navigationTitle(a?.name ?? String(localized: "Scout"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done", systemImage: "checkmark") { dismiss() }.labelStyle(DuoBarLabel()) } }
        }
    }

    private func greeting(_ a: Agent?) -> String {
        guard let a else { return String(localized: "Hi.") }
        if Sizes.required(a) && !Sizes.has(a) {
            return String(localized: "Hey, I'm \(a.name). First thing: what size are you? I only hunt \(a.mission.category == .sneakers ? "pairs" : "pieces") that are in stock in your size.")
        }
        return String(localized: "Hey, I'm \(a.name). Tell me what you've been into lately, what you can't stand, or what you're hunting for, and I'll remember it.")
    }

    private func send(_ text: String) {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, store.chatBusy == nil else { return }
        draft = ""
        if let item = aboutItem, !sentContext {
            // The first question carries the item, so the agent knows exactly what we're talking about.
            let price = item.priceKnown && item.price > 0 ? Fmt.money(item.price) : "price not listed"
            t = String(localized: "About the \(item.title) (\(price) at \(item.source)): \(t)")   // no raw store link in the bubble
            sentContext = true
            Analytics.track(.askAbout, ["category": item.category.rawValue])
        }
        let message = t
        Task { await store.sendChat(agentID: agentID, text: message) }
    }

    private func bubble(text: String, mine: Bool) -> some View {
        HStack {
            if mine { Spacer(minLength: 40) }
            Text(text)
                .font(.subheadline)
                .foregroundStyle(mine ? Theme.accentInk : Theme.ink)
                .padding(.horizontal, 13).padding(.vertical, 10)
                .background {
                    if mine { RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.gradient) }
                    else { RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.glass.opacity(1.6)) }
                }
                .textSelection(.enabled)
            if !mine { Spacer(minLength: 40) }
        }
    }

    @ViewBuilder private func actionChip(_ act: ChatAction) -> some View {
        switch act.type {
        case "profile_updated":
            Label("Updated your profile", systemImage: "person.crop.circle.badge.checkmark")
                .font(.caption).foregroundStyle(Theme.muted)
        case "find":
            Label("Flagged \(act.title ?? "a find") in your Finds", systemImage: "sparkles")
                .font(.caption).foregroundStyle(Theme.green)
        case "checkout":
            if let fid = act.findID {
                Button { router.sheet = .checkout(fid) } label: { Label("Review \(act.title ?? "checkout")", systemImage: "cart") }
                    .buttonStyle(GhostButton()).frame(maxWidth: 280)
            }
        default:
            EmptyView()
        }
    }
}

/// Handle, name, sign out and account deletion.
struct AccountSection: View {
    @Environment(AppStore.self) private var store
    @Environment(Router.self) private var router
    @State private var handle = ""
    @State private var handleError: String?
    @State private var handleSave: SaveState = .idle
    @FocusState private var handleFocused: Bool
    @State private var confirmDelete = false
    @State private var confirmSignOut = false
    @State private var deleting = false

    var body: some View {
        if store.isCloud {
            // The username has its own section above, so it isn't repeated here.
            Section {
                Button("Sign out") { confirmSignOut = true }
                Button(deleting ? String(localized: "Deleting…") : String(localized: "Delete my account"), role: .destructive) { confirmDelete = true }
                    .disabled(deleting)
            } header: { Text("Account") } footer: {
                Text("Deleting your account permanently removes your scouts, finds, purchases, photos and friends.")
            }
            .onAppear { handle = store.state.profile?.handle ?? "" }
            .confirmationDialog("Sign out of Baget?", isPresented: $confirmSignOut, titleVisibility: .visible) {
                // Close Settings first, so the sign-in screen shows straight away instead of waiting behind it.
                Button("Sign out", role: .destructive) { router.sheet = nil; Task { await store.signOut() } }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Your scouts keep hunting and everything stays in your account. Sign back in any time to pick up where you left off.")
            }
            .confirmationDialog("Delete your Baget account?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete everything", role: .destructive) {
                    deleting = true
                    Task { @MainActor in
                        do { try await store.deleteAccount(); router.sheet = nil } catch {
                            router.say((error as? LocalizedError)?.errorDescription ?? String(localized: "Couldn't delete your account. Try again."))
                        }
                        deleting = false
                    }
                }
            } message: { Text("Everything goes for good: your scouts, finds, photos, friends and messages. This can't be undone. Deleting doesn't cancel Baget Pro: cancel it in Settings → Apple Account → Subscriptions.") }
        } else if Backend.shared.isConfigured {
            Section {
                Button("Sign in to start hunting for real") { router.sheet = nil; store.resetToWelcome() }
            } header: { Text("Account") } footer: {
                Text("You're looking at sample data. Signing in lets your scouts search the real web, sync across your devices and connect with friends.")
            }
        }
    }

    private func saveHandle() {
        guard handle != store.state.profile?.handle, !handle.isEmpty else { return }
        handleFocused = false
        withAnimation { handleSave = .saving }
        Task { @MainActor in
            handleError = await store.updateHandle(handle)
            if handleError == nil {
                handle = store.state.profile?.handle ?? handle
                withAnimation { handleSave = .saved }
                try? await Task.sleep(for: .seconds(2.5))
                withAnimation { if handleSave == .saved { handleSave = .idle } }
            } else {
                withAnimation { handleSave = .idle }
            }
        }
    }
}

/// One cover on the welcome screen: a recent find from the public cover feed (product facts only, never who found
/// it), or a built-in category cover that says what scouts hunt (used offline and to keep the mix broad).
struct WelcomeCover: Identifiable, Equatable, Codable {
    let id: String
    let category: String
    let title: String
    let note: String
    let store: String?
    let image: URL?

    struct Feed: Decodable { let finds: [Live] }
    struct Live: Decodable {
        let id: String
        let title: String
        let category: String
        let store: String?
        let image: String?
        let note: String?
    }

    init(id: String, category: String, title: String, note: String, store: String? = nil, image: URL? = nil) {
        self.id = id; self.category = category; self.title = title; self.note = note; self.store = store; self.image = image
    }

    init?(live f: Live) {
        guard let s = f.image, s.hasPrefix("https://"), let url = URL(string: s),
              let note = f.note?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty,
              Self.names[f.category] != nil else { return nil }
        let letters = f.title.filter(\.isLetter)
        let title = letters.count > 3 && letters == letters.uppercased() ? f.title.capitalized : f.title
        var host = f.store
        if let h = host, h.hasPrefix("www.") { host = String(h.dropFirst(4)) }
        self.init(id: f.id, category: f.category, title: title, note: note, store: host, image: url)
    }

    var isLive: Bool { image != nil }

    var categoryName: String { Self.names[category] ?? String(localized: "Finds") }

    var foundFor: String {
        if isLive {
            switch category {
            case "fragrance": return String(localized: "Found for a fragrance lover")
            case "watches": return String(localized: "Found for a watch collector")
            case "apparel": return String(localized: "Found for someone with great style")
            case "furniture": return String(localized: "Found for a home with character")
            case "collectibles": return String(localized: "Found for a collector")
            case "accessories": return String(localized: "Found for someone who loves the details")
            case "cars": return String(localized: "Found for a car enthusiast")
            case "sneakers": return String(localized: "Found for a sneaker fan")
            default: return String(localized: "Found by a Baget scout")
            }
        }
        switch category {
        case "collectibles": return String(localized: "Scouts hunt for record collectors")
        case "furniture": return String(localized: "Scouts hunt for your space")
        case "fragrance": return String(localized: "Scouts hunt for fragrance lovers")
        case "watches": return String(localized: "Scouts hunt for watch collectors")
        case "cars": return String(localized: "Scouts hunt for car enthusiasts")
        case "apparel": return String(localized: "Scouts hunt for your style")
        default: return String(localized: "Scouts hunt for the people you love")
        }
    }

    var symbol: String {
        switch category {
        case "collectibles": return "opticaldisc"
        case "furniture": return "chair.lounge"
        case "fragrance": return "drop"
        case "watches": return "watch.analog"
        case "cars": return "car.side"
        case "apparel": return "tshirt"
        case "accessories": return "eyeglasses"
        case "sneakers": return "shoe"
        default: return "gift"
        }
    }

    var tint: Color {
        switch category {
        case "collectibles": return Color(red: 0.24, green: 0.20, blue: 0.31)
        case "furniture": return Color(red: 0.36, green: 0.23, blue: 0.16)
        case "fragrance": return Color(red: 0.42, green: 0.35, blue: 0.24)
        case "watches": return Color(red: 0.17, green: 0.21, blue: 0.31)
        case "cars": return Color(red: 0.20, green: 0.24, blue: 0.27)
        case "apparel": return Color(red: 0.25, green: 0.28, blue: 0.22)
        case "accessories": return Color(red: 0.30, green: 0.24, blue: 0.28)
        case "sneakers": return Color(red: 0.23, green: 0.29, blue: 0.23)
        default: return Color(red: 0.29, green: 0.18, blue: 0.27)
        }
    }

    private static let names: [String: String] = [
        "fragrance": String(localized: "Fragrance"), "watches": String(localized: "Watches"),
        "apparel": String(localized: "Style"), "furniture": String(localized: "Home"),
        "collectibles": String(localized: "Collectibles"), "accessories": String(localized: "Accessories"),
        "cars": String(localized: "Cars"), "sneakers": String(localized: "Sneakers"), "gifts": String(localized: "Gifts"),
    ]

    /// Shown for a moment on a first launch, until the finds arrive.
    static let loading = WelcomeCover(id: "loading", category: "gifts", title: "", note: "")

    /// Shown only offline on a phone that has never loaded the finds.
    static let builtIn: [WelcomeCover] = [
        WelcomeCover(id: "b-vinyl", category: "collectibles", title: String(localized: "First pressings and rare records"),
                     note: String(localized: "From record shops, Discogs and eBay, matched to what you play.")),
        WelcomeCover(id: "b-home", category: "furniture", title: String(localized: "Mid-century chairs, lamps and one-offs"),
                     note: String(localized: "From vintage dealers and resale sites, picked for your space.")),
        WelcomeCover(id: "b-scent", category: "fragrance", title: String(localized: "Niche scents from small houses"),
                     note: String(localized: "Matched to the notes you love, not what everyone else wears.")),
        WelcomeCover(id: "b-watch", category: "watches", title: String(localized: "Field watches, divers and vintage pieces"),
                     note: String(localized: "The sizes and dials you like, new and pre-owned.")),
        WelcomeCover(id: "b-gift", category: "gifts", title: String(localized: "Gifts that fit who they are"),
                     note: String(localized: "Tell your scouts about them, and they bring ideas you wouldn't have found.")),
    ]
}

/// The last welcome covers and their photos, kept in Caches so the next launch opens on real finds.
enum WelcomeCoverCache {
    private static var dir: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("welcome-covers", isDirectory: true)
    }

    static func save(_ covers: [WelcomeCover], _ images: [URL: UIImage]) {
        let fm = FileManager.default
        try? fm.removeItem(at: dir)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        var kept: [WelcomeCover] = []
        for (i, c) in covers.enumerated() {
            guard let url = c.image, let jpg = images[url]?.jpegData(compressionQuality: 0.82) else { continue }
            if (try? jpg.write(to: dir.appendingPathComponent("\(i).jpg"))) != nil { kept.append(c) }
        }
        if let data = try? JSONEncoder().encode(kept) { try? data.write(to: dir.appendingPathComponent("covers.json")) }
    }

    static func load() -> ([WelcomeCover], [URL: UIImage])? {
        guard let data = try? Data(contentsOf: dir.appendingPathComponent("covers.json")),
              let covers = try? JSONDecoder().decode([WelcomeCover].self, from: data) else { return nil }
        var images: [URL: UIImage] = [:]
        var kept: [WelcomeCover] = []
        for (i, c) in covers.enumerated() {
            guard let url = c.image, let img = UIImage(contentsOfFile: dir.appendingPathComponent("\(i).jpg").path) else { continue }
            images[url] = img; kept.append(c)
        }
        return kept.isEmpty ? nil : (kept, images)
    }
}
