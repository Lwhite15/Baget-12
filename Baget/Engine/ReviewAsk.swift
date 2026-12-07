import Foundation

/// When to ask for an App Store rating: after a win, never during setup, and rarely. Wins are liked finds (a scout
/// found something they wanted) and "I bought it". We ask at the 3rd, 15th and 50th win, at most every 60 days;
/// Apple itself shows the prompt at most three times a year and may skip it.
enum ReviewAsk {
    private static let winsKey = "baget.review.wins"
    private static let askedKey = "baget.review.askedAt"
    static let milestones: Set<Int> = [3, 15, 50]

    /// Count a win; true when it's time to ask.
    static func win(now: Date = .now, defaults: UserDefaults = .standard) -> Bool {
        let wins = defaults.integer(forKey: winsKey) + 1
        defaults.set(wins, forKey: winsKey)
        guard milestones.contains(wins) else { return false }
        if let last = defaults.object(forKey: askedKey) as? Date, now.timeIntervalSince(last) < 60 * 86400 { return false }
        defaults.set(now, forKey: askedKey)
        return true
    }
}
