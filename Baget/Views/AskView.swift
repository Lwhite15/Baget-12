import SwiftUI
import UIKit

// "Should I get this?": ask friends about a find. Friends on Baget vote in the app; anyone else taps a link and votes in
// their browser (shopbaget.com/v/), no account. Links last 7 days.

// MARK: - Data

/// Something you asked about, with the votes so far (server: my_asks).
struct Ask: Identifiable, Equatable {
    struct Vote: Identifiable, Equatable { let id: String; let yes: Bool; var why: String; let name: String }
    let id: String
    let code: String
    let item: Item
    var open: Bool
    var yes: Int
    var total: Int
    var votes: [Vote]

    static func == (a: Ask, b: Ask) -> Bool { a.id == b.id && a.open == b.open && a.yes == b.yes && a.total == b.total && a.votes == b.votes }

    var headline: String {
        if total == 0 { return open ? String(localized: "No votes yet") : String(localized: "Nobody voted") }
        if total == 1 { return yes == 1 ? String(localized: "First vote: get it") : String(localized: "First vote: pass") }
        return String(localized: "\(yes) of \(total) say get it")
    }
}

/// A friend asking you (server: asks_for_me).
struct IncomingAsk: Identifiable {
    let id: String
    let friendID: String
    let name: String
    let item: Item
    /// What you just answered; the card stays up so you can add why.
    var answer: Bool?
}

/// Something you and a friend would both love (server: love_together).
struct LoveTogether { let friendID: String; let name: String; let item: Item }

private struct AskRow: Decodable {
    struct Vote: Decodable { let id: String; let yes: Bool; let why: String; let name: String }
    let id: String; let code: String; let listing: ListingRow; let open: Bool; let yes: Int; let total: Int; let votes: [Vote]
}
private struct IncomingAskRow: Decodable { let id: String; let friendId: String; let name: String; let listing: ListingRow }
private struct LoveRow: Decodable { let friendId: String; let name: String; let listing: ListingRow }
private struct NewAsk: Decodable { let id: String; let code: String; let sent: Int }

extension AppStore {
    static func voteLink(_ code: String) -> String { "https://shopbaget.com/v/?c=\(code)" }

    /// The text that goes with a vote link.
    static func askText(_ item: Item, code: String) -> String {
        let price = item.priceKnown && item.price > 0 ? ", \(item.priceLabel)" : ""
        return String(localized: "Should I get this? Be honest.") + " \(item.title.prefix(80))\(price) \(voteLink(code))"
    }

    /// Friends asking you. Loaded with everything else, so the tab's badge is right.
    func loadIncomingAsks() async {
        guard isCloud, let rows: [IncomingAskRow] = try? await api.rpc("asks_for_me"), isCloud else { return }
        // The ones you've just answered stay until you leave the tab.
        let answered = incomingAsks.filter { $0.answer != nil }
        incomingAsks = answered + rows.filter { r in !answered.contains { $0.id == r.id } }
            .map { IncomingAsk(id: $0.id, friendID: $0.friendId, name: $0.name, item: $0.listing.item) }
    }

    func loadMyAsks() async {
        guard isCloud, let rows: [AskRow] = try? await api.rpc("my_asks"), isCloud else { return }
        let fresh = rows.map { r in
            Ask(id: r.id, code: r.code, item: r.listing.item, open: r.open, yes: r.yes, total: r.total,
                votes: r.votes.map { .init(id: $0.id, yes: $0.yes, why: $0.why, name: $0.name) })
        }
        if fresh != myAsks { myAsks = fresh }
    }

    func loadLoveTogether() async {
        guard isCloud else { return }
        let row = (try? await api.rpc("love_together", as: LoveRow?.self)) ?? nil
        guard isCloud else { return }
        loveTogether = row.map { LoveTogether(friendID: $0.friendId, name: $0.name, item: $0.listing.item) }
    }

    /// Makes (or finds) the ask for an item, sending it to these friends in the app. Returns its link code.
    func ask(_ item: Item, to friends: [String] = []) async throws -> String {
        let r: NewAsk = try await api.rpc("create_ask", ["p_listing": item.id, "p_to": friends])
        Analytics.track(.itemShared, ["via": friends.isEmpty ? "ask_link" : "ask_friend"])
        await loadMyAsks()
        return r.code
    }

    func answer(_ ask: IncomingAsk, yes: Bool, why: String = "") {
        if let i = incomingAsks.firstIndex(where: { $0.id == ask.id }) { incomingAsks[i].answer = yes }
        guard isCloud else { return }
        push { api in try await api.rpcVoid("vote_ask", ["p_ask": ask.id, "p_yes": yes, "p_why": why]) }
    }

    func removeComment(_ vote: Ask.Vote, on ask: Ask) {
        if let i = myAsks.firstIndex(where: { $0.id == ask.id }), let j = myAsks[i].votes.firstIndex(where: { $0.id == vote.id }) { myAsks[i].votes[j].why = "" }
        guard isCloud else { return }
        push { api in try await api.rpcVoid("clear_vote_comment", ["p_vote": vote.id]) }
    }

    func deleteAsk(_ ask: Ask) {
        myAsks.removeAll { $0.id == ask.id }
        guard isCloud else { return }
        push { api in try await api.rpcVoid("close_ask", ["p_ask": ask.id]) }
    }

    /// Finds worth asking about: liked first, then the best new ones. Nothing you're already asking about.
    func findsToAsk() -> [Item] {
        let asked = Set(myAsks.filter(\.open).map(\.item.id))
        var seen = Set<String>()
        return state.finds.filter { $0.status == .liked || $0.status == .open }
            .sorted { ($0.status == .liked ? 1 : 0, $0.score) > ($1.status == .liked ? 1 : 0, $1.score) }
            .compactMap { Catalog.item($0.itemID) }
            .filter { $0.isProduct && $0.imageURL != nil && !asked.contains($0.id) && seen.insert($0.id).inserted }
    }

    /// The sample tour's asks, so the tab shows what it does before you sign in.
    func seedSampleAsks() {
        guard !isCloud, myAsks.isEmpty, incomingAsks.isEmpty else { return }
        let items = Catalog.items.filter { $0.isProduct && $0.priceKnown }
        guard items.count > 6, let f = state.friends.first(where: { !$0.isPending }) else { return }
        let first = f.name.split(separator: " ").first.map(String.init) ?? f.name
        incomingAsks = [IncomingAsk(id: "sample-in", friendID: f.id, name: first, item: items[4])]
        myAsks = [Ask(id: "sample-out", code: "", item: items[1], open: true, yes: 3, total: 4,
                      votes: [.init(id: "v1", yes: true, why: String(localized: "Looks like it costs way more."), name: first)])]
        loveTogether = LoveTogether(friendID: f.id, name: first, item: items[6])
    }
}

// MARK: - Shared pieces

/// Baget's blue, for the moments that are about friends.
enum FriendsBlue { static let fill = Color(red: 0.17, green: 0.235, blue: 0.96); static let deep = Color(red: 0.11, green: 0.165, blue: 0.77); static let ink = Color(red: 0.06, green: 0.10, blue: 0.42) }

/// iOS's share sheet, for a link that's made when you tap.
struct ActivitySheet: UIViewControllerRepresentable {
    let text: String
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: [text], applicationActivities: nil) }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}
struct SharedText: Identifiable { let text: String; var id: String { text } }

private struct WideButton: ButtonStyle {
    var fill: Color = Theme.fill
    var ink: Color = Theme.accentInk
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.body.weight(.bold)).foregroundStyle(ink)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(fill.opacity(configuration.isPressed ? 0.8 : 1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

// MARK: - "Should I get this?" sheet

struct AskFriendView: View {
    @Environment(AppStore.self) private var store
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss
    let itemID: String
    @State private var sharing: SharedText?
    @State private var busy: String?
    @State private var sent: Set<String> = []

    var body: some View {
        ScrollView {
            if let item = Catalog.item(itemID) ?? store.myAsks.first(where: { $0.item.id == itemID })?.item {
                VStack(alignment: .leading, spacing: 18) {
                    HStack {
                        Text("Should I get this?").font(.heading(26)).foregroundStyle(Theme.ink)
                        Spacer(minLength: 8)
                        CloseButton { dismiss() }
                    }
                    bubble(item)
                    Text(store.state.settings.shareTasteWithFriends
                         ? "They vote in their browser. No app, no sign-up. They see your first name and the price, never your budget. After voting they can compare taste on a few of your finds."
                         : "They vote in their browser. No app, no sign-up. They see your first name and the price, never your budget.")
                        .font(.subheadline).foregroundStyle(Theme.ink.opacity(0.75)).fixedSize(horizontal: false, vertical: true)
                    people(item)
                    Button(busy == "share" ? "Making your link…" : "Text it to a friend") { make("share", item) { sharing = SharedText(text: AppStore.askText(item, code: $0)) } }
                        .buttonStyle(WideButton()).disabled(busy != nil)
                    if store.state.friends.contains(where: { !$0.isPending }) {
                        Button("Just send it, with a note") { router.sheet = .share(itemID: item.id, friendID: nil, suggestion: false) }
                            .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.cyan).buttonStyle(.plain)
                            .frame(maxWidth: .infinity, minHeight: 32)
                    }
                }
                .padding(20)
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .presentationDetents([.height(600), .large])
        .sheet(item: $sharing) { ActivitySheet(text: $0.text).presentationDetents([.medium, .large]) }
    }

    /// How it looks when they get it.
    private func bubble(_ item: Item) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ProductThumb(item: item, size: 128).frame(maxWidth: .infinity).padding(.vertical, 10).background(Theme.bg.opacity(0.35))
            VStack(alignment: .leading, spacing: 3) {
                Text("Should I get this? Be honest.").font(.callout.weight(.semibold)).foregroundStyle(.white)
                Text(verbatim: item.priceKnown && item.price > 0 ? "\(item.title), \(item.priceLabel)" : item.title).font(.footnote).foregroundStyle(.white.opacity(0.85)).lineLimit(2)
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
        }
        .frame(width: 280)
        .background(FriendsBlue.fill)
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 20, bottomLeadingRadius: 20, bottomTrailingRadius: 6, topTrailingRadius: 20, style: .continuous))
        .frame(maxWidth: .infinity, alignment: .trailing)
        .accessibilityElement(children: .combine)
    }

    private func people(_ item: Item) -> some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 14) {
                ForEach(store.state.friends.filter { !$0.isPending }) { f in
                    let first = f.name.split(separator: " ").first.map(String.init) ?? f.name
                    Button { make(f.id, item, to: [f.id]) { _ in sent.insert(f.id); router.say(String(localized: "Asked \(first)")) } } label: {
                        VStack(spacing: 6) {
                            FriendAvatar(friend: f, size: 56)
                                .overlay { if sent.contains(f.id) { Circle().fill(Theme.bg.opacity(0.7)).overlay(Image(systemName: "checkmark").font(.title3.weight(.bold)).foregroundStyle(Theme.green)) } }
                                .opacity(busy == f.id ? 0.5 : 1)
                            Text(first).font(.footnote).foregroundStyle(Theme.ink.opacity(0.85)).lineLimit(1)
                        }
                        .frame(width: 64)
                    }
                    .disabled(busy != nil || sent.contains(f.id))
                    .accessibilityLabel(sent.contains(f.id) ? String(localized: "Asked \(first)") : String(localized: "Ask \(first)"))
                }
                Button { make("copy", item) { UIPasteboard.general.string = AppStore.voteLink($0); router.say(String(localized: "Link copied")) } } label: {
                    VStack(spacing: 6) {
                        Image(systemName: "link").font(.title3).foregroundStyle(Theme.ink).frame(width: 56, height: 56)
                            .overlay(Circle().strokeBorder(Color.white.opacity(0.25), lineWidth: 1.5))
                        Text("Copy link").font(.footnote).foregroundStyle(Theme.ink.opacity(0.85))
                    }
                    .frame(width: 68)
                }
                .disabled(busy != nil)
            }
        }
        .scrollIndicators(.hidden).buttonStyle(.plain)
    }

    private func make(_ what: String, _ item: Item, to: [String] = [], then: @escaping (String) -> Void) {
        guard store.isCloud else { router.say(String(localized: "Sign in to ask a friend")); return }
        busy = what
        Task { @MainActor in
            defer { busy = nil }
            do { then(try await store.ask(item, to: to)) }
            catch { router.say((error as? LocalizedError)?.errorDescription ?? String(localized: "Couldn't make the link. Try again.")) }
        }
    }
}

// MARK: - Friends tab cards

/// A find with one big button: ask someone about it.
struct AskHero: View {
    @Environment(AppStore.self) private var store
    @Environment(Router.self) private var router
    @State private var picked: String?
    @State private var choosing = false

    var body: some View {
        let finds = store.findsToAsk()
        if let item = finds.first(where: { $0.id == picked }) ?? finds.first {
            VStack(alignment: .leading, spacing: 14) {
                VStack(spacing: 0) {
                    Plate(item: item, label: item.brand, height: 216)
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text(item.title).font(.heading(18)).foregroundStyle(Theme.ink).lineLimit(2)
                            Spacer(minLength: 0)
                            if item.priceKnown && item.price > 0 { Text(item.priceLabel).font(.callout.weight(.semibold)).foregroundStyle(Theme.cyan) }
                        }
                        Button("Ask: should I get this?") { router.sheet = .askFriend(itemID: item.id) }.buttonStyle(WideButton())
                    }
                    .padding(16)
                }
                .background(Theme.panel, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                if finds.count > 1 {
                    HStack(spacing: 10) {
                        ForEach(finds.filter { $0.id != item.id }.prefix(2)) { i in
                            Button { withAnimation(.snappy) { picked = i.id } } label: { ProductThumb(item: i, size: 62) }
                                .buttonStyle(.plain).accessibilityLabel("Ask about \(i.title) instead")
                        }
                        if finds.count > 3 {
                            Button("Pick another find") { choosing = true }
                                .font(.callout.weight(.semibold)).foregroundStyle(Theme.cyan).buttonStyle(.plain).padding(.horizontal, 6).frame(minHeight: 48)
                        }
                    }
                }
            }
            .sheet(isPresented: $choosing) {
                NavigationStack {
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 12)], spacing: 16) {
                            ForEach(finds.prefix(60)) { i in
                                Button { picked = i.id; choosing = false } label: {
                                    VStack(spacing: 6) {
                                        ProductThumb(item: i, size: 100)
                                        Text(i.title).font(.caption).foregroundStyle(Theme.ink).lineLimit(2, reservesSpace: true).multilineTextAlignment(.center)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(20)
                    }
                    .background(LitBackground())
                    .navigationTitle("Pick a find").navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { choosing = false } } }
                }
                .preferredColorScheme(.dark)
            }
        }
    }
}

/// "Nia is asking you": two buttons, then room to say why.
struct IncomingAskCard: View {
    @Environment(AppStore.self) private var store
    let ask: IncomingAsk
    @State private var why = ""
    @State private var said = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                ProductThumb(item: ask.item, size: 104)
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(ask.name) is asking you").font(.subheadline).foregroundStyle(.white.opacity(0.88))
                    Text("Should I get this?").font(.heading(22)).foregroundStyle(.white)
                    Text(verbatim: ask.item.priceKnown && ask.item.price > 0 ? "\(ask.item.title), \(ask.item.priceLabel)" : ask.item.title)
                        .font(.subheadline).foregroundStyle(.white).lineLimit(3)
                }
                Spacer(minLength: 0)
            }
            if let yes = ask.answer {
                Text(yes ? "You said get it. \(ask.name) knows." : "You said pass. \(ask.name) knows.").font(.callout.weight(.semibold)).foregroundStyle(.white)
                if !said {
                    HStack(spacing: 10) {
                        TextField("", text: $why, prompt: Text("Say why (optional)").foregroundStyle(.white.opacity(0.75)))
                            .foregroundStyle(.white).submitLabel(.send).onSubmit(send)
                            .onChange(of: why) { _, v in if v.count > 140 { why = String(v.prefix(140)) } }
                            .padding(.horizontal, 14).frame(height: 48).background(FriendsBlue.deep, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        Button("Send", action: send).font(.callout.weight(.bold)).foregroundStyle(FriendsBlue.ink).buttonStyle(.plain)
                            .padding(.horizontal, 16).frame(height: 48).background(.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                }
            } else {
                HStack(spacing: 10) {
                    Button("Pass") { vote(false) }.buttonStyle(WideButton(fill: FriendsBlue.deep, ink: .white))
                    Button("Get it") { vote(true) }.buttonStyle(WideButton(fill: .white, ink: FriendsBlue.ink))
                }
            }
        }
        .padding(16)
        .background(FriendsBlue.fill, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private func vote(_ yes: Bool) { withAnimation(.snappy) { store.answer(ask, yes: yes) } }
    private func send() {
        let t = why.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, let yes = ask.answer else { return }
        store.answer(ask, yes: yes, why: t)
        withAnimation(.snappy) { said = true }
    }
}

/// One thing you asked, and how the vote's going.
struct MyAskRow: View {
    @Environment(AppStore.self) private var store
    @Environment(Router.self) private var router
    let ask: Ask
    @State private var deleting = false

    var body: some View {
        let comment = ask.votes.first { !$0.why.isEmpty }
        HStack(alignment: .top, spacing: 14) {
            ProductThumb(item: ask.item, size: 84)
            VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .firstTextBaseline) {
                    Text(ask.headline).font(.heading(18)).foregroundStyle(Theme.ink).rolls(ask.yes * 1000 + ask.total)
                    Spacer(minLength: 4)
                    Menu {
                        if ask.open { Button { router.sheet = .askFriend(itemID: ask.item.id) } label: { Label("Ask someone else", systemImage: "square.and.arrow.up") } }
                        if let comment { Button { store.removeComment(comment, on: ask) } label: { Label("Remove this comment", systemImage: "text.badge.xmark") } }
                        Button(role: .destructive) { deleting = true } label: { Label("Delete this vote", systemImage: "trash") }
                    } label: {
                        Image(systemName: "ellipsis").font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted).frame(width: 36, height: 28).contentShape(Rectangle())
                    }
                    .accessibilityLabel("More options for this vote")
                }
                if ask.total > 0 { bar }
                Text(ask.open ? ask.item.title : String(localized: "Closed · \(ask.item.title)")).font(.footnote).foregroundStyle(Theme.muted).lineLimit(1)
                if let comment {
                    Text(verbatim: "\(comment.name.isEmpty ? String(localized: "A friend") : comment.name): “\(comment.why)”")
                        .font(.subheadline).foregroundStyle(Theme.ink.opacity(0.88)).lineLimit(3)
                }
            }
        }
        .confirmationDialog("Delete this vote?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { withAnimation { store.deleteAsk(ask) } }
        } message: { Text("The link stops working and the votes are gone.") }
    }

    private var bar: some View {
        // One block per vote while they fit; a plain bar after that.
        Group {
            if ask.total <= 12 {
                HStack(spacing: 4) {
                    ForEach(0..<ask.total, id: \.self) { i in Rectangle().fill(i < ask.yes ? Theme.cyan : Color.white.opacity(0.2)) }
                }
            } else {
                GeometryReader { g in
                    HStack(spacing: 4) {
                        Rectangle().fill(Theme.cyan).frame(width: max(0, (g.size.width - 4) * CGFloat(ask.yes) / CGFloat(ask.total)))
                        Rectangle().fill(Color.white.opacity(0.2))
                    }
                }
            }
        }
        .frame(height: 9).clipShape(Capsule())
        .accessibilityElement().accessibilityLabel("\(ask.yes) get it, \(ask.total - ask.yes) pass")
    }
}

/// "You and Dre would both love this", with one tap to send it.
struct LoveTogetherCard: View {
    @Environment(AppStore.self) private var store
    @Environment(Router.self) private var router
    let love: LoveTogether
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("You and \(love.name) would both love this").font(.heading(21)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 14) {
                ProductThumb(item: love.item, size: 108)
                VStack(alignment: .leading, spacing: 9) {
                    Text(verbatim: love.item.priceKnown && love.item.price > 0 ? "\(love.item.title), \(love.item.priceLabel)" : love.item.title)
                        .font(.callout.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(3)
                    Button("Send to \(love.name)") {
                        if store.isCloud { store.share(itemID: love.item.id, to: [love.friendID], note: "", isSuggestion: true) }
                        Analytics.track(.suggestionSent, ["friends": 1, "hasNote": false, "from": "both_love"])
                        router.say(String(localized: "Sent to \(love.name)"))
                        withAnimation { store.loveTogether = nil }
                    }
                    .font(.callout.weight(.bold)).foregroundStyle(Theme.accentInk).buttonStyle(.plain)
                    .padding(.horizontal, 18).frame(height: 44)
                    .background(Theme.fill, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }
}

/// "Your Taste Card is ready", for someone with no friends here yet.
struct TasteCardBanner: View {
    @Environment(AppStore.self) private var store
    @State private var image: UIImage?
    var body: some View {
        Group {
            if let image {
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Your Taste Card is ready").font(.heading(19)).foregroundStyle(.white)
                        Text("Share it and see whose taste is closest to yours.").font(.footnote).foregroundStyle(.white.opacity(0.88))
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    ShareLink(item: Image(uiImage: image), message: Text(verbatim: store.inviteMessage), preview: SharePreview(String(localized: "Taste Card"), image: Image(uiImage: image))) {
                        Text("Share").font(.callout.weight(.bold)).foregroundStyle(FriendsBlue.ink)
                            .padding(.horizontal, 18).frame(height: 46).background(.white, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 18).padding(.vertical, 16)
                .background(FriendsBlue.fill, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            }
        }
        .task {
            guard image == nil, let card = await store.myTasteCard() else { return }
            let r = ImageRenderer(content: TasteCardView(card: card, name: store.state.profile?.displayName ?? "").padding(30).background(Theme.bg))
            r.scale = 3
            image = r.uiImage
        }
    }
}
