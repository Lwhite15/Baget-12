import SwiftUI

private func signalColor(_ s: TrendingItem.Signal) -> Color {
    switch s {
    case .sellingOut, .release: return Theme.warn
    case .scouts, .drop: return Theme.green
    case .popular: return Theme.cyan
    }
}

/// Today: one slim line, "Trending in your world", that opens the full Trending screen. Today stays about your own
/// picks; Trending is a door, not another feed. Hidden when nothing in your world is trending.
struct TrendingStrip: View {
    @Environment(AppStore.self) private var store
    @Environment(Router.self) private var router

    var body: some View {
        let picks = Array(store.trending.filter { Catalog.item($0.id) != nil }.prefix(3))
        // A VStack (not a Group) so it exists even while empty: otherwise its .task never runs and Trending never loads.
        VStack(spacing: 0) {
            if let top = picks.first, let item = Catalog.item(top.id) {
                Button { router.sheet = .trending } label: {
                    HStack(spacing: 12) {
                        // A small stack of the top three, so it reads as "a few things" at a glance.
                        ZStack(alignment: .leading) {
                            ForEach(Array(picks.enumerated().reversed()), id: \.element.id) { i, t in
                                if let it = Catalog.item(t.id) {
                                    Plate(item: it, label: "", height: 38).frame(width: 38)
                                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.line))
                                        .offset(x: CGFloat(i) * 16)
                                }
                            }
                        }
                        .frame(width: 38 + CGFloat(max(picks.count - 1, 0)) * 16, alignment: .leading)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 5) {
                                Image(systemName: "flame.fill").font(.caption.weight(.bold)).foregroundStyle(Theme.warn)
                                Text("Trending in your world").font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink)
                            }
                            Text("\(item.title) · \(top.signalText)").font(.caption).foregroundStyle(Theme.muted).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Theme.muted)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 10)
                    .background(Theme.glass, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.line))
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Trending in your world")
                .accessibilityHint("Shows what people into the same things are going after this week")
                .accessibilityIdentifier("trending-door")
            }
        }
        // Reloads after signing in (the sample tour's picks must not linger), and every half hour.
        .task(id: store.isCloud) {
            let stale = store.trendingLoadedAt.map { $0 < .now.addingTimeInterval(-1800) } ?? true
            if stale || store.trendingFromCloud != store.isCloud { await store.loadTrending() }
        }
    }
}

/// See all: the full Trending list, filterable by category, with what's releasing this week.
struct TrendingScreen: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var category: Category?

    var body: some View {
        let all = store.trending.filter { Catalog.item($0.id) != nil }
        let cats = Array(Set(all.compactMap { Catalog.item($0.id)?.category })).sorted { $0.info.label < $1.info.label }
        let shown = all.filter { t in category.map { Catalog.item(t.id)?.category == $0 } ?? true }
        let releasing = shown.filter { $0.signal == .release }
        let hot = shown.filter { $0.signal != .release }
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("What people into the same things as you are going after this week.")
                        .font(.subheadline).foregroundStyle(Theme.muted)
                    if cats.count > 1 {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 7) {
                                chip(nil, String(localized: "All"))
                                ForEach(cats, id: \.self) { c in chip(c, c.info.label) }
                            }
                        }
                    }
                    if all.isEmpty {
                        if store.trendingLoading || store.trendingLoadedAt == nil { ProgressView().frame(maxWidth: .infinity).padding(.top, 40) }
                        else { Text("Nothing trending in your world this week. Check back soon.").font(.subheadline).foregroundStyle(Theme.muted) }
                    }
                    if !hot.isEmpty {
                        Text("HOT IN YOUR WORLD").font(.caption.weight(.heavy)).tracking(1).foregroundStyle(Theme.cyan)
                        ForEach(Array(hot.enumerated()), id: \.element.id) { i, t in row(t, place: i + 1) }
                    }
                    if !releasing.isEmpty {
                        Text("DROPPING THIS WEEK").font(.caption.weight(.heavy)).tracking(1).foregroundStyle(Theme.muted).padding(.top, 6)
                        ForEach(releasing) { t in row(t, place: nil) }
                    }
                }
                .padding(16)
            }
            .background(LitBackground())
            .navigationTitle("Trending in your world")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .refreshable { await store.loadTrending() }
            .task { if store.trending.isEmpty { await store.loadTrending() } }
        }
    }

    private func chip(_ c: Category?, _ label: String) -> some View {
        let on = category == c
        return Button { withAnimation(.snappy) { category = c } } label: {
            Text(label).font(.footnote.weight(on ? .bold : .semibold))
                .foregroundStyle(on ? Theme.accentInk : Theme.ink.opacity(0.85))
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(on ? AnyShapeStyle(Theme.cyan) : AnyShapeStyle(Theme.glass), in: Capsule())
                .overlay(Capsule().strokeBorder(on ? Color.clear : Theme.line))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func row(_ t: TrendingItem, place: Int?) -> some View {
        NavigationLink { TrendingDetail(itemID: t.id) } label: {
            if let item = Catalog.item(t.id) {
                HStack(spacing: 12) {
                    if let p = place {
                        Text("\(p)").font(.headline.weight(.heavy)).foregroundStyle(Theme.cyan).frame(width: 24)
                    }
                    Plate(item: item, label: "", height: 58).frame(width: 58)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title).font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink).lineLimit(1)
                        Text([item.priceKnown && item.price > 0 ? item.priceLabel : nil, item.source].compactMap { $0 }.joined(separator: " · "))
                            .font(.caption).foregroundStyle(Theme.muted).lineLimit(1)
                        Text(t.signalText).font(.caption.weight(.bold)).foregroundStyle(signalColor(t.signal)).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Theme.muted)
                }
                .padding(10)
                .background(Theme.glass, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.line))
            }
        }
        .buttonStyle(.plain)
    }
}

/// Why it's trending: the reasons, Buy, Save, and "Send a scout after it".
struct TrendingDetail: View {
    @Environment(AppStore.self) private var store
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    let itemID: String
    @State private var sentTo: String?
    @State private var saved = false

    var body: some View {
        ScrollView {
            if let item = Catalog.item(itemID) {
                let t = store.trending.first { $0.id == itemID }
                VStack(alignment: .leading, spacing: 14) {
                    ZStack(alignment: .topTrailing) {
                        Plate(item: item, label: item.brand.isEmpty ? item.category.info.label : item.brand, height: 240)
                        if let t, let place = store.trendingPlace(t.id) { Text("#\(place) TRENDING").font(.caption.weight(.heavy)).foregroundStyle(Theme.cyan)
                            .padding(.horizontal, 9).padding(.vertical, 5).background(Theme.accentInk.opacity(0.88), in: Capsule()).padding(12) }
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.title).font(.heading(24, relativeTo: .title2)).foregroundStyle(Theme.ink)
                        Text([item.priceKnown && item.price > 0 ? item.priceLabel : nil, item.source].compactMap { $0 }.joined(separator: " at "))
                            .font(.subheadline).foregroundStyle(Theme.muted)
                    }
                    if let t {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("WHY IT'S TRENDING").font(.caption.weight(.heavy)).tracking(1).foregroundStyle(Theme.cyan)
                            ForEach(t.reasons, id: \.text) { r in
                                Label { Text(r.text).font(.subheadline).foregroundStyle(Theme.ink) } icon: {
                                    Image(systemName: r.icon).foregroundStyle(signalColor(t.signal))
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                        .background(Theme.glass, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.line))
                    }
                    HStack(spacing: 10) {
                        if let url = BuyLink.tracked(item, from: "trending") {
                            Button { Analytics.track(.checkoutOpened, ["from": "trending"]); openURL(url) } label: {
                                Text(store.buyLabel(item)).font(.headline.weight(.heavy)).foregroundStyle(Theme.accentInk)
                                    .frame(maxWidth: .infinity).frame(height: 54).background(Theme.fill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            }
                        }
                        Button {
                            store.saveTrending(item); saved = true
                            router.say(String(localized: "Saved to Finds"))
                        } label: {
                            Label(saved ? String(localized: "Saved") : String(localized: "Save"), systemImage: saved ? "heart.fill" : "heart")
                                .font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink)
                                .frame(width: 104, height: 54)
                                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.line))
                        }
                        .disabled(saved)
                    }
                    .buttonStyle(.plain)
                    Button { send(item) } label: {
                        Label(sentTo.map { String(localized: "\($0) is on it") } ?? String(localized: "Send a scout after it"),
                              systemImage: sentTo == nil ? "binoculars.fill" : "checkmark")
                            .font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink)
                            .frame(maxWidth: .infinity).frame(height: 50)
                            .background(Theme.glass, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.cyan.opacity(0.5)))
                    }
                    .buttonStyle(.plain)
                    .disabled(sentTo != nil)
                    Text("A scout adds it to its hunt: it watches the price and stock and tells you when it's worth it.")
                        .font(.caption).foregroundStyle(Theme.muted).frame(maxWidth: .infinity)
                        .multilineTextAlignment(.center)
                }
                .padding(16)
            }
        }
        .background(LitBackground())
        .navigationTitle("Trending")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
    }

    private func send(_ item: Item) {
        if let a = store.sendScout(after: item) {
            sentTo = a.name
            router.say(String(localized: "\(a.name) is watching it for you"))
        } else {
            // No scout covers this yet: start one aimed at it.
            router.deployPrefill = .custom(item.title)
            router.sheet = .deploy
        }
    }
}
