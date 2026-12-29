import Foundation

extension Int {
    /// Int(Double) traps on NaN or infinity (for example 0 / 0 when a price is unknown). This never does.
    init(safe d: Double) {
        self = d.isFinite ? Int(Swift.max(Swift.min(d, 1e12), -1e12)) : 0
    }
}

// MARK: - Text helpers

enum TextMatch {
    static let stopWords: Set<String> = ["the", "and", "for", "any", "all", "with", "new", "old", "from", "that", "stuff", "things"]

    /// Lowercased, accent-free, trimmed ("Stüssy" -> "stussy").
    static func norm(_ s: String) -> String {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .lowercased()
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Either string contains the other ("rose" ~ "turkish rose").
    static func loose(_ a: String, _ b: String) -> Bool {
        let x = norm(a), y = norm(b)
        guard !x.isEmpty, !y.isEmpty else { return false }
        return x.contains(y) || y.contains(x)
    }

    /// A product's style tag matches a scout's style only if it says at least as much (every word of "bitty pop" in it):
    /// a record's genre "pop" is not a Funko "bitty pop".
    /// A real style word ("kool grey", "true retro"), not a store's internal tag ("filter-gender_men", "brand_nike jordan").
    static func realTrait(_ t: String) -> Bool {
        let s = t.trimmingCharacters(in: .whitespaces)
        guard (2...30).contains(s.count), s.rangeOfCharacter(from: CharacterSet(charactersIn: "_:=|")) == nil,
              !s.allSatisfy(\.isNumber) else { return false }
        return s.range(of: #"^(dev|filter|seg|alttext|attribute|category|department|color|colour|brand|collection|drop|tag|type|size|gender|style|sku|season|swatch|[a-z])-"#,
                       options: [.regularExpression, .caseInsensitive]) == nil
    }

    /// True of a whole category ("men's", "eau de parfum", "low top sneakers") or a store's own label ("all amber",
    /// "1.67 oz", "sealed box"): not a taste, so scouts never learn it or say it.
    static func notATaste(_ t: String) -> Bool {
        let s = t.trimmingCharacters(in: .whitespaces).lowercased()
        return categoryWords.contains(s)
            || s.range(of: #"^(#.*|all .*|final ?sale|(sealed|original|new sealed) box|[0-9]+([.][0-9]+)? ?(fl ?)?(oz|ml))$"#, options: .regularExpression) != nil
    }
    private static let categoryWords: Set<String> = ["perfume", "perfumes", "perfume & cologne", "cologne", "colognes", "parfum", "fragrance", "fragrances",
        "eau de parfum", "eau de toilette", "edp", "edt", "men", "mens", "men's", "women", "womens", "women's", "unisex", "adult", "footwear", "shoe", "shoes",
        "sneaker", "sneakers", "low top sneaker", "low top sneakers", "high top sneakers", "clothing", "clothes", "apparel", "accessories", "watch", "watches",
        "primary", "inventory", "lifestyle", "top rated", "new release"]

    static func traitMatch(_ scoutTrait: String, _ productTrait: String) -> Bool {
        let need = words(scoutTrait), have = Set(words(productTrait))
        return !need.isEmpty && need.allSatisfy { have.contains($0) }
    }

    /// Meaningful words of a query, with a trailing plural "s" dropped.
    static func words(_ q: String) -> [String] {
        norm(q).components(separatedBy: CharacterSet(charactersIn: " ,"))
            .filter { $0.count > 1 && !stopWords.contains($0) }
            .map { $0.hasSuffix("s") && $0.count > 2 ? String($0.dropLast()) : $0 }
    }

    /// Words that say little about what someone wants (colors, sizes, conditions): they can't carry a match alone.
    static let generic: Set<String> = Set(["black", "white", "red", "blue", "green", "grey", "gray", "brown", "pink", "purple", "orange", "yellow",
        "gold", "silver", "beige", "cream", "tan", "navy", "dark", "light", "new", "used", "vintage", "rare", "cheap", "best", "good", "nice",
        "small", "large", "big", "mini", "size", "men", "women", "mens", "womens", "man", "woman", "kid", "kids", "pair", "set", "deal", "sale",
        "find", "finds", "classic", "original", "authentic", "limited", "edition", "style", "look", "like", "cool"]
        .map { $0.hasSuffix("s") && $0.count > 2 ? String($0.dropLast()) : $0 })

    /// A typed-in mission covers a product only when its distinctive words are in it, whole words only: both for a one-
    /// or two-word mission ("Dior glasses"), at least two for longer ones.
    private static func tokens(_ s: String) -> [String] {
        words(norm(s).map { $0.isLetter || $0.isNumber || $0 == "." ? String($0) : " " }.joined())
    }

    static func missionCovers(_ mission: String, _ hay: String) -> Bool {
        let all = tokens(mission)
        let sig = all.filter { !generic.contains($0) }
        let use = sig.isEmpty ? all : sig
        guard !use.isEmpty else { return false }
        let have = Set(tokens(hay))
        return use.filter { have.contains($0) }.count >= min(use.count, 2)
    }

    static func list(_ s: String) -> [String] {
        s.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    static func haystack(_ item: Item) -> String {
        norm(([item.title, item.brand, item.category.info.label, item.creator ?? ""] + item.traits + item.tags).joined(separator: " "))
    }

    /// Every word of the query appears somewhere in the listing.
    static func matches(_ item: Item, query: String) -> Bool {
        let ws = words(query)
        guard !ws.isEmpty else { return false }
        let hay = haystack(item)
        return ws.allSatisfy { hay.contains($0) }
    }
}

// MARK: - Sizes

enum Sizes {
    static let tops = ["XS", "S", "M", "L", "XL", "XXL"]
    static let euToUSMen: [Double: Double] = [36: 4, 36.5: 4.5, 37.5: 5, 38: 5.5, 38.5: 6, 39: 6.5, 40: 7, 40.5: 7.5, 41: 8, 42: 8.5,
                                              42.5: 9, 43: 9.5, 44: 10, 44.5: 10.5, 45: 11, 45.5: 11.5, 46: 12, 47: 12.5,
                                              47.5: 13, 48: 13.5, 48.5: 14, 49: 15]

    /// Converts "US M 10.5", "US W 12", "UK 9.5" or "EU 44.5" to US men's.
    static func shoeUS(_ s: String) -> Double? {
        let up = s.uppercased()
        let numbers = up.components(separatedBy: CharacterSet(charactersIn: "0123456789.").inverted).compactMap { Double($0) }
        guard let n = numbers.first else { return nil }
        if up.contains("EU") { return euToUSMen[n] }
        if up.contains("UK") { return n + 1 }
        let tokens = up.components(separatedBy: CharacterSet.letters.inverted)
        if tokens.contains("W") || up.contains("WOMEN") || up.contains("WMNS") { return n - 1.5 }
        return n
    }

    static func topSize(_ s: String) -> String? {
        let tokens = s.uppercased().replacingOccurrences(of: "2XL", with: "XXL")
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
        return tokens.first { ["XXS", "XS", "S", "M", "L", "XL", "XXL"].contains($0) }
    }

    static func hasPants(_ s: String) -> Bool {
        s.range(of: #"\d+\s*[xX]\s*\d+"#, options: .regularExpression) != nil
    }

    static func required(_ a: Agent) -> Bool { a.mission.category?.info.sizeRequired ?? false }

    static func has(_ a: Agent) -> Bool {
        switch a.mission.category {
        case .sneakers?: return shoeUS(a.size) != nil
        case .apparel?: return topSize(a.size) != nil || hasPants(a.size)
        default: return true
        }
    }

    /// true = in stock in your size, false = not, nil = sizes don't apply.
    static func fit(_ a: Agent, _ item: Item) -> Bool? {
        switch item.category {
        case .sneakers:
            guard let stock = item.shoeSizes, let u = shoeUS(a.size) else { return nil }
            return stock.contains(u)
        case .apparel:
            guard let stock = item.topSizes, let t = topSize(a.size) else { return nil }
            return stock.contains(t)
        default:
            return nil
        }
    }

    static func display(_ d: Double) -> String {
        d.truncatingRemainder(dividingBy: 1) == 0 ? String(Int(d)) : String(d)
    }
}

// MARK: - Matching

struct Match: Hashable {
    var score: Int
    var why: [String]
    var notInSize: Bool = false
}

enum Matcher {
    static func covers(_ a: Agent, _ item: Item) -> Bool {
        switch a.mission {
        case .category(let c): return c == item.category
        case .custom(let text): return TextMatch.missionCovers(text, TextMatch.haystack(item))
        }
    }

    /// How well the agent knows the shopper, 0-100.
    static func intel(_ a: Agent) -> Int {
        var k = 26
        k += min(a.keywords.count, 5) * 6
        k += (!a.size.isEmpty || !a.mission.info.sizeRequired) ? 10 : 0
        k += min(a.style.traits.count, 5) * 6
        k += min(a.style.makers.count, 3) * 5
        k += min(a.style.creators.count, 2) * 5
        return min(100, k)
    }

    static func match(_ a: Agent, _ item: Item) -> Match? {
        guard covers(a, item) else { return nil }
        if Sizes.required(a) && !Sizes.has(a) { return nil }           // no size, no hunting
        let fit = Sizes.fit(a, item)
        if fit == false { return Match(score: 0, why: [String(localized: "Not in stock in your size (\(a.size))")], notInSize: true) }

        let info = item.category.info
        var why: [String] = []
        var pts = 0.0
        let hay = TextMatch.norm(([item.title, item.brand] + item.tags + item.traits).joined(separator: " "))
        let hits = a.keywords.filter { !$0.isEmpty && hay.contains(TextMatch.norm($0)) }
        if !hits.isEmpty { pts += Double(hits.count * 12); why.append(String(localized: "Matches your keywords: \(hits.prefix(3).joined(separator: ", "))")) }
        if a.style.makers.contains(where: { TextMatch.loose($0, item.brand) }) {
            pts += 20; why.append(String(localized: "From \(item.brand), a \(info.makerNoun) you like"))
        }
        if let c = item.creator, a.style.creators.contains(where: { TextMatch.loose($0, c) }) {
            pts += 18; why.append(String(localized: "\(info.creatorVerb) \(c), \(info.creatorNoun) you follow"))
        }
        let shared = a.style.traits.filter(TextMatch.realTrait).filter { t in item.traits.contains { TextMatch.realTrait($0) && TextMatch.traitMatch(t, $0) } }
        if !shared.isEmpty {
            pts += Double(shared.count * 9)
            let photoTags = Set(a.tasteBoard.flatMap { $0.tags.map(TextMatch.norm) })
            let fromPhotos = shared.filter { photoTags.contains(TextMatch.norm($0)) }
            let fromBrief = shared.filter { !photoTags.contains(TextMatch.norm($0)) }
            if !fromBrief.isEmpty { why.append(String(localized: "Shares your \(fromBrief.joined(separator: ", ")) \(info.traitNoun)")) }
            if !fromPhotos.isEmpty { why.append(String(localized: "Like your taste photos: \(fromPhotos.joined(separator: ", "))")) }
        }
        if case .custom(let text) = a.mission, why.isEmpty { pts += 14; why.append(String(localized: "Fits your mission: \(text)")) }

        // What the agent learned from your buys and passes
        let keys = item.traits + [item.brand]
        let liked = keys.filter { (a.learned[TextMatch.norm($0)] ?? 0) > 0 }
        let disliked = keys.filter { (a.learned[TextMatch.norm($0)] ?? 0) < 0 }
        if !liked.isEmpty {
            pts += Double(liked.reduce(0) { $0 + min(3, a.learned[TextMatch.norm($1)] ?? 0) * 6 })
            why.append(String(localized: "You've gone for \(liked.prefix(3).joined(separator: ", ")) before"))
        }
        if !disliked.isEmpty {
            pts += Double(disliked.reduce(0) { $0 + max(-3, a.learned[TextMatch.norm($1)] ?? 0) * 8 })
            why.append(String(localized: "Heads up: you passed on \(disliked.prefix(2).joined(separator: ", ")) before"))
        }

        let intelBoost = Double(intel(a))
        if fit == true { why.append(String(localized: "In stock in your size, \(a.size)")) }
        if why.isEmpty || (why.count == 1 && fit == true) {
            // A scout with specific taste doesn't get whatever else shares the category (records for a Funko scout).
            if a.keywords.filter({ !$0.isEmpty }).count + a.style.makers.count + a.style.traits.count >= 3 { return nil }
            return Match(score: Int(safe: (28 + intelBoost * 0.12).rounded()), why: [String(localized: "Broad mission match only")] + why)
        }
        let s = Int(safe: (35 + pts * 0.55 + intelBoost * 0.1).rounded())
        return Match(score: max(5, min(98, s)), why: why)
    }
}

// MARK: - Money and dates

enum Fmt {
    static func money(_ v: Double) -> String {
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.currencyCode = "USD"
        f.maximumFractionDigits = 0
        return f.string(from: NSNumber(value: v)) ?? "$\(Int(v))"
    }

    static func monthKey(_ d: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month], from: d)
        return String(format: "%04d-%02d", c.year ?? 0, c.month ?? 0)
    }

    static func ago(_ d: Date) -> String {
        let m = Int(Date.now.timeIntervalSince(d) / 60)
        if m < 1 { return "now" }
        if m < 60 { return String(localized: "\(m)m") }
        if m < 1440 { return String(localized: "\(m / 60)h") }
        return String(localized: "\(m / 1440)d")
    }
}

// MARK: - Friend-style texts

enum FriendVoice {
    static func line(agent a: Agent, kind: NoteKind, item: Item?, extra: String = "",
                     when: String = "") -> String {
        let t = item?.title ?? ""
        let src = item?.source ?? ""
        let price = item.map { Fmt.money($0.price) } ?? ""
        let pct = item.map { Int(safe: ((1 - $0.price / max($0.market, 1)) * 100).rounded()) } ?? 0
        let market = item.map { Fmt.money($0.market) } ?? ""

        switch (kind, a.voice) {
        case (.release, .hype): return String(localized: "The \(t) drops \(when) at \(src). Want a text when it does?")
        case (.release, .chill): return String(localized: "The \(t) drops \(when) at \(src). Want a text when it does?")
        case (.release, .straight): return String(localized: "\(t) releases \(when) at \(src), \(price).")

        case (.available, .hype): return String(localized: "The \(t) is up right now at \(src) for \(price). Go look!")
        case (.available, .chill): return String(localized: "Spotted the \(t), \(price) at \(src).")
        case (.available, .straight): return String(localized: "\(t) is available at \(src) for \(price).\(extra.isEmpty ? "" : " \(extra)% match.")")

        case (.steal, .hype): return String(localized: "Okay this is a steal: the \(t) is \(price), about \(pct)% under what it trades for. Don't sleep on it.")
        case (.steal, .chill): return String(localized: "The \(t) is going for \(price), roughly \(pct)% under market. Worth a look if you still want one.")
        case (.steal, .straight): return String(localized: "\(t): asking \(price), market \(market). About \(pct)% under.")

        case (.watch, .hype): return String(localized: "Ugh, the \(t) sold out before I could get to it. I'm camped out for the restock.")
        case (.watch, .chill): return String(localized: "The \(t) is sold out right now. I'll keep watching and tell you the second it's back.")
        case (.watch, .straight): return String(localized: "\(t) is sold out. Restock watch is on.")

        case (.restock, .hype): return String(localized: "IT'S BACK. The \(t) just restocked at \(src). Want me to grab it before it's gone again?")
        case (.restock, .chill): return String(localized: "Good news, the \(t) is back in stock at \(src). Want it?")
        case (.restock, .straight): return String(localized: "Restock: \(t) at \(src), \(price). Tap to review checkout.")

        case (.bought, .hype): return String(localized: "Done! Grabbed the \(t) for \(price). It's in your Finds.")
        case (.bought, .chill): return String(localized: "Got it for you: the \(t), \(price). It's in your Finds.")
        case (.bought, .straight): return String(localized: "Purchased \(t) for \(price). It's in your Finds.")

        case (.budget, _): return String(localized: "Still hunting for you.")

        case (.learned, .hype): return String(localized: "Noted. More \(extra) coming up.")
        case (.learned, .chill): return String(localized: "Noted. More \(extra) coming up.")
        case (.learned, .straight): return String(localized: "Profile updated: added \(extra).")

        case (.friend, _): return extra
        case (.digest, _): return extra.isEmpty ? String(localized: "Today's Drop is ready: your scouts' best picks.") : extra
        case (.drop, _): return String(localized: "Price drop: the \(t) is now \(price) at \(src).")
        case (.feedback, _): return extra
        case (.reminder, _): return String(localized: "Reminder: the \(t) releases \(when) at \(src).")
        }
    }

    /// The item's own trait that matches your profile, so the text names something real about it.
    static func hookFor(_ a: Agent, _ item: Item) -> String {
        if let t = item.traits.first(where: { x in a.style.traits.contains { TextMatch.traitMatch($0, x) } }) { return t }
        if a.style.makers.contains(where: { TextMatch.loose($0, item.brand) }) { return item.brand }
        return item.traits.first ?? item.brand
    }
}

extension Agent {
    /// Whether a word (already normalized) is part of what the person asked this scout for: on its lists, or in what they typed.
    func askedFor(_ n: String) -> Bool {
        var said = keywords + style.traits + style.makers
        if case .custom(let text) = mission { said.append(text) }
        func plain(_ s: String) -> String { " " + TextMatch.norm(s).split { !$0.isLetter && !$0.isNumber }.joined(separator: " ") + " " }
        return !n.isEmpty && said.contains { plain($0).contains(plain(n)) }
    }
}
