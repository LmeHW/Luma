import Foundation

public enum WeightReminderPolicy {
    public static func shouldRemind(now: Date, calendar: Calendar = .current, hour: Int, minute: Int,
                                    enabled: Bool, authorized: Bool, hasRecordToday: Bool,
                                    lastReminderDay: String?) -> Bool {
        guard enabled, authorized, !hasRecordToday, (0..<24).contains(hour), (0..<60).contains(minute) else { return false }
        let f = DateFormatter(); f.calendar = calendar; f.timeZone = calendar.timeZone
        f.locale = Locale(identifier:"en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        guard lastReminderDay != f.string(from:now) else { return false }
        let parts = calendar.dateComponents([.hour,.minute],from:now)
        return (parts.hour ?? 0)*60+(parts.minute ?? 0) >= hour*60+minute
    }
}
