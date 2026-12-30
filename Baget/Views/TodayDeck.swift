import SwiftUI

/// Today's picks as a swipe deck, first thing on Today: right to save, left to pass, or use the buttons. Tap a card for
/// details. A pass offers its reasons for a few seconds (ignore them and it counts as "Not this product"). When the deck
/// runs out: "You're caught up". Only sideways drags move a card, so scrolling the page over it still works.
struct TodayDeck: View {
    @Environment(AppStore.self) private var store
    @Environment(Router.self) private var router
    @Environment(\.openURL) private var openURL
    static let size = 12
    let ids: [String]
    @Binding var index: Int
    @State private var dx: CGFloat = 0
    @State private var swiping: Bool?
    @State private var liked = 0
    @State private var passed = 0
    @State private var busy = false
    /// The card just passed, waiting a moment for its reason.
    @State private var pending: (id: String, item: Item)?
    @State private var pendingTask: Task<Void, Never>?
    @AppStorage("baget.todayLayout") private var layout = "cards"
    /// The Duo's inner display turned on its side: card and buttons side by side, so both fit above the tab bar.
    @Environment(\.duoWide) private var wide

    private func find(_ i: Int) -> (Find, Item)? {
        guard i < ids.count, let f = store.state.finds.first(where: { $0.id == ids[i] }), let item = Catalog.item(f.itemID) else { return nil }
        return (f, item)
    }

    var body: some View {
        VStack(spacing: 12) {
          if !ids.isEmpty { deckHeader }
          if let (f, item) = find(index) {
            VStack(spacing: 12) {
              if wide {
                // The Duo's inner display on its side: the card left of the fold, why it fits and the buttons right of it.
                FoldRow(spacing: 28) {
                    deckCard(f, item).frame(maxWidth: 480)
                } trailing: {
                    sidePanel(f, item).frame(maxWidth: 420, alignment: .leading)
                }
              } else {
                deckCard(f, item).duoCardWidth(520)
                FoldRow(spacing: 16) {
                    passButton(f, item)
                } trailing: {
                    likeButton(f, item)
                    buyButton(f, item)
                }
              }
                hintOrReasons(item)
            }
          } else {
            done
            if let p = pending { reasonRow(p.item).transition(.opacity) }
          }
        }
        .onDisappear { commitPass() }
    }

    /// "Today's 8 picks" (or "5 picks left"), a progress bar, and "See as list".
    private var deckHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(index == 0 ? String(localized: "Today's \(ids.count) picks")
                     : index < ids.count ? String(localized: "\(ids.count - index) picks left") : String(localized: "Today's picks"))
                    .font(.heading(20, relativeTo: .headline)).foregroundStyle(Theme.ink)
                Spacer()
                Button { commitPass(); withAnimation(.snappy) { layout = "grid" }; Analytics.track(.todayLayout, ["layout": "grid", "from": "deck"]) } label: {
                    Text("See as list").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.cyan)
                }
                .buttonStyle(.plain)
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.glass)
                    Capsule().fill(Theme.cyan).frame(width: g.size.width * CGFloat(min(index, ids.count)) / CGFloat(max(1, ids.count)))
                }
            }
            .frame(height: 4)
            .animation(.snappy, value: index)
            .accessibilityHidden(true)
        }
    }

    /// Under the buttons: the swipe hint, or after a pass, what was off. Both share one space, always as tall as the
    /// question, so nothing below moves when it comes and goes.
    private func hintOrReasons(_ current: Item) -> some View {
        ZStack {
            reasonRow(current).hidden().accessibilityHidden(true)
            if let p = pending { reasonRow(p.item).transition(.opacity) }
            else {
                Text("Swipe right to save, left to pass. Tap for details.").font(.caption).foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.center).transition(.opacity)
            }
        }
    }

    /// After a pass: what was off, for a few seconds. Optional. It names and shows the item, because by now the next
    /// card is up and the question would seem to be about that one.
    private func reasonRow(_ item: Item) -> some View {
        let title = item.title.trimmingCharacters(in: .whitespaces)
        let name = title.count <= 28 ? title : title.prefix(27).trimmingCharacters(in: .whitespaces) + "\u{2026}"
        return HStack(spacing: 10) {
            ProductThumb(item: item, size: 48)
            VStack(alignment: .leading, spacing: 6) {
                Text("What was off about \(name)?").font(.caption.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(AppStore.PassReason.options(for: item)) { r in
                            Button { commitPass(r) } label: {
                                Text(r.label(for: item)).font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink)
                                    .padding(.horizontal, 11).padding(.vertical, 7)
                                    .background(Theme.glass, in: Capsule()).overlay(Capsule().strokeBorder(Theme.line))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Saves the waiting pass with the reason they picked, or "Not this product" if they didn't.
    private func commitPass(_ reason: AppStore.PassReason = .product) {
        pendingTask?.cancel()
        pendingTask = nil
        guard let p = pending else { return }
        withAnimation(.snappy) { pending = nil }
        store.pass(p.id, reason: reason)
        if reason != .product { Analytics.track(.swipe, ["action": "pass_reason", "reason": reason.rawValue, "from": "today"]) }
    }

    /// The card with the next one peeking behind it, swipeable.
    private func deckCard(_ f: Find, _ item: Item) -> some View {
                ZStack {
                    // The next card shows only as a blank edge behind this one, sized to it: its own text peeking out
                    // underneath read like a cut-off extra line.
                    if find(index + 1) != nil {
                        card(f, item).hidden()
                            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Theme.line))
                            .scaleEffect(0.95).offset(y: 12).opacity(0.55).allowsHitTesting(false).accessibilityHidden(true)
                    }
                    card(f, item)
                        .offset(x: dx)
                        .rotationEffect(.degrees(Double(dx / 24)))
                        .overlay(alignment: .topLeading) { stamp }
                        .onTapGesture { router.focusFind = f.id; router.tab = .finds }
                        .simultaneousGesture(
                            DragGesture(minimumDistance: 14)
                                .onChanged { v in
                                    if swiping == nil { swiping = abs(v.translation.width) > abs(v.translation.height) * 1.3 }
                                    guard swiping == true, !busy else { return }
                                    dx = v.translation.width
                                }
                                .onEnded { v in
                                    let horizontal = swiping == true
                                    swiping = nil
                                    guard horizontal, !busy else { return }
                                    if v.translation.width > 100 { act(.like, f, item) }
                                    else if v.translation.width < -100 { act(.pass, f, item) }
                                    else { withAnimation(.spring(response: 0.3)) { dx = 0 } }
                                }
                        )
                        .accessibilityElement(children: .combine)
                        .accessibilityAction(named: "Like") { act(.like, f, item) }
                        .accessibilityAction(named: "Pass") { act(.pass, f, item) }
                        .accessibilityAction(named: "Buy") { act(.buy, f, item) }
                }
    }

    /// Right of the fold on a wide display: every reason it fits, who found it, and the buttons.
    private func sidePanel(_ f: Find, _ item: Item) -> some View {
        let reasons = f.why.filter { !$0.isEmpty }.prefix(4)
        return VStack(alignment: .leading, spacing: 18) {
            if !reasons.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Why it's for you").font(.headline).foregroundStyle(Theme.ink)
                    ForEach(Array(reasons.enumerated()), id: \.offset) { _, r in
                        Text(r).font(.subheadline).foregroundStyle(Theme.ink.opacity(0.85))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if let a = store.agent(f.agentID) {
                Text("Found by \(a.name)").font(.footnote).foregroundStyle(Theme.muted)
            }
            HStack(spacing: 16) { passButton(f, item); likeButton(f, item); buyButton(f, item) }
        }
    }

    private enum Action { case like, pass, buy }

    @ViewBuilder private var stamp: some View {
        if dx > 30 { label("LIKE", Theme.green).opacity(min(1, Double(dx) / 100)) }
        else if dx < -30 { label("PASS", Theme.hot).opacity(min(1, Double(-dx) / 100)) }
    }

    private func label(_ t: String, _ c: Color) -> some View {
        Text(t).font(.system(size: 26, weight: .heavy)).tracking(2).foregroundStyle(c)
            .padding(.horizontal, 12).padding(.vertical, 5)
            .background(Theme.bg.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(c, lineWidth: 3))
            .rotationEffect(.degrees(-12))
            .padding(.top, 34).padding(.leading, 18)
    }

    private func card(_ f: Find, _ item: Item) -> some View {
        let agent = store.agent(f.agentID)
        return VStack(alignment: .leading, spacing: 0) {
            Plate(item: item, label: item.brand.isEmpty ? item.category.info.label : item.brand, height: wide ? 190 : 280, lead: true)
                .overlay(alignment: .topTrailing) {
                    if f.score >= 80 {
                        Text("Top pick").font(.caption.weight(.heavy))
                            .foregroundStyle(Theme.green)
                            .padding(.horizontal, 9).padding(.vertical, 5).background(Theme.bg.opacity(0.85), in: Capsule()).padding(10)
                    }
                }
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("\(index + 1) of \(ids.count)").font(.caption2.weight(.bold).monospacedDigit()).foregroundStyle(Theme.muted)
                    Spacer()
                    if let a = agent { Text("from \(a.name)").font(.caption2.weight(.semibold)).foregroundStyle(Theme.muted).lineLimit(1) }
                }
                Text(item.title).font(.heading(20, relativeTo: .headline)).foregroundStyle(Theme.ink).lineLimit(2).multilineTextAlignment(.leading)
                Text([item.priceKnown && item.price > 0 ? item.priceLabel : nil, item.source].compactMap { $0 }.joined(separator: " · "))
                    .font(.subheadline).foregroundStyle(Theme.muted).lineLimit(1)
                if let why = f.why.first(where: { !$0.hasPrefix("Discovery") && !$0.isEmpty }) ?? f.why.first {
                    Text(why).font(.subheadline).foregroundStyle(Theme.ink.opacity(0.85)).lineLimit(3).fixedSize(horizontal: false, vertical: true).padding(.top, 2)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
        }
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Theme.line))
        .shadow(color: .black.opacity(0.35), radius: 16, y: 8)
        .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private func passButton(_ f: Find, _ item: Item) -> some View {
        round("xmark", Theme.ink, String(localized: "Pass"), filled: false) { act(.pass, f, item) }
    }

    private func likeButton(_ f: Find, _ item: Item) -> some View {
        round("heart.fill", Theme.accentInk, String(localized: "Like"), filled: true, big: true) { act(.like, f, item) }
    }

    @ViewBuilder private func buyButton(_ f: Find, _ item: Item) -> some View {
        if BuyLink.url(item) != nil && !store.isSoldOut(item) {
            Button { act(.buy, f, item) } label: {
                Label(store.buyLabel(item, short: true), systemImage: "arrow.up.right").font(.subheadline.weight(.bold)).foregroundStyle(Theme.cyan)
                    .padding(.horizontal, 16).frame(height: 52)
                    .background(Theme.glass, in: Capsule()).overlay(Capsule().strokeBorder(Theme.line))
            }
            .buttonStyle(.plain)
        }
    }

    private func round(_ icon: String, _ tint: Color, _ name: String, filled: Bool, big: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: big ? 22 : 17, weight: .bold)).foregroundStyle(tint)
                .frame(width: big ? 60 : 52, height: big ? 60 : 52)
                .background { if filled { Circle().fill(Theme.fill) } else { Circle().fill(Theme.glass) } }
                .overlay { if !filled { Circle().strokeBorder(Theme.line) } }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
    }

    private func act(_ a: Action, _ f: Find, _ item: Item) {
        guard !busy else { return }
        if a == .buy {
            if let link = BuyLink.url(item) {
                Analytics.track(.checkoutOpened, ["category": item.category.rawValue, "toStore": true, "from": "today_deck"])
                router.buyOpened = f.id
                openURL(BuyLink.tracked(item, from: "today_deck") ?? link)
            }
            return
        }
        busy = true
        if a == .like {
            if f.status != .liked { store.like(f.id) }
            FindFlight.shared.go(item)
            liked += 1
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        } else {
            // The pass waits a few seconds for its reason; the next card comes right away.
            commitPass()
            passed += 1
            withAnimation(.snappy) { pending = (f.id, item) }
            let id = f.id
            pendingTask = Task { @MainActor in
                try? await Task.sleep(for: .seconds(3.5))
                if !Task.isCancelled, pending?.id == id { commitPass() }
            }
        }
        Analytics.track(.swipe, ["action": a == .like ? "like" : "pass", "category": item.category.rawValue, "score": f.score, "from": "today"])
        withAnimation(.easeIn(duration: 0.2)) { dx = a == .like ? 520 : -520 }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(210))
            dx = 0
            index += 1
            busy = false
        }
    }

    private var done: some View {
        VStack(spacing: 10) {
            Image(systemName: "checkmark.seal.fill").font(.title).foregroundStyle(Theme.green)
            Text(ids.isEmpty ? String(localized: "No new picks right now") : String(localized: "You're caught up"))
                .font(.headline).foregroundStyle(Theme.ink)
            Text(ids.isEmpty ? String(localized: "Your scouts keep hunting. More for you below.")
                 : liked + passed == 0 ? String(localized: "Your scouts keep hunting. New picks every morning.")
                 : String(localized: "\(liked) saved · \(passed) passed. Your scouts learned from all of them."))
                .font(.subheadline).foregroundStyle(Theme.muted).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            if !ids.isEmpty {
                HStack(spacing: 8) {
                    Button { router.openSaved = true; router.tab = .finds } label: {
                        Text("See your saves").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.cyan)
                            .padding(.horizontal, 14).padding(.vertical, 8).background(Theme.glass, in: Capsule()).overlay(Capsule().strokeBorder(Theme.line))
                    }
                    .buttonStyle(.plain)
                    Text("New picks tomorrow morning").font(.footnote).foregroundStyle(Theme.muted)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(18)
        .background(Theme.green.opacity(0.08), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Theme.green.opacity(0.3)))
    }
}
