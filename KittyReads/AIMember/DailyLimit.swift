import Foundation

/// Remembers that the server said the day's AI questions are used up (HTTP 429),
/// so the chat shows the daily limit strip and keeps "Ask" turned off until tomorrow.
///
/// The server keeps the real count; this only saves a wasted question.
/// "Tomorrow" is the phone's next calendar day. If the server's day starts later,
/// the next question gets a 429 again, and the strip simply comes back.
@MainActor
final class DailyLimit {
    private let defaults: UserDefaults
    private let calendar: Calendar
    private let now: () -> Date

    private static let key = "aiDailyLimitDay"

    init(defaults: UserDefaults = .standard, calendar: Calendar = .current, now: @escaping () -> Date = Date.init) {
        self.defaults = defaults
        self.calendar = calendar
        self.now = now
    }

    /// True on the day the limit was reached.
    var isReached: Bool {
        guard let day = defaults.object(forKey: Self.key) as? Date else { return false }
        return calendar.isDate(day, inSameDayAs: now())
    }

    /// The server said 429.
    func reached() {
        defaults.set(now(), forKey: Self.key)
    }
}
