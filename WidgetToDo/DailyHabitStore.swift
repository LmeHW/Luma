import Foundation
import SwiftUI

enum DailyHabitKind: String, Codable, CaseIterable, Identifiable {
    case checkIn
    case counter

    var id: String { rawValue }

    var title: String {
        switch self {
        case .checkIn: "打卡型"
        case .counter: "累计型"
        }
    }
}

enum DailyHabitTone: String, Codable, CaseIterable, Identifiable {
    case water
    case amber
    case mint
    case indigo
    case coral
    case rose
    case lavender
    case gold
    case teal
    case slate

    var id: String { rawValue }

    var color: Color {
        switch self {
        case .water: Color(red: 0.22, green: 0.72, blue: 0.96)
        case .amber: WidgetTheme.accent
        case .mint: Color(red: 0.20, green: 0.76, blue: 0.56)
        case .indigo: WidgetTheme.journalAccent
        case .coral: Color(red: 0.95, green: 0.45, blue: 0.36)
        case .rose: Color(red: 0.93, green: 0.46, blue: 0.65)
        case .lavender: Color(red: 0.65, green: 0.50, blue: 0.92)
        case .gold: Color(red: 0.93, green: 0.74, blue: 0.22)
        case .teal: Color(red: 0.16, green: 0.68, blue: 0.72)
        case .slate: Color(red: 0.54, green: 0.60, blue: 0.70)
        }
    }
}

struct DailyHabit: Identifiable, Codable, Equatable {
    let id: UUID
    var title: String
    var icon: String
    var kind: DailyHabitKind
    var targetValue: Double
    var stepValue: Double
    var unit: String
    var tone: DailyHabitTone
    /// Keyed by "yyyy-MM-dd"
    var records: [String: Double]
    var createdAt: Date

    init(
        id: UUID = UUID(),
        title: String,
        icon: String,
        kind: DailyHabitKind,
        targetValue: Double = 1,
        stepValue: Double = 1,
        unit: String = "次",
        tone: DailyHabitTone = .amber,
        records: [String: Double] = [:],
        createdAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.icon = icon
        self.kind = kind
        self.targetValue = max(1, targetValue)
        self.stepValue = max(1, stepValue)
        self.unit = unit
        self.tone = tone
        self.records = records
        self.createdAt = createdAt
    }
}

struct HabitDaySummary: Identifiable, Equatable {
    let id: String
    let date: Date
    let label: String
    let value: Double
    let target: Double
    let isToday: Bool

    var ratio: Double {
        guard target > 0 else { return 0 }
        return min(max(value / target, 0), 1)
    }

    var isCompleted: Bool {
        value >= target && target > 0
    }
}

@MainActor
final class DailyHabitStore: ObservableObject {
    @Published private(set) var habits: [DailyHabit] = []
    /// Incremented on each positive progress action to trigger micro-bubble / wave surge animations.
    @Published private(set) var lastBurstHabitID: UUID?
    @Published private(set) var lastBurstToken: Int = 0

    private static let storageKey = "luma.dailyHabits.v1"
    private let userDefaults: UserDefaults
    private let calendar: Calendar

    init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
        var cal = Calendar(identifier: .gregorian)
        cal.locale = Locale(identifier: "zh_CN")
        self.calendar = cal
        load()
    }

    static func dayKey(for date: Date = Date(), calendar: Calendar = Calendar(identifier: .gregorian)) -> String {
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        let y = comps.year ?? 2026
        let m = comps.month ?? 1
        let d = comps.day ?? 1
        return String(format: "%04d-%02d-%02d", y, m, d)
    }

    func todayKey() -> String {
        Self.dayKey(for: Date(), calendar: calendar)
    }

    func value(for habit: DailyHabit, on date: Date = Date()) -> Double {
        let key = Self.dayKey(for: date, calendar: calendar)
        return max(0, habit.records[key] ?? 0)
    }

    func progress(for habit: DailyHabit, on date: Date = Date()) -> Double {
        guard habit.targetValue > 0 else { return 0 }
        return min(max(value(for: habit, on: date) / habit.targetValue, 0), 1)
    }

    func isCompleted(_ habit: DailyHabit, on date: Date = Date()) -> Bool {
        value(for: habit, on: date) >= habit.targetValue
    }

    func streak(for habit: DailyHabit) -> Int {
        let today = calendar.startOfDay(for: Date())
        var count = 0
        var cursor = today
        if !isCompleted(habit, on: today) {
            guard let yesterday = calendar.date(byAdding: .day, value: -1, to: today),
                  isCompleted(habit, on: yesterday) else {
                return 0
            }
            cursor = yesterday
        }
        for _ in 0..<365 {
            if isCompleted(habit, on: cursor) {
                count += 1
                guard let prev = calendar.date(byAdding: .day, value: -1, to: cursor) else { break }
                cursor = prev
            } else {
                break
            }
        }
        return count
    }

    func last7Days(for habit: DailyHabit) -> [HabitDaySummary] {
        let today = calendar.startOfDay(for: Date())
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "E"
        return (-6...0).compactMap { offset -> HabitDaySummary? in
            guard let date = calendar.date(byAdding: .day, value: offset, to: today) else { return nil }
            let key = Self.dayKey(for: date, calendar: calendar)
            let label = offset == 0 ? "今" : String(formatter.string(from: date).suffix(1))
            return HabitDaySummary(
                id: key,
                date: date,
                label: label,
                value: value(for: habit, on: date),
                target: habit.targetValue,
                isToday: offset == 0
            )
        }
    }

    /// Incomplete habits first, completed habits gently sink to the trailing end.
    func orderedHabits(on date: Date = Date()) -> [DailyHabit] {
        habits.sorted { lhs, rhs in
            let lDone = isCompleted(lhs, on: date)
            let rDone = isCompleted(rhs, on: date)
            if lDone != rDone { return !lDone }
            if lhs.kind != rhs.kind { return lhs.kind == .counter }
            return lhs.createdAt < rhs.createdAt
        }
    }

    var orderedHabits: [DailyHabit] {
        orderedHabits(on: Date())
    }

    func formattedCompactProgress(for habit: DailyHabit, on date: Date = Date()) -> String {
        let val = value(for: habit, on: date)
        if habit.kind == .checkIn {
            return habit.title
        }
        if habit.unit.lowercased() == "ml", habit.targetValue >= 1000 {
            let currentL = formatLiters(val / 1000.0)
            let targetL = formatLiters(habit.targetValue / 1000.0)
            return "\(habit.title) \(currentL)/\(targetL)L"
        }
        return "\(habit.title) \(Int(val.rounded()))/\(Int(habit.targetValue.rounded()))\(habit.unit)"
    }

    func formattedReadout(for habit: DailyHabit, on date: Date = Date()) -> String {
        let val = value(for: habit, on: date)
        return "\(Int(val.rounded())) / \(Int(habit.targetValue.rounded())) \(habit.unit)"
    }

    func toggleOrIncrement(_ habitID: UUID, on date: Date = Date()) {
        guard let idx = habits.firstIndex(where: { $0.id == habitID }) else { return }
        let key = Self.dayKey(for: date, calendar: calendar)
        let current = habits[idx].records[key] ?? 0
        switch habits[idx].kind {
        case .checkIn:
            let next = current >= habits[idx].targetValue ? 0 : habits[idx].targetValue
            habits[idx].records[key] = next
            if next > current {
                triggerBurst(for: habitID)
            }
        case .counter:
            let cap = habits[idx].targetValue * 1.5
            let next = min(cap, current + habits[idx].stepValue)
            habits[idx].records[key] = next
            if next > current {
                triggerBurst(for: habitID)
            }
        }
        save()
    }

    func increment(_ habitID: UUID, amount: Double? = nil, on date: Date = Date()) {
        guard let idx = habits.firstIndex(where: { $0.id == habitID }) else { return }
        let key = Self.dayKey(for: date, calendar: calendar)
        let delta = amount ?? habits[idx].stepValue
        let current = habits[idx].records[key] ?? 0
        let cap = habits[idx].targetValue * 1.5
        let next = min(cap, current + max(1, delta))
        habits[idx].records[key] = next
        if next > current {
            triggerBurst(for: habitID)
        }
        save()
    }

    func decrement(_ habitID: UUID, amount: Double? = nil, on date: Date = Date()) {
        guard let idx = habits.firstIndex(where: { $0.id == habitID }) else { return }
        let key = Self.dayKey(for: date, calendar: calendar)
        let delta = amount ?? habits[idx].stepValue
        let current = habits[idx].records[key] ?? 0
        habits[idx].records[key] = max(0, current - max(1, delta))
        save()
    }

    func resetToday(_ habitID: UUID, on date: Date = Date()) {
        guard let idx = habits.firstIndex(where: { $0.id == habitID }) else { return }
        habits[idx].records[Self.dayKey(for: date, calendar: calendar)] = 0
        save()
    }

    func addHabit(
        title: String,
        icon: String,
        kind: DailyHabitKind,
        targetValue: Double,
        stepValue: Double,
        unit: String,
        tone: DailyHabitTone
    ) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let habit = DailyHabit(
            title: trimmed,
            icon: icon,
            kind: kind,
            targetValue: kind == .checkIn ? 1 : max(1, targetValue),
            stepValue: kind == .checkIn ? 1 : max(1, stepValue),
            unit: kind == .checkIn ? "次" : (unit.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "次" : unit),
            tone: tone
        )
        habits.append(habit)
        save()
    }

    func deleteHabit(_ habitID: UUID) {
        habits.removeAll { $0.id == habitID }
        save()
    }

    private func triggerBurst(for id: UUID) {
        lastBurstHabitID = id
        lastBurstToken &+= 1
    }

    private func formatLiters(_ liters: Double) -> String {
        if abs(liters.rounded() - liters) < 0.01 {
            return String(format: "%.0f", liters)
        }
        let s = String(format: "%.2f", liters)
        return s.hasSuffix("0") ? String(s.dropLast()) : s
    }

    private func load() {
        if let data = userDefaults.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode([DailyHabit].self, from: data),
           !decoded.isEmpty {
            habits = decoded
            return
        }
        // Seed default 2L daily water habit
        habits = [
            DailyHabit(
                title: "喝水",
                icon: "drop.fill",
                kind: .counter,
                targetValue: 2000,
                stepValue: 250,
                unit: "ml",
                tone: .water
            )
        ]
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(habits) {
            userDefaults.set(data, forKey: Self.storageKey)
        }
    }
}
