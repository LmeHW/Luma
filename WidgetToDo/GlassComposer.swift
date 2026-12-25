import SwiftUI

struct GlassComposer<Controls: View>: View {
    let symbol: String
    let prompt: String
    @Binding var title: String
    let busy: Bool
    let blocked: Bool
    let cancel: (() -> Void)?
    let submit: () -> Void
    var priorityField: TaskChoiceField? = nil
    var prioritySelection: Binding<String?>? = nil
    @ViewBuilder let controls: () -> Controls
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var ready: Bool {
        !blocked && !busy && !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    var body: some View {
        VStack(spacing: 12) {
            HStack(alignment: .top, spacing: 9) {
                Image(systemName: symbol).foregroundStyle(WidgetTheme.accent)
                    .font(.system(size: 14, weight: .medium)).frame(height: 25)
                TextField(prompt, text: $title, axis: .vertical)
                    .textFieldStyle(.plain).font(.system(size: 14, weight: .medium))
                    .lineLimit(1...4).focused($focused).padding(.vertical, 4)
                    .onSubmit { if ready { submit() } }
                    .onExitCommand { if let cancel { cancel() } else { focused = false } }
                if let cancel {
                    Button(action: cancel) {
                        Image(systemName: "xmark").font(.system(size: 10, weight: .semibold))
                            .frame(width: 25, height: 25).background(WidgetTheme.control, in: Circle())
                    }.buttonStyle(.plain).foregroundStyle(WidgetTheme.secondary).help("取消")
                }
            }
            if let priorityField, let prioritySelection {
                PriorityStrip(field: priorityField, selection: prioritySelection)
            }
            HStack(spacing: 6) {
                controls()
                Spacer(minLength: 0)
                Button(action: submit) {
                    ZStack {
                        Circle().fill(ready ? WidgetTheme.accent : WidgetTheme.control)
                        if busy { ProgressView().controlSize(.mini) }
                        else {
                            Image(systemName: "arrow.up").font(.system(size: 14, weight: .bold))
                                .foregroundStyle(ready ? WidgetTheme.adaptive(0xFFFFFF, 0x251406) : WidgetTheme.secondary)
                        }
                    }.frame(width: 30, height: 30).contentShape(Circle())
                }.buttonStyle(.plain).disabled(!ready).help("保存").accessibilityLabel("保存")
            }
        }.padding(14).tint(WidgetTheme.accent).disabled(busy)
        .modifier(LumaGlass(radius: 19, focused: focused))
        .modifier(ComposerInk(radius: 19))
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: focused)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: ready)
        .onAppear { if cancel != nil { focused = true } }
    }
}

struct ComposerDate: View {
    let date: Date?
    let pick: (Date) -> Void
    var clear: (() -> Void)? = nil
    @State private var open = false
    @State private var month = Date()
    private let grid = MonthGridCalculator()
    private func choose(_ day: Date) { pick(day); open = false }
    var body: some View {
        Button {
            month = grid.monthStart(containing: date ?? Date())
            open = true
        } label: {
            Label(date.map { grid.calendar.isDateInToday($0) ? "今天" : $0.formatted(.dateTime.year(.twoDigits).month(.twoDigits).day(.twoDigits)) } ?? "截止日期", systemImage: "calendar")
                .font(.system(size: 11, weight: .medium)).lineLimit(1)
                .padding(.horizontal, 10).frame(height: 29)
                .background(WidgetTheme.accent.opacity(0.11), in: Capsule())
        }.buttonStyle(.plain).foregroundStyle(WidgetTheme.accent)
        .popover(isPresented: $open) {
            VStack(spacing: 9) {
                HStack {
                    Text(month.formatted(.dateTime.year().month(.wide))).font(.headline)
                    Spacer()
                    ForEach([-1, 1], id: \.self) { step in
                        Button { month = grid.calendar.date(byAdding: .month, value: step, to: month) ?? month } label: {
                            Image(systemName: step < 0 ? "chevron.left" : "chevron.right")
                                .frame(width: 28, height: 28).contentShape(Circle())
                        }.widgetGlassControl().help(step < 0 ? "上个月" : "下个月")
                    }
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 7), spacing: 3) {
                    ForEach(Array("一二三四五六日"), id: \.self) { day in
                        Text(String(day)).font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(grid.gridDays(forMonthContaining: month), id: \.date) { cell in
                        let selected = date.map { grid.calendar.isDate($0, inSameDayAs: cell.date) } ?? false
                        Button { choose(cell.date) } label: {
                            Text(String(grid.calendar.component(.day, from: cell.date)))
                                .font(.system(size: 12, weight: selected ? .bold : .regular)).monospacedDigit()
                                .foregroundStyle(selected ? WidgetTheme.adaptive(0xFFFFFF, 0x251406) : cell.isInMonth ? WidgetTheme.text : WidgetTheme.secondary)
                                .frame(width: 29, height: 29)
                                .background(selected ? WidgetTheme.accent : Color.clear, in: Circle())
                                .overlay { if grid.calendar.isDateInToday(cell.date) { Circle().stroke(WidgetTheme.accent) } }
                                .contentShape(Circle())
                        }.accessibilityLabel(cell.date.formatted(date: .complete, time: .omitted))
                    }
                }
                Divider()
                HStack {
                    Button("今天") { choose(Date()) }
                    Button("明天") { choose(grid.calendar.date(byAdding: .day, value: 1, to: Date()) ?? Date()) }
                    Spacer()
                    if let clear, date != nil { Button("清除") { clear(); open = false }.foregroundStyle(.secondary) }
                }.font(.system(size: 12, weight: .medium)).foregroundStyle(WidgetTheme.accent)
            }.buttonStyle(.plain).frame(width: 242).padding(15)
        }
    }
}
