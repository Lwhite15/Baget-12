import SwiftUI

struct SquadView: View {
    @Environment(AppStore.self) private var store
    @Environment(Router.self) private var router

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                SectionTitle(text: String(localized: "Your scouts"))
                NewScoutCard(compact: true)
                HStack(spacing: 8) {
                    Button { router.sheet = .taste } label: { IconText(icon: "brain.head.profile", text: String(localized: "What Baget knows")) }
                        .buttonStyle(GhostButton())
                    Button {
                        router.deployPrefill = nil
                        router.sheet = .deploy
                    } label: {
                        // Shrinks to fit (rather than spilling over) on smaller phones and in longer languages.
                        HStack(spacing: 5) {
                            Image(systemName: "slider.horizontal.3").imageScale(.small)
                            Text("Detailed hunt setup").lineLimit(1).minimumScaleFactor(0.7)
                        }
                    }
                        .buttonStyle(GhostButton())
                }
                if store.state.agents.isEmpty {
                    EmptyCard(text: String(localized: "No scouts yet. Tap New scout above and tell it what to hunt."))
                }
                HuntDoneCard()
                let specific = store.state.agents.filter(\.isSpecific)
                if specific.isEmpty {
                    ForEach(store.state.agents) { a in AgentCard(agent: a) }
                } else {
                    let interests = store.state.agents.filter { !$0.isSpecific }
                    if !interests.isEmpty {
                        Text("INTERESTS").font(.caption.weight(.bold)).tracking(1).foregroundStyle(Theme.muted).padding(.top, 4)
                        ForEach(interests) { a in AgentCard(agent: a) }
                    }
                    Text("SPECIFIC HUNTS").font(.caption.weight(.bold)).tracking(1).foregroundStyle(Theme.muted).padding(.top, 4)
                    ForEach(specific) { a in AgentCard(agent: a) }
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("SCOUT ACTIVITY").font(.caption.weight(.bold)).tracking(1).foregroundStyle(Theme.muted)
                    if store.state.log.isEmpty { Text("No activity yet.").font(.footnote).foregroundStyle(Theme.muted) }
                    // The newest few only; older events roll off as new ones arrive.
                    ForEach(store.state.log.prefix(6)) { l in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text(Fmt.ago(l.date)).font(.caption2.monospacedDigit()).foregroundStyle(Theme.muted).frame(width: 64, alignment: .leading)
                            Text(l.text).font(.footnote).foregroundStyle(Theme.ink).lineLimit(2)
                        }
                    }
                }
                .glassCard()
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .dismissKeyboardOnTap()
    }
}

struct AgentCard: View {
    @Environment(AppStore.self) private var store
    @Environment(Router.self) private var router
    let agent: Agent
    @State private var confirmRetire = false
    @State private var open = false

    /// Over the Free limit: the server only sends the first scouts (oldest first, among those switched on), the rest wait.
    private var resting: Bool {
        guard store.isCloud, !store.isPro, store.plan != nil, !agent.isOff else { return false }
        let on = store.state.agents.filter { !$0.isOff }
        guard let i = on.firstIndex(where: { $0.id == agent.id }) else { return false }
        return i >= store.scoutLimit
    }

    var body: some View {
        let k = Matcher.intel(agent)
        let finds = store.state.finds.filter { $0.agentID == agent.id }.count
        let learned = agent.learned.filter { ($0.value > 0 || $0.value <= -2) && !TextMatch.notATaste($0.key) }.sorted { abs($0.value) > abs($1.value) }.prefix(8)
            .map { Learned(key: $0.key, weight: $0.value) }
        // Show "season:aw26" as "aw26": the part before the colon is for the scout, not for people.
        let styleTags = (agent.style.traits + agent.style.makers + agent.style.creators).map { t in
            t.split(separator: ":", maxSplits: 1).count == 2 ? String(t.split(separator: ":", maxSplits: 1)[1]) : t
        }.reduce(into: [String]()) { out, t in if !out.contains(t) && !TextMatch.notATaste(t) { out.append(t) } }

        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Button { router.sheet = .agentIcon(agent.id) } label: { AgentAvatarView(agent: agent, size: 46) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Change \(agent.name)'s icon")
                VStack(alignment: .leading, spacing: 2) {
                    Text(agent.name).font(.heading(21, relativeTo: .title3)).foregroundStyle(Theme.ink)
                        .lineLimit(2).minimumScaleFactor(0.85).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 6) {
                        if agent.isSpecific { FocusTag(specific: true) }
                        Text([agent.isOff ? String(localized: "Off") : nil,
                              "\(finds) \(finds == 1 ? String(localized: "find") : String(localized: "finds"))",
                              agent.size.isEmpty ? nil : String(localized: "size \(agent.size)")].compactMap { $0 }.joined(separator: " · "))
                            .font(.footnote.monospacedDigit()).foregroundStyle(Theme.muted).lineLimit(1)
                    }
                }
                Spacer()
                // Change or delete it, right from the top of its card.
                Menu {
                    Button { if store.isCloud { router.sheet = .chat(agent.id) } } label: { Label("Change what it hunts", systemImage: "pencil") }
                    Button { store.setOff(agent.id, !agent.isOff) } label: {
                        Label(agent.isOff ? String(localized: "Turn on") : String(localized: "Turn off"), systemImage: agent.isOff ? "play.fill" : "pause.fill")
                    }
                    Button(role: .destructive) { confirmRetire = true } label: { Label("Delete scout…", systemImage: "trash") }
                } label: {
                    Image(systemName: "ellipsis").font(.body.weight(.bold)).foregroundStyle(Theme.muted)
                        .frame(width: 34, height: 34).background(Theme.glass, in: Circle()).contentShape(Circle())
                }
                .accessibilityLabel("Change or delete \(agent.name)")
            }
            // What it hunts, in their words, across the whole card.
            Text(agent.mission.label).font(.subheadline).foregroundStyle(Theme.ink.opacity(0.85))
                .lineLimit(open ? nil : 3).fixedSize(horizontal: false, vertical: true)
            if resting {
                Button { router.showPro(from: "resting_scouts") } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "bed.double.fill").foregroundStyle(Theme.warn)
                        Text("Resting on Free, which includes \(store.scoutLimit) scouts. ").foregroundStyle(Theme.ink)
                            + Text(store.proTrial.map { String(localized: "Try Pro free for \(AppStore.spoken($0)) to wake it") } ?? String(localized: "Go Pro to wake it")).foregroundStyle(Theme.accent).bold()
                    }
                    .font(.footnote)
                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.warn.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
            }
            if agent.isOff {
                Label("Off. Not searching or texting until you switch it back on.", systemImage: "moon.zzz.fill")
                    .font(.footnote).foregroundStyle(Theme.muted)
                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.glass, in: RoundedRectangle(cornerRadius: 12))
            }

            Button {
                if store.isCloud { router.sheet = .chat(agent.id) } else { router.say(String(localized: "Sign in to talk to your scouts. They need the internet to search.")) }
            } label: { Label("Talk to \(agent.name)", systemImage: "bubble.left.and.text.bubble.right.fill") }
                .buttonStyle(PrimaryButton())
            if Sizes.required(agent) && !Sizes.has(agent) {
                (Text("Needs your size. ").bold().foregroundStyle(Theme.warn) + Text("I won't flag anything until I know it, so you only see things that fit.").foregroundStyle(Theme.ink))
                    .font(.footnote).padding(10)
                    .background(Theme.warn.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
            }

            Button { withAnimation(.snappy) { open.toggle() } } label: {
                HStack {
                    Text("Taste and settings").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    Spacer()
                    Image(systemName: "chevron.down").font(.footnote.weight(.bold)).foregroundStyle(Theme.muted).rotationEffect(.degrees(open ? 180 : 0))
                }
                .frame(minHeight: 32).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(open ? String(localized: "Open") : String(localized: "Closed"))
            if open {
                VStack(alignment: .leading, spacing: 14) {
                    if !agent.keywords.isEmpty {
                        FlowRow { ForEach(agent.keywords, id: \.self) { Tag(text: $0) } }
                    }
                    if !styleTags.isEmpty {
                        FlowRow { ForEach(styleTags, id: \.self) { Tag(text: $0) } }
                    }
                    TasteBoardRow(agent: agent)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Taste profile \(k)% complete\(k < 70 ? " · rate finds so I learn faster" : "")").font(.caption).foregroundStyle(Theme.muted)
                        Meter(value: Double(k) / 100)
                    }

                    if learned.isEmpty && agent.priceNote == 0 {
                        Text("Nothing learned yet. Buy, watch or pass on finds and I'll pick up your taste.").font(.footnote).foregroundStyle(Theme.muted)
                    } else {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("What I've learned about you").font(.caption).foregroundStyle(Theme.muted)
                            FlowRow {
                                ForEach(learned) { l in
                                    learnedChip(text: "\(l.weight > 0 ? "Likes" : "Not into") \(l.key)", like: l.weight > 0) { store.unlearn(agent.id, key: l.key) }
                                }
                                if agent.priceNote > 0 {
                                    learnedChip(text: String(localized: "Prefers under \(Fmt.money(agent.priceNote))"), like: nil) { store.unlearn(agent.id, key: "__price") }
                                }
                            }
                        }
                    }
                    VStack(spacing: 0) {
                        Toggle(isOn: Binding(get: { !agent.isOff }, set: { on in
                            store.setOff(agent.id, !on)
                            Analytics.track(.agentSettingChanged, ["setting": "on"])
                            router.say(on ? String(localized: "\(agent.name) is back on the hunt") : String(localized: "\(agent.name) is off. No searching, no texts."))
                        })) { Text("Hunting").font(.subheadline).foregroundStyle(Theme.ink) }
                            .tint(Theme.cyan).frame(minHeight: 48)
                        Divider().overlay(Theme.line)
                        setting("Texting style", agent.voice.label) {
                            Picker("Texting style", selection: binding(\.voice, name: "voice")) {
                                ForEach(Voice.allCases) { v in Text(v.label).tag(v) }
                            }
                        }
                        Divider().overlay(Theme.line)
                        setting("When it finds something", agent.mode.short) {
                            Picker("When it finds something", selection: binding(\.mode, name: "mode")) {
                                ForEach(BuyMode.allCases) { m in Text(m.label).tag(m) }
                            }
                        }
                        Divider().overlay(Theme.line)
                        setting("Alerts", agent.alertLevel.short) {
                            Picker("Texts from \(agent.name)", selection: binding(\.alertLevel, name: "alerts")) {
                                ForEach(AgentAlerts.allCases) { l in
                                    Label { Text(l.label); Text(l.blurb) } icon: { Image(systemName: l.icon) }.tag(l)
                                }
                            }
                        }
                    }
                }
                .transition(.opacity)
            }
        }
        .glassCard()
        .opacity(agent.isOff ? 0.75 : 1)
        .confirmationDialog("Delete \(agent.name)?", isPresented: $confirmRetire, titleVisibility: .visible) {
            let mine = store.state.finds.filter { $0.agentID == agent.id && ($0.status == .open || $0.status == .liked) }.map(\.id)
            if !mine.isEmpty {
                Button("Delete it and clear its \(mine.count) finds", role: .destructive) {
                    store.removeFinds(mine)
                    store.retire(agent.id)
                    Analytics.track(.agentRetired, ["mission": agent.mission.label, "cleared": mine.count])
                    router.say(String(localized: "\(agent.name) and its finds are gone"))
                }
            }
            Button(mine.isEmpty ? String(localized: "Delete") : String(localized: "Delete it, keep its finds"), role: .destructive) {
                store.retire(agent.id)
                Analytics.track(.agentRetired, ["mission": agent.mission.label])
                router.say("\(agent.name) deleted")
            }
            if !agent.isOff {
                Button("Just turn it off") { store.setOff(agent.id, true); router.say(String(localized: "\(agent.name) is off")) }
            }
        } message: { Text("It stops hunting for good and what it learned is lost. You can clear its finds too, or keep them in Finds.") }
    }

    private func binding<T>(_ kp: WritableKeyPath<Agent, T>, name: String) -> Binding<T> {
        Binding(get: { agent[keyPath: kp] }, set: { new in
            var a = agent
            a[keyPath: kp] = new
            store.update(a)
            Analytics.track(.agentSettingChanged, ["setting": name])
        })
    }

    /// One setting on its own line: what it is on the left, what it's set to on the right.
    private func setting<P: View>(_ title: LocalizedStringKey, _ value: String, @ViewBuilder picker: () -> P) -> some View {
        Menu { picker() } label: {
            HStack(spacing: 6) {
                Text(title).font(.subheadline).foregroundStyle(Theme.ink)
                Spacer(minLength: 12)
                Text(value).font(.subheadline).foregroundStyle(Theme.muted)
                Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.bold)).foregroundStyle(Theme.muted)
            }
            .lineLimit(1).frame(minHeight: 48).contentShape(Rectangle())
        }
    }

    private func learnedChip(text: String, like: Bool?, forget: @escaping () -> Void) -> some View {
        let tint = like == false ? Theme.hot : Theme.ink.opacity(0.85)
        return HStack(spacing: 4) {
            Text(text).font(.caption.weight(.medium))
            Button(action: forget) { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                .accessibilityLabel("Forget \(text)")
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 9).padding(.vertical, 4)
        .background(Capsule().fill(tint.opacity(0.14)))
    }
}

private struct Learned: Identifiable {
    let key: String
    let weight: Int
    var id: String { key }
}
