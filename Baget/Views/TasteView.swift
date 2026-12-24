import SwiftUI
import PhotosUI

/// "What Baget knows about you": everything each agent has been told or has learned, as chips you can remove.
struct TasteView: View {
    @Environment(AppStore.self) private var store
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Tap ✕ on anything that isn't you. Scouts stop using it on their next search. Like, pass and chat to teach them more.")
                        .font(.footnote).foregroundStyle(Theme.muted)
                    if store.state.agents.isEmpty { EmptyCard(text: String(localized: "No scouts yet. Tell Baget what you're hunting on Today.")) }
                    ForEach(store.state.agents) { a in agentCard(a) }
                }
                .padding(16)
            }
            .background(LitBackground())
            .navigationTitle("What Baget knows")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done", systemImage: "checkmark") { dismiss() }.labelStyle(DuoBarLabel()) } }
        }
    }

    private func agentCard(_ a: Agent) -> some View {
        let likes = uniq(a.style.makers + a.style.creators + a.keywords + a.style.traits
                         + a.learned.filter { $0.value >= 2 }.sorted { $0.value > $1.value }.map(\.key))
        let dislikes = a.learned.filter { $0.value < 0 }.sorted { $0.value < $1.value }.map(\.key)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                AgentAvatarView(agent: a, size: 36)
                VStack(alignment: .leading, spacing: 1) {
                    Text(a.name).font(.headline).foregroundStyle(Theme.ink)
                    Text(a.mission.label.capitalizedFirst).font(.caption).foregroundStyle(Theme.muted).lineLimit(1)
                }
                Spacer()
                Button("Teach more") { router.sheet = .chat(a.id) }.font(.caption.weight(.semibold)).foregroundStyle(Theme.accent)
            }
            if !a.size.isEmpty { group(String(localized: "Size"), [a.size], a.id, tint: Theme.accent) }
            if a.priceNote > 0 { group(String(localized: "Price"), [String(localized: "Prefers under \(Fmt.money(a.priceNote))")], a.id, tint: Theme.warn, keys: ["__price"]) }
            if !likes.isEmpty { group(String(localized: "Into"), likes, a.id, tint: Theme.green) }
            if !dislikes.isEmpty { group(String(localized: "Not into"), dislikes, a.id, tint: Theme.hot) }
            if likes.isEmpty && dislikes.isEmpty && a.size.isEmpty {
                Text("Nothing yet. Like or pass a few finds, or tell it what you love.").font(.caption).foregroundStyle(Theme.muted)
            }
        }
        .glassCard()
    }

    private func group(_ title: String, _ values: [String], _ agentID: String, tint: Color, keys: [String]? = nil) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.uppercased()).font(.system(size: 9, weight: .bold)).tracking(1).foregroundStyle(Theme.muted)
            FlowRow {
                ForEach(Array(values.enumerated()), id: \.offset) { i, v in
                    Button { withAnimation { store.removeTaste(agentID, keys?[i] ?? v) } } label: {
                        HStack(spacing: 5) {
                            Text(v).font(.caption.weight(.semibold)).foregroundStyle(Theme.ink)
                            Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(Theme.muted)
                        }
                        .padding(.horizontal, 9).padding(.vertical, 5)
                        .background(tint.opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Remove \(v)")
                }
            }
        }
    }

    private func uniq(_ xs: [String]) -> [String] {
        var seen = Set<String>()
        return xs.filter { seen.insert(TextMatch.norm($0)).inserted }.prefix(24).map { $0 }
    }
}

/// First run: what you're into, optionally three photos of things you love, and your scouts is built and hunting.
struct OnboardingView: View {
    @Environment(AppStore.self) private var store
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss
    @AppStorage("baget.onboarded") private var onboarded = false
    @State private var step = 0
    @State private var picked: Set<Category> = []
    @State private var extras: Set<String> = []
    @State private var text = ""
    /// Setup's typed boxes: what each first scout should hunt, in their own words (Scout 1 required, Scout 2 optional).
    @State private var scoutTexts = ["", ""]
    @FocusState private var focusedBox: Int?
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var tileMenu: Int?
    @State private var replacing: Int?
    @State private var showCamera = false
    @State private var showLibrary = false
    @State private var photos: [UIImage] = []
    @State private var working = false
    @State private var made = 0
    // Taste check
    @State private var quiz: [Item] = []
    @State private var quizIndex = 0
    @State private var quizLoading = false
    @State private var liked: [String] = []
    @State private var passed: [String] = []
    // Vibes and budget, in plain words
    @State private var vibes: [Category: Set<String>] = [:]
    @State private var budget: Int? = nil
    @State private var brands: [Category: Set<String>] = [:]
    @State private var allBrands: Set<Category> = []          // "More brands" opened
    @State private var addedBrands: [Category: [String]] = [:] // typed with "Add a brand"
    @State private var addingBrand: Category?
    @State private var newBrand = ""
    @FocusState private var brandFocused: Bool
    @State private var sizes: [Category: String] = [:]
    @State private var womens: Set<Category> = []
    /// Who they shop for, from the size step: Women's picked anywhere means women's; a size picked on Men's means men's.
    private var department: String? {
        if !womens.isEmpty { return "women" }
        return sizes.isEmpty ? nil : "men"
    }
    @State private var editingWords = false
    // First hunt
    @State private var pushOn = false
    @State private var watching = false
    @State private var showPro = false

    var body: some View {
        ZStack {
            LitBackground()
            VStack(alignment: .leading, spacing: 18) {
                // The first screen and the end need no progress bar; the optional tuning steps (1 to 3) show 3.
                if (1...2).contains(step) {
                    HStack {
                        ForEach(1...3, id: \.self) { i in Capsule().fill(i <= step ? AnyShapeStyle(Theme.gradient) : AnyShapeStyle(Theme.glass)).frame(height: 4) }
                    }
                }
                switch step {
                case 0: interests
                case 1: vibeStep
                case 2: tasteCheck
                case 3: photoStep
                default: firstHunt
                }
            }
            .padding(24)
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $editingWords) {
            OwnWordsEditor(text: $text).presentationDetents([.large]).presentationBackground(Theme.panel)
        }
        .onChange(of: pickerItems) { _, items in
            guard !items.isEmpty else { return }
            Task { @MainActor in
                for it in items.prefix(3) {
                    if let d = try? await it.loadTransferable(type: Data.self), let img = UIImage(data: d) { addPhoto(img) }
                }
                pickerItems = []
            }
        }
    }

    // MARK: 1. Interests

    /// Interests beyond the built-in categories. Each becomes its own scout with a custom mission.
    /// Grouped so it's clear Baget hunts far beyond fashion: style, hobbies and gear, home and more.
    private static let groups: [(title: String, categories: [Category], extras: [String])] = [
        (String(localized: "STYLE"), [.sneakers, .apparel, .fragrance, .watches, .accessories],
         [String(localized: "Bags"), String(localized: "Jewelry"), String(localized: "Beauty & skincare"), String(localized: "Vintage")]),
        (String(localized: "HOBBIES & GEAR"), [.collectibles],
         [String(localized: "Fishing"), String(localized: "Bike gear"), String(localized: "Golf"), String(localized: "Camping & outdoor"), String(localized: "Fitness"),
          String(localized: "Cameras"), String(localized: "Trading cards"), String(localized: "Vinyl & music"), String(localized: "Toys & games")]),
        (String(localized: "HOME & MORE"), [.furniture, .cars],
         [String(localized: "Home decor"), String(localized: "Kitchen & coffee"), String(localized: "Tech & gadgets"), String(localized: "Art & prints"),
          String(localized: "Books"), String(localized: "Gifts")]),
    ]

    private var pickedCount: Int { picked.count + extras.count }
    private var full: Bool { pickedCount >= store.scoutLimit }

    /// The big tiles on the first screen: what people's scouts cover most. Everything else is under "More interests".
    private static let tiles: [(symbol: String, category: Category?, extra: String?)] = [
        ("shoe.fill", .sneakers, nil), ("tshirt.fill", .apparel, nil), ("drop.fill", .fragrance, nil), ("watch.analog", .watches, nil),
        ("rectangle.portrait.on.rectangle.portrait.fill", nil, String(localized: "Trading cards")),
        ("tent.fill", nil, String(localized: "Camping & outdoor")),
        ("laptopcomputer", nil, String(localized: "Tech & gadgets")), ("sofa.fill", .furniture, nil),
    ]
    @State private var showAll = false

    private func isOn(_ c: Category?, _ x: String?) -> Bool { c.map { picked.contains($0) } ?? x.map { extras.contains($0) } ?? false }
    private func toggle(_ c: Category?, _ x: String?) {
        if let c { if picked.contains(c) { picked.remove(c) } else if !full { picked.insert(c) } }
        if let x { if extras.contains(x) { extras.remove(x) } else if !full { extras.insert(x) } }
    }
    private var ownWords: Bool { !text.trimmingCharacters(in: .whitespaces).isEmpty }

    /// The starts of sentences under the boxes, for anyone who freezes at an empty box: a tap drops one in and they write the rest.
    private static let starters = [String(localized: "Sneakers in size "), String(localized: "Fragrances like "), String(localized: "Vintage furniture, "),
                                   String(localized: "Pokémon and LEGO: "), String(localized: "Outdoor gear for ")]
    private var descriptions: [String] { scoutTexts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { $0.count >= 2 } }
    private var firstReady: Bool { scoutTexts[0].trimmingCharacters(in: .whitespacesAndNewlines).count >= 3 }

    private func useStarter(_ s: String) {
        // The first empty box gets it (so Scout 2 fills after Scout 1); with both written, the one being typed in.
        let box = scoutTexts.firstIndex { $0.trimmingCharacters(in: .whitespaces).isEmpty } ?? (focusedBox ?? 0)
        if scoutTexts[box].trimmingCharacters(in: .whitespaces).isEmpty { scoutTexts[box] = s }
        else { scoutTexts[box] = scoutTexts[box].trimmingCharacters(in: .whitespaces) + ". " + s }
        focusedBox = box
    }

    private func scoutBox(_ i: Int) -> some View {
        let on = focusedBox == i
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "dot.radiowaves.left.and.right").font(.caption.weight(.bold))
                Text("Scout \(i + 1)").font(.caption.weight(.bold))
                if i > 0 { Text("· optional").font(.caption).foregroundStyle(Theme.muted) }
            }
            .foregroundStyle(Theme.accent)
            ZStack(alignment: .topLeading) {
                if scoutTexts[i].isEmpty {
                    Text(i == 0 ? String(localized: "e.g. Niche fragrances, woody and smoky. Love Tobacco Vanille, nothing too sweet.")
                                : String(localized: "e.g. Retro runners in size 10.5. New Balance and Salomon, earthy colors, no Jordans."))
                        .font(.subheadline).foregroundStyle(Theme.muted.opacity(0.8)).padding(.top, 8).padding(.leading, 5)
                        .accessibilityHidden(true)
                }
                TextEditor(text: Binding(get: { scoutTexts[i] }, set: { scoutTexts[i] = String($0.prefix(600)) }))
                    .font(.subheadline).foregroundStyle(Theme.ink).scrollContentBackground(.hidden)
                    .frame(minHeight: 70, maxHeight: 110)
                    .focused($focusedBox, equals: i)
                    .accessibilityLabel(String(localized: "What should scout \(i + 1) hunt?"))
                    .accessibilityIdentifier("scoutText\(i + 1)")
            }
            if !scoutTexts[i].isEmpty {
                Text("\(scoutTexts[i].count)/600").font(.caption2).foregroundStyle(Theme.muted).frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .padding(12)
        .background(Theme.glass, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(on ? Theme.accent : Theme.line, lineWidth: on ? 1.5 : 1))
        .contentShape(Rectangle())
        .onTapGesture { focusedBox = i }
    }

    private var interests: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Tell your scouts what you're into").font(.system(size: 30, weight: .heavy)).foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
            Text("Describe your taste in your own words: brands, styles, sizes, what you never want. Each one becomes a scout.")
                .font(.subheadline).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    scoutBox(0)
                    scoutBox(1)
                    Text("Stuck? Tap one to start your sentence:").font(.caption).foregroundStyle(Theme.muted)
                    FlowRow {
                        ForEach(Self.starters, id: \.self) { st in
                            Button { useStarter(st) } label: { Pill(text: st.trimmingCharacters(in: CharacterSet(charactersIn: " ,:")) + "…", selected: false) }
                                .buttonStyle(.plain)
                        }
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            // The keyboard covers Scout 2 and the starters: a bar above it moves on to Scout 2 or closes it.
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    if focusedBox == 0 {
                        Button(String(localized: "Next scout")) { focusedBox = 1 }.accessibilityIdentifier("nextScout")
                    }
                    Spacer()
                    Button(String(localized: "Done")) { focusedBox = nil }.fontWeight(.semibold).accessibilityIdentifier("keyboardDone")
                }
            }
            if working {
                HStack { Spacer(); ProgressView().tint(Theme.cyan); Text("Building your scouts…").foregroundStyle(Theme.muted); Spacer() }
                    .frame(height: 50)
            } else {
                Button {
                    focusedBox = nil
                    Analytics.track(.setupFastStart, ["boxes": descriptions.count, "chars": descriptions.joined().count])
                    build()
                } label: {
                    Text(firstReady ? String(localized: "Start hunting") : String(localized: "Tell Scout 1 what to hunt"))
                }
                .buttonStyle(PrimaryButton())
                .disabled(!firstReady)
                .accessibilityIdentifier("startHunting")
                Button { focusedBox = nil; withAnimation { step = 3 } } label: {
                    Label(String(localized: "Add photos of things you love (optional)"), systemImage: "camera")
                        .font(.footnote).foregroundStyle(Theme.muted).frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
                .disabled(!firstReady)
                .opacity(firstReady ? 1 : 0.5)
                .accessibilityIdentifier("addPhotos")
            }
        }
    }

    /// Everything else, as pills (the big tiles stay above), plus the own-words box.
    private var allInterests: some View {
        let tileCats = Set(Self.tiles.compactMap(\.category)), tileExtras = Set(Self.tiles.compactMap(\.extra))
        return VStack(alignment: .leading, spacing: 14) {
            ForEach(Self.groups, id: \.title) { g in
                let cats = g.categories.filter { !tileCats.contains($0) }, xs = g.extras.filter { !tileExtras.contains($0) }
                if !cats.isEmpty || !xs.isEmpty {
                    VStack(alignment: .leading, spacing: 7) {
                        Text(g.title).font(.caption.weight(.heavy)).tracking(1.1).foregroundStyle(Theme.muted)
                        FlowRow {
                            ForEach(cats) { c in
                                Button { toggle(c, nil) } label: { Pill(text: c.info.label, selected: picked.contains(c)) }
                                    .opacity(!picked.contains(c) && full ? 0.4 : 1).buttonStyle(.plain)
                                    .accessibilityAddTraits(picked.contains(c) ? .isSelected : [])
                            }
                            ForEach(xs, id: \.self) { i in
                                Button { toggle(nil, i) } label: { Pill(text: i, selected: extras.contains(i)) }
                                    .opacity(!extras.contains(i) && full ? 0.4 : 1).buttonStyle(.plain)
                                    .accessibilityAddTraits(extras.contains(i) ? .isSelected : [])
                            }
                        }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                DetailsMatterCard()
                // Opens a full-height editor, so what you write stays readable while you type.
                Button { editingWords = true } label: {
                    HStack(alignment: .top, spacing: 10) {
                        Text(text.isEmpty ? String(localized: "Describe your taste in your own words") : text)
                            .font(.body).foregroundStyle(text.isEmpty ? Theme.muted : Theme.ink)
                            .multilineTextAlignment(.leading).lineLimit(6)
                            .frame(maxWidth: .infinity, minHeight: 66, alignment: .topLeading)
                        Image(systemName: text.isEmpty ? "square.and.pencil" : "pencil").foregroundStyle(Theme.accent)
                    }
                    .padding(12)
                    .background(Theme.bg.opacity(0.6), in: RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.line))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(text.isEmpty ? String(localized: "Describe your taste in your own words") : String(localized: "Your description: \(text)"))
                ChangeAnyTimeNote()
            }
            .padding(.top, 4)
        }
    }

    /// The 12 best-known brands first; "More brands" shows the rest in place, and "Add a brand" takes any other name,
    /// which joins the list already picked.
    @ViewBuilder private func brandPicker(_ c: Category) -> some View {
        let all = Vibes.brands(c)
        let shown = addedBrands[c, default: []] + (allBrands.contains(c) ? all : Array(all.prefix(12)))
        FlowRow {
            ForEach(shown, id: \.self) { b in
                let on = brands[c, default: []].contains(b)
                Button {
                    if on { brands[c, default: []].remove(b) } else { brands[c, default: []].insert(b) }
                } label: { Pill(text: b, selected: on) }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
            }
            if !allBrands.contains(c) && all.count > 12 {
                Button { withAnimation(.snappy) { _ = allBrands.insert(c) } } label: {
                    Label(String(localized: "\(all.count - 12) more brands"), systemImage: "chevron.down")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .overlay(Capsule().strokeBorder(Theme.line, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                }
                .buttonStyle(.plain)
            }
            if addingBrand != c {
                Button { newBrand = ""; addingBrand = c; brandFocused = true } label: {
                    Label(String(localized: "Add a brand"), systemImage: "plus")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .overlay(Capsule().strokeBorder(Theme.accent.opacity(0.7)))
                }
                .buttonStyle(.plain)
            }
        }
        if addingBrand == c {
            HStack(spacing: 8) {
                TextField(String(localized: "Any brand"), text: $newBrand)
                    .focused($brandFocused).submitLabel(.done).textInputAutocapitalization(.words).autocorrectionDisabled()
                    .onSubmit { addBrand(c) }
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Theme.glass))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.accent.opacity(0.7)))
                    .foregroundStyle(Theme.ink)
                Button(String(localized: "Add")) { addBrand(c) }
                    .font(.subheadline.weight(.semibold)).buttonStyle(.borderedProminent).tint(Theme.accent)
            }
        }
    }

    private func addBrand(_ c: Category) {
        let name = String(newBrand.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
        defer { newBrand = ""; addingBrand = nil; brandFocused = false }
        guard name.count >= 2 else { return }
        // Already on the list (any case): just pick it.
        if let known = (Vibes.brands(c) + addedBrands[c, default: []]).first(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
            brands[c, default: []].insert(known); return
        }
        addedBrands[c, default: []].insert(name, at: 0)
        brands[c, default: []].insert(name)
    }

    // MARK: 2. Your vibe, in plain words (no brand knowledge needed)

    private var vibeStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Your taste").font(.system(size: 30, weight: .heavy)).foregroundStyle(Theme.ink)
            Text("Tap the brands you love and the vibe you're after. New to a brand? Your scouts will tell you about every one they find.")
                .font(.subheadline).foregroundStyle(Theme.muted)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(Category.allCases.filter { picked.contains($0) }) { c in
                        VStack(alignment: .leading, spacing: 8) {
                            Label(c.info.label, systemImage: c.info.symbol)
                                .font(.headline).foregroundStyle(Theme.ink)
                            Text("Brands you like").font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                            brandPicker(c)
                            if let options = Vibes.sizes(c, women: womens.contains(c)) {
                                // Sneaker and clothing scouts only flag what's in stock in your size, so ask here.
                                HStack {
                                    Text(c == .sneakers ? String(localized: "Your shoe size (US)") : String(localized: "Your size")).font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                                    Spacer()
                                    Picker("Fit", selection: Binding(get: { womens.contains(c) }, set: { w in
                                        if w { womens.insert(c) } else { womens.remove(c) }
                                        sizes[c] = nil   // a men's 10 isn't a women's 10
                                    })) {
                                        Text("Men's").tag(false)
                                        Text("Women's").tag(true)
                                    }
                                    .pickerStyle(.segmented).frame(width: 180)
                                }
                                .padding(.top, 4)
                                ScrollView(.horizontal) {
                                    HStack(spacing: 8) {
                                        ForEach(options, id: \.self) { z in
                                            let on = sizes[c] == z
                                            Button { sizes[c] = on ? nil : z } label: { Pill(text: z, selected: on) }
                                                .buttonStyle(.plain)
                                                .accessibilityLabel("Size \(z)")
                                                .accessibilityAddTraits(on ? .isSelected : [])
                                        }
                                    }
                                }
                                .scrollIndicators(.hidden)
                                if sizes[c] == nil {
                                    Text(c == .sneakers ? String(localized: "EU or UK sizing? Put it in your own words on the first screen.") : String(localized: "Pants or a specific fit? Put it in your own words on the first screen."))
                                        .font(.caption2).foregroundStyle(Theme.muted)
                                }
                            }
                            Text(Vibes.question(c)).font(.caption.weight(.semibold)).foregroundStyle(Theme.muted).padding(.top, 4)
                            FlowRow {
                                ForEach(Vibes.options(c), id: \.self) { v in
                                    let on = vibes[c, default: []].contains(v)
                                    Button {
                                        if on { vibes[c, default: []].remove(v) } else { vibes[c, default: []].insert(v) }
                                    } label: { Pill(text: v, selected: on) }
                                        .buttonStyle(.plain)
                                        .accessibilityAddTraits(on ? .isSelected : [])
                                }
                            }
                        }
                    }
                    if picked.contains(where: { $0 != .cars }) {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("How much do you usually spend on one thing?", systemImage: "dollarsign.circle")
                            .font(.headline).foregroundStyle(Theme.ink)
                        FlowRow {
                            ForEach(Vibes.budgets, id: \.label) { b in
                                Button { budget = budget == b.cap ? nil : b.cap } label: { Pill(text: b.label, selected: budget == b.cap) }
                                    .buttonStyle(.plain)
                                    .accessibilityAddTraits(budget == b.cap ? .isSelected : [])
                            }
                        }
                    }
                    }
                }
                .padding(.bottom, 8)
            }
            Button(vibes.values.allSatisfy(\.isEmpty) && brands.values.allSatisfy(\.isEmpty) && budget == nil && sizes.isEmpty ? String(localized: "Skip") : String(localized: "Next")) { startQuiz() }
                .buttonStyle(PrimaryButton())
            Button("Back") { withAnimation { step = 0 } }.font(.footnote).foregroundStyle(Theme.muted).frame(maxWidth: .infinity)
        }
    }

    // MARK: 3. Quick taste check

    /// Custom interests that sit inside a quiz category; the rest (vinyl, kitchen, cameras...) have no quiz items.
    private static let extraCategory: [String: Category] = [
        String(localized: "Home decor"): .furniture, String(localized: "Bags"): .accessories, String(localized: "Jewelry"): .accessories,
        String(localized: "Vintage"): .apparel, String(localized: "Trading cards"): .collectibles, String(localized: "Toys & games"): .collectibles,
    ]

    /// Words in "your own words" that point at a quiz category.
    nonisolated static func categories(in text: String) -> Set<Category> {
        let t = text.lowercased()
        let map: [(Category, [String])] = [
            (.sneakers, ["sneaker", "jordan", "dunk", "yeezy", "new balance", "trainer"]),
            (.apparel, ["tee", "t-shirt", "hoodie", "denim", "jeans", "jacket", "shirt", "knit", "sweater", "pants", "basics", "streetwear", "coat"]),
            (.fragrance, ["fragrance", "perfume", "scent", "cologne", "oud", "parfum"]),
            (.watches, ["watch", "seiko", "rolex", "omega", "chronograph"]),
            (.furniture, ["lamp", "chair", "sofa", "table", "rug", "decor", "furniture", "ceramic", "vase", "shelf", "lighting"]),
            (.accessories, ["bag", "wallet", "sunglasses", "belt", "jewelry", "ring", "necklace"]),
            (.collectibles, ["card", "figure", "lego", "collectible"]),
            (.cars, ["car", "porsche", "bmw", "truck"]),
        ]
        return Set(map.filter { _, words in words.contains { t.contains($0) } }.map(\.0))
    }

    private func startQuiz() {
        withAnimation { step = 2 }
        quizLoading = true
        // Quiz only what they're into: picked categories, custom interests that fit one, and clues in their words.
        // Before, picking only custom interests (or none) gave a random mix from every category: jeans for a lamp hunter.
        var cats = picked.union(extras.compactMap { Self.extraCategory[$0] })
        // Their own words only when they picked nothing: "fishing" plus "a rain jacket" must not turn into a clothing quiz.
        if picked.isEmpty && extras.isEmpty { cats = Self.categories(in: text) }
        let nothingFits = cats.isEmpty && (!extras.isEmpty || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        Task { @MainActor in
            quiz = nothingFits ? [] : await store.tasteQuiz(Array(cats), brands: brands.values.flatMap { Array($0) }, department: department)
            quizIndex = 0
            quizLoading = false
            if quiz.isEmpty { withAnimation { step = 3 } }   // nothing to rate yet: go straight on
        }
    }

    private var tasteCheck: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Quick taste check").font(.system(size: 30, weight: .heavy)).foregroundStyle(Theme.ink)
            Text("Heart what you'd wear or buy, ✕ what you wouldn't. Your scouts start from your answers.")
                .font(.subheadline).foregroundStyle(Theme.muted)
            if quizLoading {
                HStack { Spacer(); ProgressView().tint(Theme.cyan); Spacer() }.frame(maxHeight: .infinity)
            } else if quizIndex < quiz.count {
                let item = quiz[quizIndex]
                VStack(alignment: .leading, spacing: 8) {
                    Plate(item: item, label: item.brand.isEmpty ? item.category.info.label : item.brand, height: 300, lead: true)
                        .id(item.id)
                        .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .opacity))
                    Text(item.title).font(.headline).foregroundStyle(Theme.ink).lineLimit(2)
                    Text([item.priceKnown && item.price > 0 ? item.priceLabel : nil, item.source].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(Theme.muted)
                    if AboutBlock.has(item) { AboutBlock(item: item, lines: 3) }
                }
                Spacer(minLength: 0)
                HStack(spacing: 18) {
                    Button { answer(item, liked: true) } label: {
                        Image(systemName: "heart.fill").font(.title2.weight(.bold)).foregroundStyle(Theme.accentInk)
                            .frame(maxWidth: .infinity).frame(height: 60)
                            .background(Theme.gradient, in: Capsule())
                    }
                    .accessibilityLabel("Love it")
                    Button { answer(item, liked: false) } label: {
                        Image(systemName: "xmark").font(.title2.weight(.bold)).foregroundStyle(Theme.hot)
                            .frame(maxWidth: .infinity).frame(height: 60)
                            .background(Theme.glass, in: Capsule()).overlay(Capsule().strokeBorder(Theme.hot.opacity(0.5)))
                    }
                    .accessibilityLabel("Not for me")
                }
                .buttonStyle(.plain)
                HStack {
                    Text("\(quizIndex + 1) of \(quiz.count)").font(.caption.monospacedDigit()).foregroundStyle(Theme.muted)
                    Spacer()
                    Button("Done") { withAnimation { step = 3 } }.font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent)
                }
            } else {
                Spacer()
                Text(liked.isEmpty ? String(localized: "Got it.") : String(localized: "Nice taste. \(liked.count) noted.")).font(.title3.weight(.bold)).foregroundStyle(Theme.ink)
                Spacer()
                Button("Next") { withAnimation { step = 3 } }.buttonStyle(PrimaryButton())
            }
        }
    }

    private func answer(_ item: Item, liked like: Bool) {
        store.rateInQuiz(item, liked: like)
        let name = [item.brand, item.title.hasPrefix(item.brand) ? String(item.title.dropFirst(item.brand.count)).trimmingCharacters(in: .whitespaces) : item.title]
            .filter { !$0.isEmpty }.joined(separator: " ")
        if like { liked.append(name) } else { passed.append(name) }
        withAnimation(.snappy) {
            quizIndex += 1
            if quizIndex >= quiz.count { step = 3 }
        }
    }

    // MARK: 4. Photos (optional)

    private var photoStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("Got photos of things you love?").font(.system(size: 30, weight: .heavy)).foregroundStyle(Theme.ink)
            }
            Tag(text: String(localized: "Optional"), tint: Theme.muted)
            Text("Add up to 3 screenshots or photos of pieces you own or want and your scouts read your taste from them. No photos? Skip it.")
                .font(.subheadline).foregroundStyle(Theme.muted)
            HStack(spacing: 10) {
                ForEach(0..<3, id: \.self) { i in
                    Button { tileMenu = i } label: {
                        ZStack {
                            RoundedRectangle(cornerRadius: 16).fill(Theme.glass)
                            if i < photos.count {
                                Image(uiImage: photos[i]).resizable().scaledToFill()
                            } else {
                                VStack(spacing: 4) {
                                    Image(systemName: i == photos.count ? "camera.fill" : "plus").font(.title3)
                                    if i == photos.count { Text("Add").font(.caption2.weight(.semibold)) }
                                }
                                .foregroundStyle(i == photos.count ? Theme.accent : Theme.muted)
                            }
                        }
                        .frame(maxWidth: .infinity).frame(height: 110)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(i == photos.count ? Theme.accent.opacity(0.5) : Theme.line))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(i < photos.count ? "Photo \(i + 1)" : String(localized: "Add a photo"))
                }
            }
            .confirmationDialog("Photo", isPresented: Binding(get: { tileMenu != nil }, set: { if !$0 { tileMenu = nil } }), titleVisibility: .hidden) {
                let i = tileMenu ?? 0
                if CameraPicker.available {
                    Button(i < photos.count ? String(localized: "Retake photo") : String(localized: "Take a photo")) { replacing = i < photos.count ? i : nil; showCamera = true }
                }
                Button(i < photos.count ? String(localized: "Replace from library") : String(localized: "Choose from library")) { replacing = i < photos.count ? i : nil; showLibrary = true }
                if i < photos.count { Button("Remove", role: .destructive) { photos.remove(at: i) } }
            }
            .fullScreenCover(isPresented: $showCamera) {
                CameraPicker { img in addPhoto(img) }.ignoresSafeArea()
            }
            .photosPicker(isPresented: $showLibrary, selection: $pickerItems, maxSelectionCount: replacing == nil ? max(1, 3 - photos.count) : 1,
                          matching: .images, photoLibrary: .shared())
            Spacer()
            if working {
                HStack { Spacer(); ProgressView().tint(Theme.cyan); Text("Building your scouts…").foregroundStyle(Theme.muted); Spacer() }
            } else {
                Button(photos.isEmpty ? String(localized: "Skip and build my scouts") : String(localized: "Build my scouts with these")) { build() }.buttonStyle(PrimaryButton())
                if !photos.isEmpty {
                    Button("Build without photos") { photos = []; pickerItems = []; build() }
                        .font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent).frame(maxWidth: .infinity)
                }
                Button("Back") { withAnimation { step = 0 } }.font(.footnote).foregroundStyle(Theme.muted).frame(maxWidth: .infinity)
            }
        }
    }

    /// Fills the next empty tile, or replaces the one being changed.
    private func addPhoto(_ img: UIImage) {
        let small = PhotoTaste.normalized(img, maxSide: 1400)
        if let r = replacing, r < photos.count { photos[r] = small; replacing = nil }
        else if photos.count < 3 { photos.append(small) }
    }

    private func build() {
        working = true
        Task { @MainActor in
            let ids = await store.onboard(categories: Array(picked), text: text.trimmingCharacters(in: .whitespacesAndNewlines), photos: photos,
                                          descriptions: descriptions,
                                          liked: liked, passed: passed,
                                          vibes: vibes.mapValues { Array($0) }, budget: budget.flatMap { $0 > 0 ? $0 : nil },
                                          brands: brands.mapValues { Array($0) }, interests: Array(extras),
                                          sizes: Dictionary(uniqueKeysWithValues: sizes.map { ($0.key, Vibes.sizeValue($0.key, $0.value, women: womens.contains($0.key))) }),
                                          department: department)
            working = false
            made = ids.count
            // On to "Your scouts are hunting" first: asking iOS for the notification setting can stall, and setup
            // must never sit on the photos step after the scouts are built.
            withAnimation { step = 4 }
            Task { pushOn = await store.pushAllowed }
            Task { await store.loadForYou() }
            Task { await store.loadProProducts() }
            watchFirstHunt()
        }
    }

    // MARK: 5. The first hunt, live

    private var firstHunt: some View {
        let newest = store.state.finds.filter { $0.status == .open }.sorted { $0.foundAt > $1.foundAt }.prefix(3)
        return VStack(alignment: .leading, spacing: 14) {
            Text(newest.isEmpty ? String(localized: "Your scouts are hunting") : String(localized: "First finds are in")).font(.system(size: 30, weight: .heavy)).foregroundStyle(Theme.ink)
            Text(made > 0 ? String(localized: "They're searching stores, resale sites and small shops for you right now.")
                          : String(localized: "Tell Baget what you're hunting on Today and a scout starts right away."))
                .font(.subheadline).foregroundStyle(Theme.muted)
            ViewThatFits(in: .vertical) {
                scoutList
                ScrollView { scoutList }.scrollIndicators(.hidden)
            }
            if made > 0 { whatsNext }
            if made > 0, store.isCloud, !store.isPro, let t = store.proTrial { trialCard(t) }
            if !newest.isEmpty {
                HStack(spacing: 8) {
                    ForEach(Array(newest)) { f in if let item = Catalog.item(f.itemID) { ProductThumb(item: item, size: 70) } }
                }
                .transition(.opacity.combined(with: .scale))
            }
            Spacer()
            if store.isCloud && !pushOn {
                Button {
                    Task { @MainActor in
                        await store.registerForPush()
                        pushOn = await store.pushAllowed
                    }
                } label: { Label("Text me when they find something", systemImage: "bell.badge.fill") }
                    .buttonStyle(PrimaryButton())
                Text("Like a friend texting you a photo of the thing. You choose how often in Settings.")
                    .font(.caption).foregroundStyle(Theme.muted).frame(maxWidth: .infinity)
                Button(newest.isEmpty ? String(localized: "Not now, show me Today") : String(localized: "Not now, see my finds")) { finish() }
                    .font(.footnote).foregroundStyle(Theme.muted).frame(maxWidth: .infinity)
            } else {
                if pushOn { Label("Texts are on", systemImage: "checkmark.circle.fill").font(.footnote).foregroundStyle(Theme.green) }
                Button(newest.isEmpty ? String(localized: "Show me Today") : String(localized: "See my finds")) { finish() }.buttonStyle(PrimaryButton())
            }
        }
    }

    private var scoutList: some View {
        VStack(spacing: 8) {
            ForEach(store.state.agents) { a in
                    let n = store.state.finds.filter { $0.agentID == a.id }.count
                    HStack(spacing: 10) {
                        AgentAvatarView(agent: a, size: 32)
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 6) {
                                Text(a.name).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                                FocusTag(specific: a.isSpecific)
                            }
                            (Text(n > 0 ? "Found \(n)" : String(localized: "Searching")).foregroundStyle(n > 0 ? Theme.green : Theme.cyan)
                             + Text(" · \(Self.hunting(a))").foregroundStyle(Theme.muted))
                                .font(.caption).lineLimit(1)
                        }
                        Spacer()
                        if n > 0 { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.green) }
                        else { ProgressView().controlSize(.small).tint(Theme.cyan) }
                    }
                    .padding(10)
                    .background(Theme.glass, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }
    }

    /// What a scout hunts, in a few words: its brands, then its style ("Orvis, Sage · fly rods, waders").
    static func hunting(_ a: Agent) -> String {
        let makers = a.style.makers.prefix(3).map(\.brandCased).joined(separator: ", ")
        let style = (a.style.traits.isEmpty ? a.keywords : a.style.traits).prefix(2).joined(separator: ", ")
        let line = [makers, style].filter { !$0.isEmpty }.joined(separator: " · ")
        return line.isEmpty ? a.mission.label.lowercased() : line
    }

    /// End of setup: the free trial, for people who can still take it.
    private func trialCard(_ t: String) -> some View {
        Button { router.paywallFrom = "setup"; showPro = true } label: {
            HStack(spacing: 12) {
                Image(systemName: "bolt.fill").font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.accentInk)
                    .frame(width: 34, height: 34).background(Theme.gradient, in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text("Try Pro free for \(AppStore.spoken(t))").font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink)
                    Text("Up to 5 scouts, hunting every 6 hours and twice as deep").font(.caption).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Theme.accent)
            }
            .padding(12)
            .background(Theme.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.accent.opacity(0.4)))
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $showPro) {
            PaywallView().environment(store).environment(Router())
                .preferredColorScheme(.dark).presentationBackground(Theme.panel)
        }
    }

    /// What happens from here, so the wait for the first finds feels like part of the plan.
    private var whatsNext: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("WHAT HAPPENS NEXT").font(.system(size: 10, weight: .semibold)).tracking(1).foregroundStyle(Theme.muted)
            nextRow("clock", String(localized: "First finds land in a few minutes, right in Finds"))
            nextRow("arrow.triangle.2.circlepath", store.isPro ? String(localized: "Then they hunt every 6 hours, around the clock") : String(localized: "Then they hunt every day and keep your finds fresh"))
            nextRow("heart", String(localized: "Like or pass what they bring, and they learn your taste fast"))
            nextRow("pencil", String(localized: "Change any scout any time: tell it more, add a brand or size, or start over. Scouts, then ••• on any scout"))
            nextRow("scope", String(localized: "Hunting one specific thing? Send a specific scout from Today any time"))
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.glass, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func nextRow(_ icon: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: icon).font(.caption).foregroundStyle(Theme.accent).frame(width: 16)
            Text(text).font(.footnote).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Checks for the first finds every few seconds while this screen is up (up to 3 minutes).
    private func watchFirstHunt() {
        guard store.isCloud, !watching else { return }
        watching = true
        Task { @MainActor in
            for _ in 0..<22 {
                try? await Task.sleep(for: .seconds(8))
                guard step == 4, !onboarded else { break }
                await store.pull()
                if store.state.finds.contains(where: { $0.status == .open }) && store.state.agents.allSatisfy({ a in store.state.finds.contains { $0.agentID == a.id } }) { break }
            }
            watching = false
        }
    }

    private func finish() {
        onboarded = true
        dismiss()
    }
}

/// Setup's "in your own words" box, full height so a long description stays readable while you type.
private struct OwnWordsEditor: View {
    @Binding var text: String
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 10) {
                Text("Your taste: styles, brands, colors, materials, sizes, your budget, what you use it for and what you don't like.")
                    .font(.subheadline).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                ZStack(alignment: .topLeading) {
                    if text.isEmpty {
                        Text("e.g. Indie citrus perfumes, nothing too sweet. Also into fly fishing gear for trout, mostly Orvis and Simms.")
                            .font(.body).foregroundStyle(Theme.muted.opacity(0.7))
                            .padding(.horizontal, 5).padding(.vertical, 8)
                            .allowsHitTesting(false)
                    }
                    TextEditor(text: $text)
                        .font(.body).foregroundStyle(Theme.ink)
                        .scrollContentBackground(.hidden)
                        .focused($focused)
                }
                .padding(8)
                .frame(maxHeight: .infinity)
                .background(Theme.bg.opacity(0.6), in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.line))
                Text("\(text.count)/1200").font(.caption2).foregroundStyle(Theme.muted).frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(16)
            .navigationTitle("In your own words")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done", systemImage: "checkmark") { dismiss() }.labelStyle(DuoBarLabel()).bold() } }
            .onChange(of: text) { _, t in if t.count > 1200 { text = String(t.prefix(1200)) } }
            .onAppear { focused = true }
        }
        .preferredColorScheme(.dark)
    }
}
