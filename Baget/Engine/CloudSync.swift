import Foundation
import UIKit
import UserNotifications

// MARK: - Rows as the server sends them (snake_case keys are converted automatically)

struct ListingRow: Decodable {
    let id: String
    let title: String
    let brand: String
    let category: String
    let sku: String
    let price: Double?
    let market: Double?
    let source: String
    let url: String?
    let imageUrl: String?
    let dropAt: Date?
    let soldOut: Bool
    let creator: String?
    let traits: [String]
    let tags: [String]
    let sizesInStock: [String]?
    let firstSeenAt: Date?
    let offers: [Offer]?
    let lowPrice: Double?
    let lowStore: String?
    let about: String?
    let brandAbout: String?
    var origPrice: Double? = nil
    var origCurrency: String? = nil
    var stockSeenAt: Date? = nil

    var item: Item {
        let cat = Category(rawValue: category) ?? .other
        let sizes = sizesInStock ?? []
        return Item(id: id, title: title, brand: brand, category: cat, sku: sku, price: price ?? 0, market: market ?? price ?? 0,
                    source: source, dropOffset: 0, soldOutAtStart: soldOut, creator: creator, traits: traits, tags: tags,
                    shoeSizes: cat == .sneakers && !sizes.isEmpty ? sizes.compactMap(Sizes.shoeUS) : nil,
                    topSizes: cat == .apparel && !sizes.isEmpty ? sizes.compactMap(Sizes.topSize) : nil,
                    url: url, imageURL: imageUrl, dropAt: dropAt, firstSeen: firstSeenAt, priceKnown: price != nil, isSample: false,
                    offers: offers, lowPrice: lowPrice, lowStore: lowStore, about: about, brandAbout: brandAbout, origPrice: origPrice, origCurrency: origCurrency,
                    stockSeenAt: stockSeenAt)
    }
}

struct AgentRow: Decodable {
    let id: String
    let name: String
    let missionCategory: String?
    let missionCustom: String?
    let keywords: [String]
    let traits: [String]
    let makers: [String]
    let creators: [String]
    let size: String
    let mode: String
    let voice: String
    let learned: [String: Int]
    let priceNote: Double
    let icon: IconRow?
    let paused: Bool?
    let alerts: String?
    let focus: String?
}

struct FriendIconRow: Decodable { let friendId: String; let icon: IconRow; let ring: String?; let palette: [String]? }

/// An icon as stored in jsonb. Empty ({}) means the default.
struct IconRow: Decodable {
    let style: String?
    let emoji: String?
    let color: Int?
    let photoID: String?
    let glyph: String?

    var avatar: Avatar? {
        guard let s = style, let st = Avatar.Style(rawValue: s) else { return nil }
        var a = Avatar()
        a.style = st
        if let emoji { a.emoji = emoji }
        if let color { a.color = color }
        a.photoID = photoID
        a.glyph = glyph
        return a
    }
}

struct TastePhotoRow: Decodable {
    let id: String
    let agentId: String
    let storagePath: String
    let tags: [String]
    let summary: String
    let createdAt: Date
}

struct FindRow: Decodable {
    let id: String
    let listingId: String
    let agentId: String?
    let score: Int
    let why: [String]
    let status: String
    let passReason: String?
    let watching: Bool
    let createdAt: Date
    let listing: ListingRow?
}

struct PurchaseRow: Decodable {
    let id: String
    let listingId: String?
    let agentId: String?
    let agentName: String
    let title: String
    let amount: Double
    let category: String
    let purchasedAt: Date
}

struct ReminderRow: Decodable {
    let listingId: String
    let remindAt: Date
    let offsetMinutes: Int?
}

struct NoteRow: Decodable {
    let id: String
    let agentId: String?
    let friendId: String?
    let senderName: String
    let kind: String
    let body: String
    let findId: String?
    let read: Bool
    let heldForMorning: Bool
    let createdAt: Date
}

struct FriendRow: Decodable {
    let friendshipId: String
    let friendId: String
    let handle: String
    let displayName: String
    let status: String
    let direction: String
    let hunts: [String]
    let likes: [String]
}

struct SuggestionRow: Decodable {
    let id: String
    let shareId: String?
    let fromUser: String
    let listingId: String
    let note: String
    let status: String
    let createdAt: Date
    let listing: ListingRow?
}

struct ReplyRow: Decodable {
    let fromUser: String
    let body: String
    let createdAt: Date
}

struct ShareRow: Decodable {
    let id: String
    let listingId: String
    let toUsers: [String]
    let note: String
    let isSuggestion: Bool
    let createdAt: Date
    let listing: ListingRow?
    let replies: [ReplyRow]?
}

/// The app's settings as kept on the server (profiles.settings).
struct SettingsBlob: Codable {
    var sweepMinutes: Int?
    var quietHours: Bool?
    var groups: [String]?
    var liveTabs: [LiveTab]?
    var avatar: Avatar?
    var pushLevel: String?
    var huntStart: Int?
    /// The app's language ("en", "es", "fr", "ko"), so scouts text and chat in it.
    var lang: String?
}

enum AppLanguage {
    /// "en", "es", "zh-Hans", "fil"… (Chinese keeps its script: Simplified and Traditional read differently).
    static var code: String { Bundle.main.preferredLocalizations.first ?? "en" }
}

private struct SweepReply: Decodable { let swept: Int?; let found: Int?; let message: String? }
private struct ChatReply: Decodable {
    struct Action: Decodable { let type: String; let findId: String?; let title: String? }
    let reply: String
    let actions: [Action]
}
private struct PhotoReply: Decodable { let summary: String; let traits: [String]; let makers: [String]; let creators: [String] }
private struct FriendResult: Decodable { let status: String }

// MARK: - Sync

extension AppStore {
    var api: Backend { Backend.shared }

    /// Signed in and this saved state belongs to the signed-in account.
    var isCloud: Bool { api.isSignedIn && state.accountID == api.userID && state.accountID != nil }

    /// Runs a server write in the background. On failure, says so and re-syncs so the screen shows the truth.
    func push(_ work: @escaping @MainActor (Backend) async throws -> Void) {
        guard isCloud else { return }
        Task { @MainActor in
            do { try await work(self.api) } catch {
                self.syncProblem = (error as? LocalizedError)?.errorDescription ?? String(localized: "Couldn't save that. Check your connection.")
                await self.pull()
            }
        }
    }

    // MARK: Sign in / out

    func didSignIn(fullName: String?) async {
        guard let uid = api.userID else { return }
        state = AppState()
        clearFeeds()
        state.accountID = uid
        Catalog.cloud = [:]
        Catalog.useCloud = true
        // The blank settings above are only a placeholder until pull() loads the account's own; never send them to the
        // server (that reset everyone's icon, hunting window and notification choices at each sign-in).
        lastSettingsSnapshot = settingsSnapshot()
        save()
        if let name = fullName?.trimmingCharacters(in: .whitespaces), !name.isEmpty {
            try? await api.update("profiles", "id=eq.\(uid)", ["display_name": String(name.prefix(60))])
        }
        try? await api.update("profiles", "id=eq.\(uid)", ["tz": TimeZone.current.identifier])
        await pull()
        // A new account (no scouts yet) always gets setup, even if this phone finished setup for an earlier account.
        if state.agents.isEmpty, state.lastSynced != nil { UserDefaults.standard.set(false, forKey: "baget.onboarded") }
        Analytics.track(.signedIn, ["newAccount": state.agents.isEmpty])
        // Don't pop the system prompt the moment someone signs up: setup asks at the end, with a reason.
        await registerForPushIfAsked()
    }

    func signOut() async {
        if let token = UserDefaults.standard.string(forKey: "baget.deviceToken") {
            try? await api.rpcVoid("unregister_device", ["p_token": token])
        }
        await api.signOut()
        isAdmin = false
        plan = nil
        resetToWelcome()
    }

    func deleteAccount() async throws {
        struct Deleted: Decodable { let deleted: Bool }
        let _: Deleted = try await api.function("delete-account", [:])
        api.forgetSession()
        resetToWelcome()
    }

    func resetToWelcome() {
        // Signed out or deleted: the next account on this phone starts with setup.
        UserDefaults.standard.set(false, forKey: "baget.onboarded")
        state = AppState()
        clearFeeds()
        Catalog.cloud = [:]
        Catalog.useCloud = false
        save()
    }

    /// For You and Trending belong to whoever was using the app: the sample tour or the last account. Cleared whenever that
    /// changes, so tour picks (ids like "s9", which the server refuses) never show to someone signed in. The views load
    /// fresh ones; their own reload isn't enough, because Today is lazy and a section scrolled off screen misses it.
    func clearFeeds() {
        myAsks = []
        incomingAsks = []
        loveTogether = nil
        forYou = []
        tasteTop = []
        forYouLoadedAt = nil
        forYouDismissed = []
        trending = []
        trendingLoadedAt = nil
        trendingFromCloud = false
    }

    func exploreSamples() {
        state = AppState()
        clearFeeds()
        state.exploringSamples = true
        Catalog.useCloud = false
        seed()
        save()
    }

    // MARK: Pull everything

    func pull() async {
        guard isCloud, let uid = api.userID, !pulling else { return }
        pulling = true
        defer { pulling = false }
        Task { @MainActor in self.isAdmin = (try? await self.api.rpc("am_i_admin", as: Bool.self)) ?? false }
        Task { @MainActor in await self.loadPlan() }
        do {
            async let agentsQ: [AgentRow] = api.select("agents", "select=*&order=created_at.asc")
            async let photosQ: [TastePhotoRow] = api.select("taste_photos", "select=*&order=created_at.desc")
            // Removed finds aren't shown anywhere, so they aren't downloaded (a third of most accounts' finds).
            async let findsQ: [FindRow] = api.select("finds", "select=*,listing:listings(*)&status=neq.removed&order=created_at.desc&limit=300")
            async let purchasesQ: [PurchaseRow] = api.select("purchases", "select=*&order=purchased_at.desc&limit=500")
            async let notesQ: [NoteRow] = api.select("notes", "select=*&order=created_at.desc&limit=100")
            async let friendsQ: [FriendRow] = api.rpc("my_friends")
            async let iconsQ: [FriendIconRow] = api.rpc("friend_icons")
            async let suggestionsQ: [SuggestionRow] = api.select("suggestions", "select=*,listing:listings(*)&to_user=eq.\(uid)&order=created_at.desc&limit=100")
            async let sharesQ: [ShareRow] = api.select("shares", "select=*,listing:listings(*),replies:share_replies(*)&from_user=eq.\(uid)&order=created_at.desc&limit=100")
            async let remindersQ: [ReminderRow] = api.select("release_reminders", "select=listing_id,remind_at,offset_minutes&sent_at=is.null")
            async let profileQ: Data = api.raw("GET", "/rest/v1/profiles", query: [URLQueryItem(name: "select", value: "*"), URLQueryItem(name: "id", value: "eq.\(uid)")])

            let (agents, photos, finds, purchases, notes) = try await (agentsQ, photosQ, findsQ, purchasesQ, notesQ)
            let (friends, suggestions, shares, profileData) = try await (friendsQ, suggestionsQ, sharesQ, profileQ)
            let reminders = (try? await remindersQ) ?? []
            let icons = (try? await iconsQ) ?? []
            guard isCloud else { return }   // signed out while loading
            friendIcons = Dictionary(icons.compactMap { r in r.icon.avatar.map { (r.friendId, $0) } }, uniquingKeysWith: { a, _ in a })
            friendRings = Dictionary(icons.compactMap { r in r.ring.map { (r.friendId, $0) } }, uniquingKeysWith: { a, _ in a })
            friendPalettes = Dictionary(icons.compactMap { r in r.palette.map { (r.friendId, $0) } }, uniquingKeysWith: { a, _ in a })
            Task { await self.refreshRings() }
            Task { await self.loadIncomingAsks() }
            state.reminders = Dictionary(reminders.map { ($0.listingId, ReleaseReminder(remindAt: $0.remindAt, offsetMinutes: $0.offsetMinutes)) },
                                         uniquingKeysWith: { a, _ in a })

            var catalog: [String: Item] = [:]
            for f in finds { if let l = f.listing { catalog[l.id] = l.item } }
            for s in suggestions { if let l = s.listing { catalog[l.id] = l.item } }
            for s in shares { if let l = s.listing { catalog[l.id] = l.item } }
            for p in forYou { if catalog[p.id] == nil, let it = Catalog.cloud[p.id] { catalog[p.id] = it } }
            for t in trending { if catalog[t.id] == nil, let it = Catalog.cloud[t.id] { catalog[t.id] = it } }
            Catalog.cloud = catalog
            Catalog.useCloud = true
            state.listings = Array(catalog.values)

            let board = Dictionary(grouping: photos, by: { $0.agentId })
            state.agents = agents.map { r in
                Agent(id: r.id, name: r.name,
                      mission: r.missionCategory.flatMap { Category(rawValue: $0) }.map { Mission.category($0) } ?? Mission.custom(r.missionCustom ?? ""),
                      keywords: r.keywords, style: StyleProfile(traits: r.traits, makers: r.makers, creators: r.creators),
                      size: r.size,
                      mode: BuyMode(rawValue: r.mode) ?? .ask, voice: Voice(rawValue: r.voice) ?? .chill,
                      learned: r.learned, priceNote: r.priceNote,
                      tasteBoard: (board[r.id] ?? []).map { TastePhoto(id: $0.id, addedAt: $0.createdAt, tags: $0.tags, summary: $0.summary, storagePath: $0.storagePath) },
                      icon: r.icon?.avatar,
                      paused: r.paused ?? false, alerts: r.alerts.flatMap(AgentAlerts.init(rawValue:)) ?? .normal, focus: r.focus)
            }
            // A find changed on this phone in the last 30 seconds keeps the phone's version: this pull may have started
            // before that change reached the server.
            recentFindEdits = recentFindEdits.filter { $0.value > Date.now.addingTimeInterval(-30) }
            let local = Dictionary(state.finds.filter { recentFindEdits[$0.id] != nil }.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            state.finds = finds.map { f in
                let mine = local[f.id]
                return Find(id: f.id, itemID: f.listingId, agentID: f.agentId ?? "", score: f.score, why: f.why,
                            status: mine?.status ?? FindStatus(rawValue: f.status) ?? .open, passReason: mine != nil ? mine!.passReason : f.passReason,
                            watching: mine?.watching ?? f.watching, foundAt: f.createdAt)
            }
            state.purchases = purchases.map { p in
                Purchase(id: p.id, date: p.purchasedAt, title: p.title, amount: p.amount, agentID: p.agentId ?? "",
                         category: Category(rawValue: p.category) ?? .other, isSample: false, listingID: p.listingId, agentName: p.agentName)
            }
            state.notes = notes.map { n in
                AppNote(id: n.id, date: n.createdAt, agentID: n.agentId, friendID: n.friendId, kind: NoteKind(rawValue: n.kind) ?? .available,
                        body: n.body, findID: n.findId, read: n.read, heldForMorning: n.heldForMorning, senderName: n.senderName)
            }
            state.friends = friends.map { f in
                Friend(id: f.friendId, name: f.displayName.isEmpty ? "@\(f.handle)" : f.displayName, handle: "@\(f.handle)",
                       hunts: f.hunts.compactMap { Category(rawValue: $0) }, likes: f.likes, isPending: f.status != "accepted",
                       isSample: false, replies: [], friendshipID: f.friendshipId, incoming: f.direction == "incoming")
            }
            state.suggestions = suggestions.map { s in
                Suggestion(id: s.id, friendID: s.fromUser, itemID: s.listingId, note: s.note, date: s.createdAt,
                           status: SuggestionStatus(rawValue: s.status) ?? .new, shareID: s.shareId)
            }
            state.shares = shares.map { s in
                Share(id: s.id, itemID: s.listingId, to: s.toUsers, note: s.note, date: s.createdAt, isSuggestion: s.isSuggestion,
                      replies: (s.replies ?? []).sorted { $0.createdAt < $1.createdAt }.map { ShareReply(friendID: $0.fromUser, text: $0.body, date: $0.createdAt) })
            }
            applyProfile(profileData)
            state.lastSynced = .now
            save()
        } catch {
            if !api.isSignedIn { resetToWelcome(); return }
            syncProblem = (error as? LocalizedError)?.errorDescription ?? String(localized: "Couldn't refresh. Check your connection.")
        }
    }

    private func applyProfile(_ data: Data) {
        guard let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]], let p = rows.first else { return }
        state.profile = Profile(handle: p["handle"] as? String ?? "", displayName: p["display_name"] as? String ?? "")
        state.settings.shareTasteWithFriends = p["share_taste"] as? Bool ?? true
        state.settings.sharePurchasesWithFriends = p["share_purchases"] as? Bool ?? false
        if let raw = p["settings"], let blobData = try? JSONSerialization.data(withJSONObject: raw),
           let blob = try? JSONDecoder().decode(SettingsBlob.self, from: blobData) {
            if let m = blob.sweepMinutes { state.settings.sweepMinutes = m }
            if let q = blob.quietHours { state.settings.quietHours = q }
            if let g = blob.groups { state.settings.groups = Set(g.compactMap { NoteGroup(rawValue: $0) }) }
            if let tabs = blob.liveTabs, !tabs.isEmpty { state.liveTabs = tabs }
            if let a = blob.avatar { state.avatar = a }
            state.settings.pushLevel = blob.pushLevel.flatMap { PushLevel(rawValue: $0) }
            state.settings.huntStart = blob.huntStart
        }
        lastSettingsSnapshot = settingsSnapshot()
        // The language changed since the server last heard (or it never did): tell it, so scouts write in it.
        if ((p["settings"] as? [String: Any])?["lang"] as? String) != AppLanguage.code {
            lastSettingsSnapshot = nil
            syncSettingsIfChanged()
        }
    }

    /// What the server should hold for settings; compared on every save so any screen's change syncs.
    func settingsSnapshot() -> Data? {
        let blob = SettingsBlob(sweepMinutes: state.settings.sweepMinutes, quietHours: state.settings.quietHours,
                                groups: state.settings.groups.map(\.rawValue).sorted(), liveTabs: state.liveTabs,
                                avatar: state.avatar, pushLevel: (state.settings.pushLevel ?? .best).rawValue,
                                huntStart: state.settings.huntStart ?? 9, lang: AppLanguage.code)
        var obj: [String: Any] = [:]
        if let d = try? JSONEncoder().encode(blob), let j = try? JSONSerialization.jsonObject(with: d) { obj["settings"] = j }
        obj["share_taste"] = state.settings.shareTasteWithFriends
        obj["share_purchases"] = state.settings.sharePurchasesWithFriends
        return try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys])
    }

    func syncSettingsIfChanged() {
        guard isCloud, let uid = api.userID, let snap = settingsSnapshot(), snap != lastSettingsSnapshot else { return }
        lastSettingsSnapshot = snap
        guard let obj = try? JSONSerialization.jsonObject(with: snap) as? [String: Any] else { return }
        push { api in try await api.update("profiles", "id=eq.\(uid)", obj) }
    }

    func updateHandle(_ raw: String) async -> String? {
        let h = raw.trimmingCharacters(in: CharacterSet(charactersIn: "@ ")).lowercased()
        guard h.range(of: "^[a-z0-9._]{3,24}$", options: .regularExpression) != nil else {
            return String(localized: "Use 3 to 24 letters, numbers, dots or underscores.")
        }
        guard let uid = api.userID else { return BackendError.notSignedIn.message }
        do {
            try await api.update("profiles", "id=eq.\(uid)", ["handle": h])
            state.profile?.handle = h
            save()
            return nil
        } catch let e as BackendError where e.status == 409 {
            return String(localized: "@\(h) is taken. Try another.")
        } catch {
            return (error as? LocalizedError)?.errorDescription
        }
    }

    // MARK: Agents

    func agentFields(_ a: Agent) -> [String: Any] {
        ["name": a.name, "keywords": a.keywords, "traits": a.style.traits, "makers": a.style.makers, "creators": a.style.creators,
         "size": a.size, "mode": a.mode.rawValue,
         "voice": a.voice.rawValue, "learned": a.learned, "price_note": a.priceNote, "icon": Self.iconJSON(a.icon),
         "paused": a.isOff, "alerts": a.alertLevel.rawValue]
    }

    static func iconJSON(_ icon: Avatar?) -> [String: Any] {
        guard let icon, let d = try? JSONEncoder().encode(icon),
              let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return [:] }
        return obj
    }

    func pushAgent(_ id: String) {
        guard let a = agent(id) else { return }
        let fields = agentFields(a)
        push { api in try await api.update("agents", "id=eq.\(id)", fields) }
    }

    func cloudDeploy(_ a: Agent) async -> String {
        var row = agentFields(a)
        row["id"] = a.id
        switch a.mission {
        case .category(let c): row["mission_category"] = c.rawValue
        case .custom(let t): row["mission_custom"] = String(t.prefix(80))
        }
        do {
            try await api.insert("agents", row)
        } catch {
            state.agents.removeAll { $0.id == a.id }
            save()
            let msg = (error as? LocalizedError)?.errorDescription ?? ""
            return msg.contains("agent_limit") ? scoutLimitMessage : "Couldn't deploy \(a.name). \(msg)"
        }
        return await cloudSweep(agentID: a.id, quietIfNone: true) ?? String(localized: "\(a.name) is out hunting. Finds land here as it spots them.")
    }

    /// Asks the server to sweep now. Returns what to tell the person.
    @discardableResult
    func cloudSweep(agentID: String? = nil, quietIfNone: Bool = false) async -> String? {
        do {
            var body: [String: Any] = [:]
            if let agentID { body["agent_id"] = agentID }
            let r: SweepReply = try await api.function("sweep", body)
            await pull()
            if let m = r.message { return m }
            let n = r.found ?? 0
            if n == 0 && quietIfNone { return nil }
            return n > 0 ? String(localized: "\(n) new \(n == 1 ? String(localized: "find") : String(localized: "finds"))") : String(localized: "Your scouts looked. Nothing new fits you right now.")
        } catch {
            return (error as? LocalizedError)?.errorDescription ?? String(localized: "Your scouts couldn't reach the web just now.")
        }
    }

    // MARK: Taste photos

    func readPhotoCloud(agentID: String, image: UIImage) async -> PhotoReading? {
        guard isCloud, let jpeg = PhotoTaste.normalized(image, maxSide: 768).jpegData(compressionQuality: 0.7) else { return nil }
        do {
            let r: PhotoReply = try await api.function("read-photo", ["agent_id": agentID, "image_base64": jpeg.base64EncodedString(), "media_type": "image/jpeg"])
            return PhotoReading(summary: r.summary, traits: r.traits, makers: r.makers, creators: r.creators, byClaude: true)
        } catch {
            return nil
        }
    }

    func uploadTastePhoto(agentID: String, photo: TastePhoto, jpeg: Data) {
        guard let uid = api.userID else { return }
        let path = "\(uid)/\(photo.id).jpg"
        if let i = agentIndex(agentID), let j = state.agents[i].tasteBoard.firstIndex(where: { $0.id == photo.id }) {
            state.agents[i].tasteBoard[j].storagePath = path
        }
        let fields = agent(agentID).map { agentFields($0) }
        push { api in
            try await api.upload(bucket: "taste-photos", path: path, jpeg: jpeg)
            try await api.insert("taste_photos", ["id": photo.id, "agent_id": agentID, "storage_path": path, "tags": photo.tags, "summary": photo.summary])
            if let fields { try await api.update("agents", "id=eq.\(agentID)", fields) }
        }
    }

    func deleteTastePhotoCloud(photo: TastePhoto, agentID: String) {
        let fields = agent(agentID).map { agentFields($0) }
        push { api in
            try await api.delete("taste_photos", "id=eq.\(photo.id)")
            if let path = photo.storagePath { try? await api.removeFile(bucket: "taste-photos", path: path) }
            if let fields { try await api.update("agents", "id=eq.\(agentID)", fields) }
        }
    }

    /// Photos added on another device are fetched once and kept on this phone.
    func fetchPhotoIfNeeded(_ photo: TastePhoto) {
        guard isCloud, let path = photo.storagePath, !downloading.contains(photo.id) else { return }
        downloading.insert(photo.id)
        Task { @MainActor in
            defer { self.downloading.remove(photo.id) }
            if let data = try? await self.api.download(bucket: "taste-photos", path: path) {
                self.cacheTastePhoto(id: photo.id, data: data)
                self.photoVersion += 1
            }
        }
    }

    // MARK: Chat

    func sendChat(agentID: String, text: String) async {
        state.chats[agentID, default: []].append(ChatTurn(role: "user", text: text, at: .now))
        save()
        await answerChat(agentID: agentID)
    }

    /// Asks the scout to answer the last message. Closing the app right after sending used to cut the request off and
    /// show "You're offline": now iOS is asked for time to finish it, and if it still gets cut off, the message stays
    /// unanswered (no error) and is answered when you come back.
    func answerChat(agentID: String) async {
        guard chatBusy == nil, let turns = state.chats[agentID], turns.last?.role == "user" else { return }
        chatBusy = agentID
        defer { chatBusy = nil }
        let epoch = backgroundEpoch
        let bg = UIApplication.shared.beginBackgroundTask(withName: "chat") {}
        defer { if bg != .invalid { UIApplication.shared.endBackgroundTask(bg) } }
        let history = turns.suffix(14).map { ["role": $0.role, "content": $0.text] }
        do {
            let r: ChatReply = try await api.function("chat", ["agent_id": agentID, "messages": Array(history), "lang": AppLanguage.code])
            let actions = r.actions.map { ChatAction(type: $0.type, findID: $0.findId, title: $0.title) }
            state.chats[agentID, default: []].append(ChatTurn(role: "assistant", text: r.reply, actions: actions, at: .now))
            Analytics.track(.chatSent, ["actions": actions.count])
            if !actions.isEmpty { await pull() }
        } catch {
            let cutOffByClosing = (error as? BackendError)?.isNetwork == true
                && (backgroundEpoch != epoch || UIApplication.shared.applicationState != .active)
            if !cutOffByClosing {
                state.chats[agentID, default: []].append(ChatTurn(role: "assistant", text: (error as? LocalizedError)?.errorDescription ?? String(localized: "I lost the connection there. Send that again?"), at: .now))
            }
        }
        if (state.chats[agentID]?.count ?? 0) > 60 { state.chats[agentID]?.removeFirst((state.chats[agentID]?.count ?? 0) - 60) }
        save()
    }

    /// Back in the app: answer messages sent in the last half hour that never got a reply.
    func resumeUnansweredChats() {
        let waiting = state.chats.filter { _, turns in
            guard let last = turns.last, last.role == "user", let at = last.at else { return false }
            return Date.now.timeIntervalSince(at) < 30 * 60
        }.map(\.key)
        guard !waiting.isEmpty else { return }
        Task { @MainActor in for id in waiting { await self.answerChat(agentID: id) } }
    }

    // MARK: Friends

    func addFriendCloud(_ raw: String) async -> (ok: Bool, message: String) {
        let h = raw.trimmingCharacters(in: CharacterSet(charactersIn: "@ ")).lowercased()
        guard !h.isEmpty else { return (false, String(localized: "Enter a friend's handle, like @maya.")) }
        do {
            let r: FriendResult = try await api.rpc("request_friend", ["p_handle": h])
            await pull()
            switch r.status {
            case "requested": Analytics.track(.friendInvited, [:]); return (true, "Request sent to @\(h)")
            case "accepted": return (true, String(localized: "You and @\(h) are now friends"))
            case "exists": return (false, String(localized: "You've already added @\(h)."))
            case "self": return (false, String(localized: "That's your own handle."))
            default: return (false, String(localized: "No one on Baget goes by @\(h). Check the spelling."))
            }
        } catch {
            return (false, (error as? LocalizedError)?.errorDescription ?? String(localized: "Couldn't send that request."))
        }
    }

    func respondToFriend(_ friend: Friend, accept: Bool) {
        guard let fid = friend.friendshipID else { return }
        if accept, let i = state.friends.firstIndex(where: { $0.id == friend.id }) { state.friends[i].isPending = false }
        if !accept { state.friends.removeAll { $0.id == friend.id } }
        save()
        push { api in
            try await api.rpcVoid("respond_friend", ["p_id": fid, "p_accept": accept])
            await self.pull()
        }
    }

    func replyToSuggestion(_ s: Suggestion, text: String) {
        guard let shareID = s.shareID else { return }
        push { api in try await api.insert("share_replies", ["share_id": shareID, "body": String(text.prefix(280))]) }
    }

    // MARK: Push registration

    /// At launch and sign-in: register if notifications are already allowed. Never pops Apple's prompt by itself.
    func registerForPushIfAsked() async {
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        // Never ask cold: not before signing in (the sample scouts has agents too), and not before setup is done.
        // Apple asks only once, so it's saved for a moment it's wanted: the setup screen's button or the ask after a like.
        if status == .notDetermined { return }
        await registerForPush()
    }

    var pushAllowed: Bool {
        get async {
            let s = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
            return s == .authorized || s == .provisional
        }
    }

    func registerForPush() async {
        await Notifier.requestPermission()
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else { return }
        UIApplication.shared.registerForRemoteNotifications()
    }

    func registerDevice(token: String) async {
        guard isCloud else { return }
        #if DEBUG
        let env = "sandbox"
        #else
        let env = "production"
        #endif
        do {
            try await api.rpcVoid("register_device", ["p_token": token, "p_env": env])
            UserDefaults.standard.set(token, forKey: "baget.deviceToken")
            pushRegistered = true
        } catch {
            pushRegistered = false
        }
    }
}
