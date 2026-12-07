import SwiftUI
import UIKit
import UserNotifications

/// Right after a like: would you like a text about this exact thing? Apple's own prompt only comes after "Text me".
struct NotifyAskSheet: View {
    let findID: String
    @Environment(AppStore.self) private var store
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss
    /// Notifications were turned off in iPhone Settings: Apple won't ask again, so the button opens Settings.
    @State private var blocked = false

    private var find: Find? { store.state.finds.first { $0.id == findID } }
    private var item: Item? { find.flatMap { Catalog.item($0.itemID) } }
    private var scout: String { find.flatMap { store.agent($0.agentID)?.name } ?? String(localized: "Your scout") }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center, spacing: 14) {
                if let item {
                    ProductThumb(item: item, size: 62)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(alignment: .topTrailing) {
                            Image(systemName: "bell.fill").font(.caption2.weight(.bold)).foregroundStyle(.black)
                                .frame(width: 24, height: 24).background(Color.orange, in: Circle()).offset(x: 7, y: -7)
                        }
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Want a text if this drops in price or restocks?").font(.headline).fixedSize(horizontal: false, vertical: true)
                    if let item {
                        Text("\(scout) can keep an eye on \(item.title) for you.")
                            .font(.footnote).foregroundStyle(Theme.muted).lineLimit(2)
                    }
                }
            }
            VStack(alignment: .leading, spacing: 9) {
                point(String(localized: "Price drops on what you've liked"))
                point(String(localized: "Back in stock, before it sells out again"))
                point(String(localized: "Your morning drop, once a day"))
            }
            if blocked {
                Text("Notifications are off for Baget in Settings. Turn on Allow Notifications there.")
                    .font(.caption).foregroundStyle(Theme.muted)
            }
            Button { Task { await yes() } } label: {
                Text(blocked ? String(localized: "Open Settings") : String(localized: "Text me"))
            }
            .buttonStyle(PrimaryButton())
            .accessibilityIdentifier("notifyAskYes")
            Button("Not now") {
                Analytics.track(.pushAskAnswered, ["yes": false, "blocked": blocked])
                dismiss()
            }
            .font(.footnote).foregroundStyle(Theme.muted).frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 22).padding(.top, 26).padding(.bottom, 12)
        .presentationDetents([.height(blocked ? 410 : 380)])
        .presentationDragIndicator(.visible)
        .task {
            blocked = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied
            Analytics.track(.pushAskShown, ["blocked": blocked])
        }
    }

    private func point(_ s: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            Image(systemName: "checkmark").font(.caption.weight(.black)).foregroundStyle(Theme.green)
            Text(s).font(.subheadline)
        }
    }

    @MainActor private func yes() async {
        // Price drops and restocks are sent for watched things, so "Text me" also watches it.
        if let f = find, !f.watching { store.watch(findID) }
        if blocked {
            Analytics.track(.pushAskAnswered, ["yes": true, "blocked": true])
            dismiss()
            if let url = URL(string: UIApplication.openNotificationSettingsURLString) { await UIApplication.shared.open(url) }
            return
        }
        await store.registerForPush()
        let on = await store.pushAllowed
        Analytics.track(.pushAskAnswered, ["yes": true, "allowed": on])
        dismiss()
        router.say(on ? String(localized: "Texts are on. \(scout) will let you know.")
                      : String(localized: "No problem. You can turn texts on anytime in Settings."))
    }
}
