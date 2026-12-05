import SwiftUI

// MARK: - Liquid Wave & Bubble Effects

/// Horizontal or vertical liquid wave shape for water/counter progress fills.
struct LiquidWaveShape: Shape {
    var progress: Double
    var phase: Double
    var amplitude: CGFloat
    var vertical: Bool = true

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(progress, phase) }
        set {
            progress = newValue.first
            phase = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let clamped = min(max(progress, 0), 1)
        guard clamped > 0.001 else { return path }

        if vertical {
            let fillHeight = rect.height * clamped
            let baseY = rect.maxY - fillHeight
            let waveAmp = clamped >= 0.995 ? 0 : amplitude

            path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: baseY))

            let step: CGFloat = 3
            var x: CGFloat = rect.minX
            while x <= rect.maxX {
                let relativeX = x / max(1, rect.width)
                let y = baseY + sin(relativeX * .pi * 2.2 + phase) * waveAmp
                path.addLine(to: CGPoint(x: x, y: y))
                x += step
            }
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.closeSubpath()
        } else {
            let fillWidth = rect.width * clamped
            let baseX = rect.minX + fillWidth
            let waveAmp = clamped >= 0.995 ? 0 : amplitude

            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: baseX, y: rect.minY))

            let step: CGFloat = 2
            var y: CGFloat = rect.minY
            while y <= rect.maxY {
                let relativeY = y / max(1, rect.height)
                let x = baseX + sin(relativeY * .pi * 2.0 + phase) * waveAmp
                path.addLine(to: CGPoint(x: x, y: y))
                y += step
            }
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.closeSubpath()
        }
        return path
    }
}

private struct MicroBubbleSpec: Identifiable {
    let id: Int
    let xFraction: CGFloat
    let size: CGFloat
    let drift: CGFloat
    let delay: Double
}

/// Ephemeral rising bubbles triggered when adding water/progress. Zero idle cost.
struct BubbleBurstOverlay: View {
    let triggerToken: Int
    let tint: Color
    var compact: Bool = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var animating = false
    @State private var bubbles: [MicroBubbleSpec] = []

    var body: some View {
        GeometryReader { geo in
            ZStack {
                ForEach(bubbles) { bubble in
                    Circle()
                        .fill(Color.white.opacity(0.65))
                        .overlay {
                            Circle().strokeBorder(tint.opacity(0.45), lineWidth: 0.6)
                        }
                        .frame(width: bubble.size, height: bubble.size)
                        .position(
                            x: geo.size.width * bubble.xFraction + (animating ? bubble.drift : 0),
                            y: animating ? geo.size.height * 0.12 : geo.size.height * 0.88
                        )
                        .opacity(animating ? 0 : 0.9)
                        .scaleEffect(animating ? 1.15 : 0.45)
                        .animation(
                            .easeOut(duration: compact ? 0.55 : 0.80).delay(bubble.delay),
                            value: animating
                        )
                }
            }
        }
        .allowsHitTesting(false)
        .onChange(of: triggerToken) { _, newValue in
            guard newValue > 0, !reduceMotion else { return }
            let count = compact ? 4 : 6
            bubbles = (0..<count).map { idx in
                MicroBubbleSpec(
                    id: newValue * 10 + idx,
                    xFraction: CGFloat.random(in: 0.15...0.85),
                    size: compact ? CGFloat.random(in: 3.0...5.5) : CGFloat.random(in: 4.5...8.5),
                    drift: CGFloat.random(in: -10...10),
                    delay: Double(idx) * 0.045
                )
            }
            animating = false
            DispatchQueue.main.async {
                animating = true
            }
        }
    }
}

// MARK: - Todo Panel Compact Habit Rail

struct DailyHabitRailView: View {
    @ObservedObject var store: DailyHabitStore
    let selectedDate: Date
    let onOpenTrackerHub: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var showingQuickAdd = false

    private var dateLabel: String {
        Calendar.current.isDateInToday(selectedDate) ? "每日" : "当日"
    }

    private var displayedHabits: [DailyHabit] {
        store.orderedHabits(on: selectedDate)
    }

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(WidgetTheme.accent.opacity(0.85))
                    .frame(width: 3, height: 10)
                Text(dateLabel)
                    .font(.system(size: 11, weight: .semibold))
                    .tracking(0.4)
                    .foregroundStyle(WidgetTheme.secondary)
            }
            .fixedSize()

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(displayedHabits) { habit in
                        DailyHabitChip(
                            habit: habit,
                            store: store,
                            selectedDate: selectedDate,
                            onOpenTrackerHub: onOpenTrackerHub
                        )
                    }

                    Button {
                        showingQuickAdd = true
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(WidgetTheme.secondary)
                            .frame(width: 24, height: 24)
                            .background(WidgetTheme.control, in: Circle())
                            .overlay {
                                Circle().strokeBorder(WidgetTheme.border, lineWidth: 1)
                            }
                    }
                    .buttonStyle(.plain)
                    .help("添加每日习惯")
                    .popover(isPresented: $showingQuickAdd, arrowEdge: .bottom) {
                        QuickAddHabitPopover(store: store, isPresented: $showingQuickAdd)
                    }
                }
                .padding(.vertical, 2)
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.82), value: displayedHabits.map(\.id))
    }
}

private struct DailyHabitChip: View {
    let habit: DailyHabit
    @ObservedObject var store: DailyHabitStore
    let selectedDate: Date
    let onOpenTrackerHub: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var wavePhase: Double = 0
    @State private var isPressedScale: CGFloat = 1.0
    @State private var shimmerPhase: CGFloat = -0.4

    private var progress: Double { store.progress(for: habit, on: selectedDate) }
    private var completed: Bool { store.isCompleted(habit, on: selectedDate) }
    private var streak: Int { store.streak(for: habit) }
    private var burstToken: Int {
        store.lastBurstHabitID == habit.id ? store.lastBurstToken : 0
    }

    var body: some View {
        Button {
            if !reduceMotion {
                isPressedScale = 0.94
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.62)) {
                        isPressedScale = 1.0
                    }
                }
            }
            withAnimation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.72)) {
                store.toggleOrIncrement(habit.id, on: selectedDate)
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: completed ? "checkmark.circle.fill" : habit.icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(completed ? habit.tone.color : (habit.kind == .counter ? habit.tone.color : WidgetTheme.secondary))
                    .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))

                Text(store.formattedCompactProgress(for: habit, on: selectedDate))
                    .font(.system(size: 11, weight: completed ? .regular : .medium))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .foregroundStyle(completed ? WidgetTheme.secondary : WidgetTheme.text)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background {
                ZStack {
                    Capsule(style: .continuous)
                        .fill(WidgetTheme.control)

                    if habit.kind == .counter {
                        GeometryReader { _ in
                            LiquidWaveShape(
                                progress: progress,
                                phase: wavePhase,
                                amplitude: 2.2,
                                vertical: false
                            )
                            .fill(habit.tone.color.opacity(colorScheme == .dark ? 0.28 : 0.20))
                            .animation(reduceMotion ? nil : .spring(response: 0.55, dampingFraction: 0.72), value: progress)
                        }
                        .clipShape(Capsule(style: .continuous))
                    } else if completed {
                        Capsule(style: .continuous)
                            .fill(habit.tone.color.opacity(colorScheme == .dark ? 0.22 : 0.14))
                    }

                    if completed && !reduceMotion {
                        GeometryReader { geo in
                            LinearGradient(
                                colors: [.clear, Color.white.opacity(0.35), .clear],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                            .frame(width: 28)
                            .offset(x: geo.size.width * shimmerPhase)
                        }
                        .clipShape(Capsule(style: .continuous))
                    }

                    BubbleBurstOverlay(triggerToken: burstToken, tint: habit.tone.color, compact: true)
                        .clipShape(Capsule(style: .continuous))
                }
            }
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(
                        completed ? habit.tone.color.opacity(0.38) : WidgetTheme.border,
                        lineWidth: 1
                    )
            }
            .scaleEffect(isPressedScale)
            .opacity(completed ? 0.82 : 1.0)
        }
        .buttonStyle(.plain)
        .help(streak > 0 ? "已连续完成 \(streak) 天 · 右键更多操作" : (habit.kind == .counter ? "点击 +\(Int(habit.stepValue))\(habit.unit) · 右键撤销或更多" : "点击打卡 · 右键更多操作"))
        .onChange(of: burstToken) { _, _ in
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.9)) {
                wavePhase += .pi * 2
            }
        }
        .onChange(of: completed) { _, isDone in
            if isDone && !reduceMotion {
                shimmerPhase = -0.35
                withAnimation(.easeInOut(duration: 0.95)) {
                    shimmerPhase = 1.2
                }
            }
        }
        .contextMenu {
            if habit.kind == .counter {
                Button("+\(Int(habit.stepValue)) \(habit.unit)") {
                    store.increment(habit.id, on: selectedDate)
                }
                Button("+\(Int(habit.stepValue * 2)) \(habit.unit)") {
                    store.increment(habit.id, amount: habit.stepValue * 2, on: selectedDate)
                }
                Button("-\(Int(habit.stepValue)) \(habit.unit)（撤销）") {
                    store.decrement(habit.id, on: selectedDate)
                }
                Divider()
            }
            Button("重置当日") {
                store.resetToday(habit.id, on: selectedDate)
            }
            Button("在「足迹」中查看详情") {
                onOpenTrackerHub()
            }
        }
    }
}

private enum HabitIconCatalog {
    static let symbols: [String] = [
        "checkmark.circle.fill", "drop.fill", "pills.fill", "cross.case.fill",
        "figure.mind.and.body", "figure.run", "figure.walk", "dumbbell.fill",
        "heart.fill", "bed.double.fill", "alarm.fill", "timer",
        "book.fill", "graduationcap.fill", "pencil.and.outline", "brain.head.profile",
        "headphones", "laptopcomputer", "cup.and.saucer.fill", "fork.knife",
        "leaf.fill", "sun.max.fill", "moon.stars.fill", "flame.fill"
    ]
}

private struct HabitIconPickerGrid: View {
    @Binding var selectedIcon: String
    @Binding var selectedTone: DailyHabitTone

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 8)

    var body: some View {
        LazyVGrid(columns: columns, spacing: 6) {
            ForEach(HabitIconCatalog.symbols, id: \.self) { symbol in
                let isSelected = selectedIcon == symbol
                Button {
                    selectedIcon = symbol
                    if symbol == "drop.fill" { selectedTone = .water }
                } label: {
                    Image(systemName: symbol)
                        .font(.system(size: 12))
                        .foregroundStyle(isSelected ? selectedTone.color : WidgetTheme.secondary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 26)
                        .background(
                            isSelected ? selectedTone.color.opacity(0.16) : WidgetTheme.control,
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(isSelected ? selectedTone.color.opacity(0.45) : .clear, lineWidth: 1)
                        }
                        .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
    }
}

private struct QuickAddHabitPopover: View {
    @ObservedObject var store: DailyHabitStore
    @Binding var isPresented: Bool

    @State private var title = ""
    @State private var kind: DailyHabitKind = .checkIn
    @State private var icon = "checkmark.circle.fill"
    @State private var targetText = "2000"
    @State private var stepText = "250"
    @State private var unit = "ml"
    @State private var tone: DailyHabitTone = .amber

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("新建每日习惯")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(WidgetTheme.text)

            Picker("", selection: $kind) {
                ForEach(DailyHabitKind.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            TextField("名称（如：吃维生素 / 拉伸）", text: $title)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .padding(8)
                .background(WidgetTheme.control, in: RoundedRectangle(cornerRadius: 8))

            HabitIconPickerGrid(selectedIcon: $icon, selectedTone: $tone)

            HStack(spacing: 8) {
                Text("主题色")
                    .font(.system(size: 10.5))
                    .foregroundStyle(WidgetTheme.secondary)
                ForEach(DailyHabitTone.allCases) { item in
                    Button {
                        tone = item
                    } label: {
                        Circle()
                            .fill(item.color)
                            .frame(width: 14, height: 14)
                            .overlay {
                                if tone == item {
                                    Circle().strokeBorder(.white, lineWidth: 1.5)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }

            if kind == .counter {
                HStack(spacing: 6) {
                    TextField("目标", text: $targetText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .padding(6)
                        .background(WidgetTheme.control, in: RoundedRectangle(cornerRadius: 6))
                    TextField("每次+", text: $stepText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .padding(6)
                        .background(WidgetTheme.control, in: RoundedRectangle(cornerRadius: 6))
                    TextField("单位", text: $unit)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11))
                        .frame(width: 44)
                        .padding(6)
                        .background(WidgetTheme.control, in: RoundedRectangle(cornerRadius: 6))
                }
            }

            HStack {
                Spacer()
                Button("取消") {
                    isPresented = false
                }
                .buttonStyle(.plain)
                .font(.system(size: 11))
                .foregroundStyle(WidgetTheme.secondary)

                Button("添加") {
                    store.addHabit(
                        title: title,
                        icon: icon,
                        kind: kind,
                        targetValue: Double(targetText) ?? 1,
                        stepValue: Double(stepText) ?? 1,
                        unit: unit,
                        tone: tone
                    )
                    isPresented = false
                }
                .buttonStyle(LifeOSPrimaryButtonStyle())
                .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(12)
        .frame(width: 248)
    }
}

// MARK: - Tracker Hub ("追踪" Tab)

struct DailyTrackerHubContent: View {
    @ObservedObject var store: DailyHabitStore

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(WidgetTheme.cardOpacityKey) private var cardOpacity: Double = WidgetTheme.defaultCardOpacity
    @State private var showingAddForm = false

    private var counterHabits: [DailyHabit] {
        store.habits.filter { $0.kind == .counter }
    }

    private var checkInHabits: [DailyHabit] {
        store.habits.filter { $0.kind == .checkIn }
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(counterHabits) { habit in
                    CounterTrackerHeroCard(habit: habit, store: store)
                }

                if !checkInHabits.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("每日打卡")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(WidgetTheme.secondary)
                            Spacer()
                            let doneCount = checkInHabits.filter { store.isCompleted($0) }.count
                            Text("\(doneCount)/\(checkInHabits.count)")
                                .font(.system(size: 11, weight: .medium, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(WidgetTheme.secondary)
                        }
                        .padding(.horizontal, 2)

                        ForEach(checkInHabits) { habit in
                            CheckInTrackerCard(habit: habit, store: store)
                        }
                    }
                }

                if showingAddForm {
                    InlineAddHabitCard(store: store, isPresented: $showingAddForm)
                } else {
                    Button {
                        withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.8)) {
                            showingAddForm = true
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "plus.circle.fill")
                                .font(.system(size: 12))
                            Text("新增每日追踪项")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .foregroundStyle(WidgetTheme.accent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(WidgetTheme.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.bottom, 8)
            .frame(maxWidth: 480)
            .frame(maxWidth: .infinity)
        }
    }
}

private struct CounterTrackerHeroCard: View {
    let habit: DailyHabit
    @ObservedObject var store: DailyHabitStore

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(WidgetTheme.cardOpacityKey) private var cardOpacity: Double = WidgetTheme.defaultCardOpacity
    @State private var wavePhase: Double = 0
    @State private var shimmerPhase: CGFloat = -0.35

    private var progress: Double { store.progress(for: habit) }
    private var completed: Bool { store.isCompleted(habit) }
    private var streak: Int { store.streak(for: habit) }
    private var days: [HabitDaySummary] { store.last7Days(for: habit) }
    private var burstToken: Int {
        store.lastBurstHabitID == habit.id ? store.lastBurstToken : 0
    }

    var body: some View {
        let clamped = min(max(cardOpacity, 0.05), 0.95)
        let cardBase = colorScheme == .dark
            ? Color(red: 0.09, green: 0.08, blue: 0.08).opacity(clamped)
            : Color.white.opacity(clamped)

        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: habit.icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(habit.tone.color)
                    .frame(width: 26, height: 26)
                    .background(habit.tone.color.opacity(0.14), in: Circle())

                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(habit.title)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(WidgetTheme.text)
                        if completed {
                            Text("已达标 ✓")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(habit.tone.color)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(habit.tone.color.opacity(0.14), in: Capsule())
                        }
                    }
                    Text(store.formattedReadout(for: habit))
                        .font(.system(size: 18, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .foregroundStyle(WidgetTheme.text)
                }

                Spacer(minLength: 4)

                if streak > 0 {
                    Label("\(streak)天", systemImage: "flame.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(WidgetTheme.accent)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(WidgetTheme.accent.opacity(0.12), in: Capsule())
                }

                Menu {
                    Button("重置今日") { store.resetToday(habit.id) }
                    Button("删除此追踪", role: .destructive) { store.deleteHabit(habit.id) }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(WidgetTheme.secondary)
                        .frame(width: 22, height: 22)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .frame(width: 22, height: 22)
            }

            // Quick action buttons
            HStack(spacing: 8) {
                Button {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.68)) {
                        store.increment(habit.id)
                    }
                } label: {
                    Text("+\(Int(habit.stepValue))\(habit.unit)")
                        .font(.system(size: 11, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(habit.tone.color, in: Capsule())
                }
                .buttonStyle(.plain)

                Button {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.68)) {
                        store.increment(habit.id, amount: habit.stepValue * 2)
                    }
                } label: {
                    Text("+\(Int(habit.stepValue * 2))\(habit.unit)")
                        .font(.system(size: 11, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(habit.tone.color)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(habit.tone.color.opacity(0.14), in: Capsule())
                }
                .buttonStyle(.plain)

                if store.value(for: habit) > 0 {
                    Button {
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) {
                            store.decrement(habit.id)
                        }
                    } label: {
                        Text("-\(Int(habit.stepValue))")
                            .font(.system(size: 10, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(WidgetTheme.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(WidgetTheme.control, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("撤销上一次")
                }

                Spacer()
                Text("\(Int((progress * 100).rounded()))%")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(habit.tone.color)
            }

            // 7-day bar spotlight
            let maxVal = max(habit.targetValue, days.map(\.value).max() ?? habit.targetValue)
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(days) { day in
                    let hRatio = maxVal > 0 ? day.value / maxVal : 0
                    let highlight = day.isToday || day.isCompleted
                    VStack(spacing: 3) {
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(
                                day.isToday
                                    ? habit.tone.color
                                    : (day.isCompleted ? habit.tone.color.opacity(0.65) : WidgetTheme.secondary.opacity(0.22))
                            )
                            .frame(height: max(3, CGFloat(hRatio) * 26))
                            .opacity(highlight ? 1.0 : 0.72)
                        Text(day.label)
                            .font(.system(size: 9, weight: day.isToday ? .semibold : .regular))
                            .foregroundStyle(day.isToday ? WidgetTheme.text : WidgetTheme.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .help("\(day.id)：\(Int(day.value)) \(habit.unit)")
                }
            }
            .padding(.top, 2)
        }
        .padding(12)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(cardBase)

                // Dual-layer animated wave tank
                LiquidWaveShape(
                    progress: progress,
                    phase: wavePhase,
                    amplitude: 4.5,
                    vertical: true
                )
                .fill(habit.tone.color.opacity(colorScheme == .dark ? 0.18 : 0.13))
                .animation(reduceMotion ? nil : .spring(response: 0.65, dampingFraction: 0.72), value: progress)

                LiquidWaveShape(
                    progress: progress,
                    phase: wavePhase + .pi * 0.85,
                    amplitude: 3.2,
                    vertical: true
                )
                .fill(habit.tone.color.opacity(colorScheme == .dark ? 0.12 : 0.08))
                .animation(reduceMotion ? nil : .spring(response: 0.75, dampingFraction: 0.75), value: progress)

                if completed && !reduceMotion {
                    GeometryReader { geo in
                        LinearGradient(
                            colors: [.clear, Color.white.opacity(0.28), .clear],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(width: 56)
                        .offset(x: geo.size.width * shimmerPhase)
                    }
                }

                BubbleBurstOverlay(triggerToken: burstToken, tint: habit.tone.color, compact: false)
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    completed ? habit.tone.color.opacity(0.35) : WidgetTheme.border,
                    lineWidth: 1
                )
        }
        .onChange(of: burstToken) { _, _ in
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 1.4)) {
                wavePhase += .pi * 2.5
            }
        }
        .onChange(of: completed) { _, isDone in
            if isDone && !reduceMotion {
                shimmerPhase = -0.35
                withAnimation(.easeInOut(duration: 1.1)) {
                    shimmerPhase = 1.25
                }
            }
        }
    }
}

private struct CheckInTrackerCard: View {
    let habit: DailyHabit
    @ObservedObject var store: DailyHabitStore

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(WidgetTheme.cardOpacityKey) private var cardOpacity: Double = WidgetTheme.defaultCardOpacity

    private var completed: Bool { store.isCompleted(habit) }
    private var streak: Int { store.streak(for: habit) }
    private var days: [HabitDaySummary] { store.last7Days(for: habit) }

    var body: some View {
        let clamped = min(max(cardOpacity, 0.05), 0.95)
        let cardBase = colorScheme == .dark
            ? Color(red: 0.09, green: 0.08, blue: 0.08).opacity(clamped)
            : Color.white.opacity(clamped)

        HStack(spacing: 10) {
            Button {
                withAnimation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.68)) {
                    store.toggleOrIncrement(habit.id)
                }
            } label: {
                Image(systemName: completed ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(completed ? habit.tone.color : WidgetTheme.secondary)
                    .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: habit.icon)
                        .font(.system(size: 11))
                        .foregroundStyle(habit.tone.color)
                    Text(habit.title)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(WidgetTheme.text)
                    if streak > 0 {
                        Text("🔥 \(streak)天")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(WidgetTheme.accent)
                    }
                }

                HStack(spacing: 6) {
                    ForEach(days) { day in
                        VStack(spacing: 2) {
                            Circle()
                                .fill(day.isCompleted ? habit.tone.color : WidgetTheme.secondary.opacity(0.20))
                                .frame(width: 7, height: 7)
                            Text(day.label)
                                .font(.system(size: 8))
                                .foregroundStyle(day.isToday ? WidgetTheme.text : WidgetTheme.secondary)
                        }
                    }
                }
            }

            Spacer(minLength: 4)

            Menu {
                Button("重置今日") { store.resetToday(habit.id) }
                Button("删除此习惯", role: .destructive) { store.deleteHabit(habit.id) }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(WidgetTheme.secondary)
                    .frame(width: 22, height: 22)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 22, height: 22)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(cardBase, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(completed ? habit.tone.color.opacity(0.32) : WidgetTheme.border, lineWidth: 1)
        }
    }
}

private struct InlineAddHabitCard: View {
    @ObservedObject var store: DailyHabitStore
    @Binding var isPresented: Bool

    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(WidgetTheme.cardOpacityKey) private var cardOpacity: Double = WidgetTheme.defaultCardOpacity
    @State private var title = ""
    @State private var kind: DailyHabitKind = .checkIn
    @State private var icon = "checkmark.circle.fill"
    @State private var targetText = "2000"
    @State private var stepText = "250"
    @State private var unit = "ml"
    @State private var tone: DailyHabitTone = .amber

    var body: some View {
        let clamped = min(max(cardOpacity, 0.05), 0.95)
        let cardBase = colorScheme == .dark
            ? Color(red: 0.09, green: 0.08, blue: 0.08).opacity(clamped)
            : Color.white.opacity(clamped)

        VStack(alignment: .leading, spacing: 9) {
            Picker("", selection: $kind) {
                ForEach(DailyHabitKind.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            TextField("名称（如：吃维生素 / 喝水 / 拉伸）", text: $title)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .padding(8)
                .background(WidgetTheme.control, in: RoundedRectangle(cornerRadius: 8))

            HabitIconPickerGrid(selectedIcon: $icon, selectedTone: $tone)

            HStack(spacing: 8) {
                Text("主题色")
                    .font(.system(size: 10.5))
                    .foregroundStyle(WidgetTheme.secondary)
                ForEach(DailyHabitTone.allCases) { item in
                    Button {
                        tone = item
                    } label: {
                        Circle()
                            .fill(item.color)
                            .frame(width: 14, height: 14)
                            .overlay {
                                if tone == item {
                                    Circle().strokeBorder(.white, lineWidth: 1.5)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }

            if kind == .counter {
                HStack(spacing: 6) {
                    TextField("目标", text: $targetText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .padding(7)
                        .background(WidgetTheme.control, in: RoundedRectangle(cornerRadius: 7))
                    TextField("步长", text: $stepText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .padding(7)
                        .background(WidgetTheme.control, in: RoundedRectangle(cornerRadius: 7))
                    TextField("单位", text: $unit)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11))
                        .frame(width: 48)
                        .padding(7)
                        .background(WidgetTheme.control, in: RoundedRectangle(cornerRadius: 7))
                }
            }

            HStack {
                Spacer()
                Button("取消") { isPresented = false }
                    .buttonStyle(.plain)
                    .font(.system(size: 11))
                    .foregroundStyle(WidgetTheme.secondary)
                Button("保存") {
                    store.addHabit(
                        title: title,
                        icon: icon,
                        kind: kind,
                        targetValue: Double(targetText) ?? 1,
                        stepValue: Double(stepText) ?? 1,
                        unit: unit,
                        tone: tone
                    )
                    isPresented = false
                }
                .buttonStyle(LifeOSPrimaryButtonStyle())
                .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(12)
        .background(cardBase, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(WidgetTheme.border, lineWidth: 1)
        }
    }
}
