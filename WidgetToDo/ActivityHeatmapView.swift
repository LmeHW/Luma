import SwiftUI

enum HeatmapMetricMode: String, CaseIterable, Identifiable {
    case count
    case rate

    var id: String { rawValue }

    var title: String {
        switch self {
        case .count: "完成数"
        case .rate: "完成率"
        }
    }
}

struct ActivityHeatmapView: View {
    let days: [TaskHeatmapDay]
    let onSelectDate: (Date) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var modeNamespace
    @State private var mode: HeatmapMetricMode = .count
    @State private var hoveredDay: String?
    @State private var ringProgress: CGFloat = 0
    @State private var sparkBurst = false
    @State private var whisperIndex = 0
    @State private var showWhisper = false
    @State private var whisperTask: Task<Void, Never>?

    private let calendar = Calendar(identifier: .gregorian)
    private let cellSize: CGFloat = 11
    private let cellSpacing: CGFloat = 3.0

    private var weeks: [[TaskHeatmapDay?]] {
        guard let firstDate = days.first?.date else { return [] }
        let weekday = (calendar.component(.weekday, from: firstDate) + 5) % 7
        var padded: [TaskHeatmapDay?] = Array(repeating: nil, count: weekday) + days.map { Optional($0) }
        while padded.count % 7 != 0 {
            padded.append(nil)
        }
        return stride(from: 0, to: padded.count, by: 7).map {
            Array(padded[$0..<min($0 + 7, padded.count)])
        }
    }

    private var streakDays: Int {
        var streak = 0
        for day in days.reversed() {
            if day.completedCount > 0 {
                streak += 1
            } else if calendar.isDateInToday(day.date) {
                continue
            } else {
                break
            }
        }
        return streak
    }

    private var recentSevenDays: [TaskHeatmapDay] {
        Array(days.suffix(7))
    }

    private var weekCompleted: Int {
        recentSevenDays.reduce(0) { $0 + $1.completedCount }
    }

    private var weekTotal: Int {
        recentSevenDays.reduce(0) { $0 + $1.totalCount }
    }

    private var weekRate: Double {
        guard weekTotal > 0 else { return 0 }
        return Double(weekCompleted) / Double(weekTotal)
    }

    private var totalCompleted: Int {
        days.reduce(0) { $0 + $1.completedCount }
    }

    private let milestoneWhispers = [
        "微小的坚持，正在悄悄改变轨迹",
        "节律比速度更重要，继续保持",
        "每一格点亮，都是给未来的礼物",
        "不疾不徐，自有回响"
    ]

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 12) {
                VStack(spacing: 12) {
                    heroPulseCard
                    Rectangle().fill(WidgetTheme.border).frame(height: 0.5)
                    sevenDayBarsCard
                }.padding(15).modifier(LumaGlass())
                heatmapSection
            }
            .padding(.horizontal, 4).padding(.bottom, 14)
        }
        .onAppear {
            if reduceMotion {
                ringProgress = CGFloat(weekRate)
            } else {
                ringProgress = 0
                withAnimation(.easeOut(duration: 0.65)) {
                    ringProgress = CGFloat(weekRate)
                }
            }
        }
        .onChange(of: weekRate) { _, newRate in
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.35)) {
                ringProgress = CGFloat(newRate)
            }
        }
    }

    private var heroPulseCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 9) {
                Button {
                    triggerPulseEasterEgg()
                } label: {
                    ZStack {
                        Circle()
                            .fill(WidgetTheme.accent.opacity(sparkBurst ? 0.28 : 0.16))
                            .frame(width: 40, height: 40)
                            .scaleEffect(sparkBurst && !reduceMotion ? 1.15 : 1.0)
                        if sparkBurst && !reduceMotion {
                            Circle()
                                .stroke(WidgetTheme.accent.opacity(0.45), lineWidth: 1.5)
                                .frame(width: 52, height: 52)
                                .transition(.scale.combined(with: .opacity))
                        }
                        Image(systemName: streakDays > 0 ? "flame.fill" : "sparkles")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(WidgetTheme.accent)
                            .symbolEffect(.bounce, value: reduceMotion ? false : sparkBurst)
                    }
                    .frame(width: 42, height: 42)
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("连续 \(streakDays) 天")
                            .font(.system(size: 18, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(WidgetTheme.text)
                    }
                    Text("近 7 天 \(weekCompleted) 项 · 累计 \(totalCompleted) 项")
                        .font(.system(size: 11, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(WidgetTheme.secondary)
                }

                Spacer()

                ZStack {
                    Circle()
                        .stroke(
                            colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.08),
                            lineWidth: 4
                        )
                    Circle()
                        .trim(from: 0, to: min(max(ringProgress, 0), 1))
                        .stroke(
                            LinearGradient(
                                colors: [WidgetTheme.accent.opacity(0.75), WidgetTheme.accent],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            style: StrokeStyle(lineWidth: 4, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                    Text("\(Int((weekRate * 100).rounded()))%")
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(WidgetTheme.text)
                }
                .frame(width: 46, height: 46).help("近七日任务完成率")
            }

            if showWhisper {
                Text(milestoneWhispers[whisperIndex % milestoneWhispers.count])
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(WidgetTheme.accent)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }

    }

    private func triggerPulseEasterEgg() {
        whisperTask?.cancel()
        whisperIndex += 1
        withAnimation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.65)) {
            sparkBurst.toggle()
            showWhisper = true
        }
        whisperTask = Task {
            try? await Task.sleep(for: .seconds(2.8))
            guard !Task.isCancelled else { return }
            await MainActor.run {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.3)) {
                    showWhisper = false
                    sparkBurst = false
                }
            }
        }
    }

    private var sevenDayBarsCard: some View {
        let peak = max(1, recentSevenDays.map(\.completedCount).max() ?? 0)
        return HStack(alignment: .bottom, spacing: 3) {
            ForEach(recentSevenDays) { day in
                let today = calendar.isDateInToday(day.date)
                let highlight = hoveredDay == day.id
                let height = 44 * CGFloat(day.completedCount) / CGFloat(peak)
                Button { onSelectDate(day.date) } label: {
                    VStack(spacing: 5) {
                        Text("\(day.completedCount)").font(.system(size: 11, weight: .semibold, design: .rounded))
                            .monospacedDigit().foregroundStyle(today || highlight ? WidgetTheme.accent : WidgetTheme.secondary)
                        ZStack(alignment: .bottom) {
                            Capsule().fill(WidgetTheme.control)
                            Capsule().fill(LinearGradient(colors: [WidgetTheme.accent.opacity(0.6), WidgetTheme.accent], startPoint: .bottom, endPoint: .top))
                                .frame(height: height > 0 ? max(4, height) : 0)
                                .opacity(today || highlight ? 1 : 0.66)
                        }.frame(width: 12, height: 44)
                        Text(today ? "今" : shortWeekday(day.date))
                            .font(.system(size: 11, weight: today ? .bold : .regular))
                            .foregroundStyle(today ? WidgetTheme.accent : WidgetTheme.secondary)
                    }.frame(maxWidth: .infinity).padding(.vertical, 5)
                        .background(WidgetTheme.accent.opacity(highlight ? 0.13 : today ? 0.065 : 0), in: RoundedRectangle(cornerRadius: 11))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).help(tooltipText(for: day)).accessibilityLabel(tooltipText(for: day))
                    .onHover { inside in
                        if inside { hoveredDay = day.id } else if hoveredDay == day.id { hoveredDay = nil }
                    }
            }
        }
    }

    private var heatmapSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center) {
                Text("活动分布")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(WidgetTheme.text.opacity(0.88))
                Spacer()
                modePicker
            }

            heatmapScroller

            HStack {
                if let day = days.first(where: { $0.id == hoveredDay }) {
                    Text(tooltipText(for: day)).font(.caption).monospacedDigit().lineLimit(1)
                        .foregroundStyle(WidgetTheme.secondary)
                }
                Spacer(minLength: 0)
                legendView
            }.frame(height: 16)
        }
        .padding(14)
        .modifier(LumaGlass())
    }

    private var modePicker: some View {
        HStack(spacing: 3) {
            ForEach(HeatmapMetricMode.allCases) { item in
                let selected = mode == item
                Button {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.82)) {
                        mode = item
                    }
                } label: {
                    Text(item.title)
                        .font(.system(size: 10.5, weight: selected ? .semibold : .medium))
                        .foregroundStyle(selected ? WidgetTheme.text : WidgetTheme.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background {
                            if selected {
                                Capsule()
                                    .fill(colorScheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.08))
                                    .matchedGeometryEffect(id: "hmMode", in: modeNamespace)
                            }
                        }
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var heatmapScroller: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: cellSpacing) {
                    ForEach(Array(weeks.enumerated()), id: \.offset) { _, column in
                        VStack(spacing: cellSpacing) {
                            ForEach(0..<7, id: \.self) { row in
                                if let day = column[row] {
                                    heatmapCell(day)
                                } else {
                                    Color.clear.frame(width: cellSize, height: cellSize)
                                }
                            }
                        }
                    }
                }

                HStack(spacing: 0) {
                    ForEach(monthMarkers, id: \.weekIndex) { marker in
                        Text(marker.label)
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(WidgetTheme.secondary.opacity(0.75))
                            .frame(width: markerWidth(marker), alignment: .leading)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 2)
        }
        .defaultScrollAnchor(.trailing)
    }

    private func heatmapCell(_ day: TaskHeatmapDay) -> some View {
        let today = calendar.isDateInToday(day.date)
        let hover = hoveredDay == day.id
        let shape = RoundedRectangle(cornerRadius: 3, style: .continuous)
        return Button { onSelectDate(day.date) } label: {
            shape.fill(cellColor(level: intensityLevel(for: day)))
                .frame(width: cellSize, height: cellSize)
                .overlay {
                    if today || hover {
                        shape.inset(by: -1).strokeBorder(hover ? WidgetTheme.text : WidgetTheme.accent, lineWidth: 1)
                    }
                }
                .contentShape(Rectangle())
        }.buttonStyle(.plain).help(tooltipText(for: day)).accessibilityLabel(tooltipText(for: day))
            .onHover { inside in
                if inside { hoveredDay = day.id } else if hoveredDay == day.id { hoveredDay = nil }
            }
    }

    private func intensityLevel(for day: TaskHeatmapDay) -> Int {
        switch mode {
        case .count:
            if day.completedCount == 0 { return 0 }
            if day.completedCount == 1 { return 1 }
            if day.completedCount <= 3 { return 2 }
            if day.completedCount <= 5 { return 3 }
            return 4
        case .rate:
            guard day.totalCount > 0, day.completedCount > 0 else { return 0 }
            let r = day.completionRate
            if r < 0.35 { return 1 }
            if r < 0.65 { return 2 }
            if r < 1.0 { return 3 }
            return 4
        }
    }

    private func cellColor(level: Int) -> Color {
        let baseEmpty = colorScheme == .dark
            ? Color(red: 0.21, green: 0.19, blue: 0.19).opacity(0.85)
            : Color(red: 0.85, green: 0.82, blue: 0.80).opacity(0.85)
        switch level {
        case 0: return baseEmpty
        case 1: return WidgetTheme.accent.opacity(0.36)
        case 2: return WidgetTheme.accent.opacity(0.56)
        case 3: return WidgetTheme.accent.opacity(0.78)
        default: return WidgetTheme.accent
        }
    }

    private var legendView: some View {
        HStack(spacing: 3) {
            Text(mode == .count ? "少" : "0%")
                .font(.system(size: 9.5))
                .foregroundStyle(WidgetTheme.secondary.opacity(0.75))
            ForEach(0..<5, id: \.self) { lvl in
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(cellColor(level: lvl))
                    .frame(width: 7.5, height: 7.5)
            }
            Text(mode == .count ? "多" : "100%")
                .font(.system(size: 9.5))
                .foregroundStyle(WidgetTheme.secondary.opacity(0.75))
        }
    }

    private struct MonthMarker {
        let weekIndex: Int
        let label: String
        let spanWeeks: Int
    }

    private var monthMarkers: [MonthMarker] {
        let columns = weeks
        var starts: [(Int, String)] = []
        for (idx, col) in columns.enumerated() {
            if let first = col.compactMap({ $0 }).first {
                let label = "\(calendar.component(.month, from: first.date))月"
                if starts.last?.1 != label {
                    starts.append((idx, label))
                }
            }
        }
        return starts.enumerated().map { i, item in
            let nextIdx = i + 1 < starts.count ? starts[i + 1].0 : columns.count
            return MonthMarker(weekIndex: item.0, label: item.1, spanWeeks: max(1, nextIdx - item.0))
        }
    }

    private func markerWidth(_ marker: MonthMarker) -> CGFloat {
        CGFloat(marker.spanWeeks) * (cellSize + cellSpacing)
    }

    private func shortWeekday(_ date: Date) -> String {
        let symbols = ["日", "一", "二", "三", "四", "五", "六"]
        let idx = max(0, min(6, calendar.component(.weekday, from: date) - 1))
        return symbols[idx]
    }

    private func tooltipText(for day: TaskHeatmapDay) -> String {
        let dateText = "\(calendar.component(.month, from: day.date))月\(calendar.component(.day, from: day.date))日"
        if day.totalCount == 0 {
            return "\(dateText) · 无任务"
        }
        return "\(dateText) · 完成 \(day.completedCount)/\(day.totalCount) 项"
    }
}

// MARK: - Unified Footprint Hub

enum FootprintSection: String, CaseIterable, Identifiable {
    case heatmap = "任务热力"
    case habits = "日常习惯"
    case weight = "体重趋势"

    var id: String { rawValue }
}

struct FootprintHubView: View {
    let days: [TaskHeatmapDay]
    @ObservedObject var habitStore: DailyHabitStore
    let lifeOSModel: LifeOSModel?
    @Binding var section: FootprintSection
    let onSelectDate: (Date) -> Void

    @Namespace private var sectionNamespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var availableSections: [FootprintSection] {
        lifeOSModel == nil ? [.heatmap, .habits] : FootprintSection.allCases
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionPicker

            switch section {
            case .heatmap:
                VStack(alignment: .leading, spacing: 10) {
                    todaySummaryStrip
                    ActivityHeatmapView(days: days, onSelectDate: onSelectDate)
                }
            case .habits:
                DailyTrackerHubContent(store: habitStore)
            case .weight:
                if let lifeOSModel {
                    LifeOSWeightContent(model: lifeOSModel)
                } else {
                    DailyTrackerHubContent(store: habitStore)
                }
            }
        }
        .onAppear {
            if lifeOSModel == nil && section == .weight {
                section = .heatmap
            }
        }
    }

    private var sectionPicker: some View {
        HStack(spacing: 3) {
            ForEach(availableSections) { item in
                let active = section == item
                Button {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.8)) {
                        section = item
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: item == .heatmap ? "chart.bar.fill" : item == .habits ? "checkmark.circle" : "scalemass")
                        Text(item == .heatmap ? "任务" : item == .habits ? "习惯" : "体重")
                    }.accessibilityLabel(item.rawValue)
                        .font(.system(size: 11, weight: active ? .semibold : .regular))
                        .foregroundStyle(active ? WidgetTheme.accent : WidgetTheme.secondary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 30)
                        .background {
                            if active {
                                Capsule(style: .continuous)
                                    .fill(Color(nsColor: .controlBackgroundColor).opacity(0.9))
                                    .matchedGeometryEffect(id: "footprintSectionPill", in: sectionNamespace)
                            }
                        }
                        .contentShape(Capsule(style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .widgetGlassControl(interactive: false)
    }

    private var todaySummaryStrip: some View {
        let counterHabit = habitStore.habits.first(where: { $0.kind == .counter })
        let checkIns = habitStore.habits.filter { $0.kind == .checkIn }
        let checkInDone = checkIns.filter { habitStore.isCompleted($0) }.count

        return HStack(spacing: 6) {
            if let counterHabit {
                summaryChip(
                    icon: counterHabit.icon,
                    text: habitStore.formattedCompactProgress(for: counterHabit),
                    tint: counterHabit.tone.color
                ) {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.8)) {
                        section = .habits
                    }
                }
            }

            if !checkIns.isEmpty {
                summaryChip(
                    icon: checkInDone == checkIns.count ? "checkmark.circle.fill" : "circle.dashed",
                    text: "打卡 \(checkInDone)/\(checkIns.count)",
                    tint: WidgetTheme.accent
                ) {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.8)) {
                        section = .habits
                    }
                }
            }

            if let lifeOSModel {
                let weightText = lifeOSModel.today?.value.map { String(format: "%.1fkg", $0) } ?? "体重待记"
                summaryChip(
                    icon: "scalemass",
                    text: weightText,
                    tint: lifeOSModel.today == nil ? WidgetTheme.accent : WidgetTheme.secondary
                ) {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.8)) {
                        section = .weight
                    }
                }
            }
        }
    }

    private func summaryChip(
        icon: String,
        text: String,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(tint)
                Text(text)
                    .font(.system(size: 10.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(WidgetTheme.text)
                    .lineLimit(1)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity)
            .background(WidgetTheme.control, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}
