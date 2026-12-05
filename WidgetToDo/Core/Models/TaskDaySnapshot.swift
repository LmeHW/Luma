import Foundation

public struct TaskDaySnapshot: Sendable {
    public let tasks: [TaskItem]
    public let fetchedAt: Date
    public func isFresh(now: Date = Date(), lifetime: TimeInterval = 60) -> Bool {
        let age = now.timeIntervalSince(fetchedAt)
        return age >= 0 && age < lifetime
    }
}
