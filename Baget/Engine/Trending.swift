import Foundation

/// One product in Trending: what's hot across Baget this week, and the real signals behind it.
struct TrendingItem: Identifiable, Hashable, Codable {
    /// The listing (also the Catalog item id).
    let id: String
    let rank: Int
    /// Different scouts (and people) whose hunts found this product in the last 7 days.
    let scouts: Int
    let people: Int
    /// Stores carrying it, and how many of those are sold out.
    let stores: Int
    let soldOutStores: Int
    /// How far below its original price it is, when it's on sale.
    let drop: Double?
    /// A release in the next week.
    let releaseAt: Date?

    enum Signal { case release, sellingOut, scouts, drop, popular }

    /// The strongest reason it's trending, for the one-line label on a card.
    var signal: Signal {
        if let r = releaseAt, r > .now { return .release }
        if soldOutStores > 0 && stores > soldOutStores { return .sellingOut }
        if scouts >= 2 { return .scouts }
        if drop != nil { return .drop }
        return .popular
    }

    var signalText: String {
        switch signal {
        case .release: return String(localized: "Releases \(releaseAt!.formatted(.dateTime.weekday(.wide)))")
        case .sellingOut: return String(localized: "Selling out")
        case .scouts: return String(localized: "Spotted by \(scouts) scouts")
        case .drop: return String(localized: "Dropped $\(Int((drop ?? 0).rounded()))")
        case .popular: return String(localized: "Popular on Baget")
        }
    }

    /// Every reason, for the "Why it's trending" card.
    var reasons: [(icon: String, text: String)] {
        var out: [(String, String)] = []
        if scouts >= 2 {
            out.append(("binoculars.fill", people > 1
                ? String(localized: "\(scouts) different scouts found it this week, for \(people) people")
                : String(localized: "\(scouts) different scouts found it this week")))
        }
        if soldOutStores > 0 && stores > soldOutStores {
            out.append(("clock.badge.exclamationmark", String(localized: "Sold out at \(soldOutStores) of \(stores) stores scouts check")))
        }
        if let d = drop { out.append(("tag.fill", String(localized: "$\(Int(d.rounded())) below its original price"))) }
        if let r = releaseAt, r > .now { out.append(("calendar", String(localized: "Releases \(r.formatted(date: .abbreviated, time: .shortened))"))) }
        if out.isEmpty { out.append(("flame.fill", String(localized: "Popular with Baget's scouts this week"))) }
        return out
    }
}

private struct TrendingRow: Decodable {
    let listing: ListingRow
    let rank: Int
    let scouts: Int
    let people: Int
    let stores: Int
    let soldOutStores: Int
    let drop: Double?
    let releaseAt: Date?
}

extension AppStore {
    /// Where an item sits in Trending as shown (1 = first), for its "#n" badge. (The server's rank is a score, not
    /// a position: mixing categories and merging duplicates reorders the list.)
    func trendingPlace(_ id: String) -> Int? {
        trending.filter { Catalog.item($0.id) != nil }.firstIndex { $0.id == id }.map { $0 + 1 }
    }

    /// Loads Trending (signed in: ranked on the server across everyone's scouts; sample: picks from the tour catalog).
    func loadTrending(limit: Int = 40) async {
        guard isCloud else {
            trending = sampleTrending(limit: limit)
            trendingFromCloud = false
            trendingLoadedAt = .now
            return
        }
        guard !trendingLoading else { return }
        trendingLoading = true
        defer { trendingLoading = false }
        do {
            let rows: [TrendingRow] = try await api.rpc("trending", ["p_limit": limit])
            for r in rows { Catalog.cloud[r.listing.id] = r.listing.item }
            let known = Set(state.listings.map(\.id))
            state.listings.append(contentsOf: rows.map(\.listing.item).filter { !known.contains($0.id) })
            let items = rows.map { TrendingItem(id: $0.listing.id, rank: $0.rank, scouts: $0.scouts, people: $0.people, stores: $0.stores,
                                                soldOutStores: $0.soldOutStores, drop: $0.drop, releaseAt: $0.releaseAt) }
            if items != trending { trending = items }
            trendingFromCloud = true
            trendingLoadedAt = .now
        } catch {
            // Keep whatever is on screen.
        }
    }

    /// The sample tour: a few catalog picks outside your own scouts' finds.
    private func sampleTrending(limit: Int) -> [TrendingItem] {
        let found = Set(state.finds.map(\.itemID))
        return Catalog.items.filter { !found.contains($0.id) }.prefix(min(limit, 12)).enumerated().map { i, item in
            TrendingItem(id: item.id, rank: i + 1, scouts: 0, people: 0, stores: 1, soldOutStores: 0, drop: nil, releaseAt: nil)
        }
    }

    /// "Send a scout after it": the scout that fits takes it on (it lands in Finds and the scout watches its price and
    /// stock). Returns that scout, or nil when none fits (the caller offers a new scout for it).
    @discardableResult
    func sendScout(after item: Item) -> Agent? {
        let agent = best(for: item)?.agent
            ?? state.agents.first { !$0.isOff && Matcher.covers($0, item) }
            ?? state.agents.first { !$0.isOff && $0.mission.category == item.category }
        guard let a = agent, let f = ensureFind(agentID: a.id, itemID: item.id, why: String(localized: "Trending on Baget")) else { return nil }
        watch(f.id)
        Analytics.track(.findWatched, ["from": "trending"])
        return a
    }

    /// Save from Trending: into Finds under the scout that fits, liked (teaches your taste).
    func saveTrending(_ item: Item) {
        if let f = state.finds.first(where: { $0.itemID == item.id }) { like(f.id); return }
        let agent = best(for: item)?.agent ?? state.agents.first { Matcher.covers($0, item) } ?? state.agents.first { $0.mission.category == item.category }
        if let a = agent, let f = ensureFind(agentID: a.id, itemID: item.id, why: String(localized: "Trending on Baget")) { like(f.id) }
        if isCloud {
            let row: [String: Any] = ["listing_id": item.id, "action": "like"]
            push { api in try await api.raw("POST", "/rest/v1/feed_reactions", json: row, prefer: "return=minimal,resolution=ignore-duplicates") }
        }
    }
}
