import Foundation

/// When to offer texts again after setup: the first liked find, then once more at the 5th if they said "Not now".
/// (The setup screen still asks first; this is the better-timed second chance.)
enum PushAsk {
    static let likesKey = "baget.pushAsk.likes", shownKey = "baget.pushAsk.shown"

    /// Counts a like and says whether this one should bring up the ask. `pushOn` means texts are already allowed.
    static func like(pushOn: Bool, defaults d: UserDefaults = .standard) -> Bool {
        let likes = d.integer(forKey: likesKey) + 1
        d.set(likes, forKey: likesKey)
        let shown = d.integer(forKey: shownKey)
        guard !pushOn, (shown == 0 && likes >= 1) || (shown == 1 && likes >= 5) else { return false }
        d.set(shown + 1, forKey: shownKey)
        return true
    }
}
