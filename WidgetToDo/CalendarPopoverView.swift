import SwiftUI
import AppKit

/// 月历弹层的单日印记：只表达「有无」，不表达数量。
struct CalendarDayMark: Equatable {
    let hasTasks: Bool
    let hasJournal: Bool

    var isEmpty: Bool { !hasTasks && !hasJournal }
}

/// 月历弹层所属的模块上下文：决定展示哪一类专属印记。
/// 待办 tab 只显示任务印记（棕点），日记 tab 只显示日记印记（蓝横），
/// 两者永不混排；视觉框架保持一致，靠印记样式直观区分内容类型。
enum CalendarMarkContext {
    case todo
    case journal
}

/// 方案二「暖纸」月历弹层：点日期行展开，按月展示每一天，
/// 印记按模块上下文显示——待办 tab 带任务圆点、日记 tab 带日记短横；点某天跳转到该日期。
/// 日期↔星期几的映射与补位全部委托给 `MonthGridCalculator`（纯计算，可单测），
/// 网格用真实连续日期填充：相邻月日期浅灰补位，任何月份都不出现镂空。
struct CalendarPopoverView: View {
    let language: AppLanguage
    /// 当月任意一天（内部归一到当月 1 号）。
    let month: Date
    let selectedDate: Date
    /// day -> 印记（只示有无），仅当前展示月份的日期有印记。
    let marks: [Int: CalendarDayMark]
    /// 当前模块上下文：决定印记/图例/统计条只展示对应类型。
    let context: CalendarMarkContext
    let textProvider: (AppText.Key) -> String
    let onPickDay: (Date) -> Void
    let onChangeMonth: (Int) -> Void
    let onPickToday: () -> Void

    private let gridCalculator = MonthGridCalculator()

    private var monthStart: Date {
        gridCalculator.monthStart(containing: month)
    }

    private static let monthTitleFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "y年M月"
        return formatter
    }()

    private var monthTitle: String {
        let formatter = Self.monthTitleFormatter
        let previous = formatter.locale
        formatter.locale = language.locale
        let title = formatter.string(from: monthStart)
        formatter.locale = previous
        return title
    }

    /// 当前上下文的印记天数：待办 tab 数任务天数，日记 tab 数日记天数。
    private var contextMarkDays: Int {
        switch context {
        case .todo:
            return marks.values.filter(\.hasTasks).count
        case .journal:
            return marks.values.filter(\.hasJournal).count
        }
    }

    static func preferredHeight(for month: Date) -> CGFloat {
        let weeks = MonthGridCalculator().gridDays(forMonthContaining: month).count / 7
        return 132 + CGFloat(weeks) * (dayCellHeight + 2)
    }

    var body: some View {
        ViewThatFits(in: .vertical) {
            calendarContent.fixedSize(horizontal: false, vertical: true)
            ScrollView(.vertical) { calendarContent }
                .defaultScrollAnchor(.top)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .background(calendarBackground)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .shadow(color: .black.opacity(0.13), radius: 18, y: 7)
        .textSelection(.disabled)
        .cursor(.arrow)
    }

    private var calendarContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            header

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 7), spacing: 2) {
                ForEach(MonthGridCalculator.weekdaySymbols(
                    firstWeekday: gridCalculator.calendar.firstWeekday,
                    locale: language.locale
                ), id: \.self) { symbol in
                    Text(symbol)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(WidgetTheme.secondary)
                        .frame(maxWidth: .infinity)
                }

                ForEach(gridCalculator.gridDays(forMonthContaining: month), id: \.self) { cell in
                    dayCell(cell)
                }
            }

            footer
        }
        .padding(14)
    }

    private var calendarBackground: some View {
        RoundedRectangle(cornerRadius: 18, style: .continuous)
            .fill(.thickMaterial)
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(WidgetTheme.shell.opacity(0.30))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(WidgetTheme.border, lineWidth: 1)
            }
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text(monthTitle)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(WidgetTheme.text)

                // 图例按模块上下文只显示对应一项：待办→● 任务，日记→▬ 日记。
                HStack(spacing: 3) {
                    switch context {
                    case .todo:
                        Circle()
                            .fill(WidgetTheme.accent)
                            .frame(width: 3, height: 3)
                        Text(textProvider(.taskLabel))
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(WidgetTheme.secondary)
                    case .journal:
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(WidgetTheme.journalAccent)
                            .frame(width: 5, height: 2.5)
                        Text(textProvider(.journalTab))
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(WidgetTheme.secondary)
                    }
                }
            }

            Spacer(minLength: 8)

            HStack(spacing: 4) {
                Button {
                    onPickToday()
                } label: {
                    Text(textProvider(.backToToday))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(WidgetTheme.accent)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 4)
                        .background(
                            Capsule(style: .continuous)
                                .fill(Color.white)
                        )
                        .overlay(
                            Capsule(style: .continuous)
                                .stroke(WidgetTheme.border, lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
                .cursor(.pointingHand)

                monthArrow(direction: -1)
                monthArrow(direction: 1)
            }
        }
        .padding(.bottom, 8)
    }

    private func monthArrow(direction: Int) -> some View {
        Button {
            onChangeMonth(direction)
        } label: {
            Image(systemName: direction < 0 ? "chevron.left" : "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(WidgetTheme.secondary)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .cursor(.pointingHand)
    }

    // MARK: - Day Cells

    private static let dayCellHeight: CGFloat = 38

    private func dayCell(_ cell: MonthGridCalculator.GridDay) -> some View {
        let date = cell.date
        let day = gridCalculator.calendar.component(.day, from: date)
        let isSelected = gridCalculator.calendar.isDate(date, inSameDayAs: selectedDate)
        let isToday = gridCalculator.calendar.isDateInToday(date)
        let mark = cell.isInMonth ? marks[day] : nil

        return Button {
            onPickDay(date)
        } label: {
            VStack(spacing: 2) {
                Text("\(day)")
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(
                        isSelected
                            ? Color.white
                            : (cell.isInMonth
                                ? WidgetTheme.text
                                : WidgetTheme.secondary.opacity(0.55))
                    )

                markIndicator(mark, isSelected: isSelected)
            }
            .frame(maxWidth: .infinity)
            .frame(height: CalendarPopoverView.dayCellHeight)
            .background(
                Group {
                    if isSelected {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(WidgetTheme.accent)
                    }
                }
            )
            .overlay(
                Group {
                    if isToday && !isSelected {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .stroke(WidgetTheme.accent, lineWidth: 1.5)
                    }
                }
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .cursor(.pointingHand)
    }

    /// 当前上下文是否该显示该格印记：待办 tab 看有任务，日记 tab 看有日记。
    private func shouldShowMark(_ mark: CalendarDayMark?) -> Bool {
        switch context {
        case .todo: return mark?.hasTasks == true
        case .journal: return mark?.hasJournal == true
        }
    }

    @ViewBuilder
    private func markIndicator(_ mark: CalendarDayMark?, isSelected: Bool) -> some View {
        // 印记按模块上下文只显示对应类型：待办 tab 只画任务圆点，
        // 日记 tab 只画日记短横，两类印记不会同时出现在同一格。
        if shouldShowMark(mark) {
            Group {
                switch context {
                case .todo:
                    Circle()
                        .fill(
                            isSelected
                                ? Color.white.opacity(0.85)
                                : WidgetTheme.accent
                        )
                        .frame(width: 3, height: 3)
                case .journal:
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(
                            isSelected
                                ? Color.white.opacity(0.85)
                                : WidgetTheme.journalAccent
                        )
                        .frame(width: 5, height: 2.5)
                }
            }
            .frame(height: 3)
        } else {
            Color.clear.frame(height: 3)
        }
    }

    // MARK: - Footer

    private var footer: some View {
        // 统计条按模块上下文只统计/展示对应维度的天数。
        HStack {
            switch context {
            case .todo:
                Text(String(format: textProvider(.calendarDaysWithTasks), "\(contextMarkDays)"))
                    .frame(maxWidth: .infinity, alignment: .leading)
            case .journal:
                Text(String(format: textProvider(.calendarDaysWithJournal), "\(contextMarkDays)"))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .font(.system(size: 10.5, weight: .medium))
        .foregroundStyle(WidgetTheme.secondary)
        .padding(.top, 8)
        .padding(.horizontal, 2)
        .overlay(
            Rectangle()
                .fill(WidgetTheme.border)
                .frame(height: 0.5)
                .offset(y: -4),
            alignment: .top
        )
    }
}

extension View {
    /// 悬停时把系统光标固定为指定形状：macOS 的 SwiftUI `Text` 悬停默认呈
    /// 文本选取光标（I-beam），交互区需要显式覆盖。
    ///
    /// 用 `push()`/`pop()` 光标栈而不是 `set()`：嵌套视图（如弹层容器=箭头、
    /// 内部日期格=手型）进入时各自 push，退出时 pop 自动回到上一层光标，
    /// 不会互相踩掉；`set()` 在嵌套+快速移动时会把光标卡在错误形状。
    func cursor(_ shape: NSCursor) -> some View {
        onHover { hovering in
            if hovering {
                shape.push()
            } else {
                NSCursor.pop()
            }
        }
    }
}
