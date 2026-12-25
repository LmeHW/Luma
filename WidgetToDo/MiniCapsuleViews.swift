import SwiftUI

struct MiniCapsuleContainer<Leading: View>: View {
    let title: String
    let subtitle: String
    let onExpand: () -> Void
    let onClose: () -> Void
    @ViewBuilder let leading: Leading

    var body: some View {
        HStack(spacing: 9) {
            leading
                .frame(width: 24, height: 24)

            HStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(MiniCapsulePalette.titleText)
                    .lineLimit(1)
                    .layoutPriority(1)
                Text(subtitle)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(MiniCapsulePalette.subtitleText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 2) {
                Button {
                    onExpand()
                } label: {
                    Image(systemName: "chevron.up")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(MiniCapsulePalette.actionText)
                        .frame(width: 22, height: 22)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)

                Button {
                    onClose()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(MiniCapsulePalette.actionText)
                        .frame(width: 22, height: 22)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .frame(width: 236, height: 42)
        .modifier(MiniCapsuleGlassModifier())
        .shadow(color: Color.black.opacity(0.18), radius: 10, x: 0, y: 4)
        .contentShape(Capsule())
        .onTapGesture {
            onExpand()
        }
        .simultaneousGesture(WindowDragGesture())
    }
}

private struct MiniCapsuleGlassModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(WidgetTheme.glassOpacityKey) private var glassOpacity: Double = WidgetTheme.defaultGlassOpacity
    @AppStorage(WidgetTheme.glassBlurKey) private var glassBlur: Double = WidgetTheme.defaultGlassBlur

    func body(content: Content) -> some View {
        let clampedTint = min(max(glassOpacity, 0.0), 0.85)
        let clampedBlur = min(max(glassBlur, 0.0), 1.0)
        let tint = colorScheme == .dark
            ? Color(red: 0.05, green: 0.04, blue: 0.04).opacity(clampedTint * 0.72)
            : Color(red: 0.96, green: 0.95, blue: 0.94).opacity(clampedTint * 0.72)
        content
            .background {
                ZStack {
                    if clampedBlur > 0.01 {
                        WidgetWindowMaterial(alpha: clampedBlur)
                    }
                    if clampedTint > 0.01 {
                        Capsule().fill(tint)
                    }
                    if #available(macOS 26, *) {
                        Color.clear.glassEffect(.clear, in: Capsule())
                    }
                }
            }
            .clipShape(Capsule())
    }
}

struct TodoMiniCapsuleView: View {
    @ObservedObject var model: TodoListViewModel
    let projectIDs: Set<String>
    @ObservedObject private var capture = MiniCapture.shared
    @State private var target: Bool?
    @State private var intent = MiniEdgeIntent()
    private var canFade: Bool {
        avoid && !opaque && target == nil && undoID == nil && capture.notice == nil
    }
    @AppStorage("miniAvoid") private var avoid = true
    @AppStorage("miniRelay") private var relay = true
    let project: (TaskItem) -> String?
    let onExpand: () -> Void
    let onClose: () -> Void
    let onLevelChange: () -> Void
    @AppStorage("miniFloats") private var floats = true
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @State private var undoID: String?
    @State private var hovering = false

    private static let size = CGSize(width: MiniModeLayoutEngine.defaultMiniSize.width - 4, height: 50)
    private var queue: [TaskItem] { TaskSorting.sort(model.tasks.filter { !$0.isDone }) }
    private var current: TaskItem? { queue.first { $0.id == model.miniFocusID } ?? queue.first }
    private var undo: TaskItem? { model.tasks.first { $0.id == undoID && $0.isDone } }
    private var day: String {
        Calendar.current.isDateInToday(model.selectedDate) ? "今天" :
            model.selectedDate.formatted(.dateTime.month(.defaultDigits).day())
    }
    private var motion: Animation? { reduced ? nil : .spring(response: 0.32, dampingFraction: 0.85) }

    private func finish(_ item: TaskItem) {
        guard undoID == nil else { return }
        let next = relay ? MiniRelay.next(after: item, in: queue, projects: projectIDs) : successor(item)
        undoID = item.id
        model.miniFocusID = next?.id
        Task {
            guard model.tasks.contains(where: { $0.id == item.id && !$0.isDone }) else { undoID = nil; return }
            await model.toggleTask(item)
        }
    }

    private func successor(_ item: TaskItem) -> TaskItem? {
        let items = queue
        guard items.count > 1, let index = items.firstIndex(where: { $0.id == item.id }) else { return nil }
        return items[(index + 1) % items.count]
    }

    private func restore(_ item: TaskItem) {
        model.miniFocusID = item.id
        Task {
            if model.tasks.contains(where: { $0.id == item.id && $0.isDone }) { await model.toggleTask(item) }
        }
    }

    private func caption(_ item: TaskItem?) -> String {
        if let item, item.syncStatus == .failed { return "同步失败 · 展开查看" }
        if undo != nil { return "已完成" }
        guard let item else { return day }
        let late = model.overdueDays(for: item)
        let detail = project(item) ?? item.priority ?? "待办"
        return (late > 0 ? "延期 \(late) 天" : day) + "  ·  " + detail
    }

    var body: some View {
        let item = model.tasks.first { $0.id == undoID } ?? current
        let failed = model.tasks.contains { $0.syncStatus == .failed }
        let tint = undo != nil ? WidgetTheme.emeraldGlow : WidgetTheme.priority(item?.priority) ?? WidgetTheme.accent
        let title = item?.title ?? (model.isLoading ? "正在加载…" :
            (model.errorMessage != nil || failed ? "请检查同步" : (model.tasks.isEmpty ? "暂无待办" : "全部完成")))
        HStack(spacing: 3) {
            Button {
                if let undo { restore(undo) }
                else if let item { finish(item) }
                else { onExpand() }
            } label: {
                Group {
                    if let item {
                        CompletionCheckmark(isDone: item.isDone, tint: WidgetTheme.priority(item.priority) ?? WidgetTheme.accent)
                    } else {
                        Image(systemName: "sparkles").foregroundStyle(tint).font(.system(size: 19))
                    }
                }
                    .frame(width: 36, height: 38).contentShape(Rectangle())
            }.help(undo != nil ? "撤销完成" : (item == nil ? "展开" : "完成任务"))
            .accessibilityLabel(undo != nil ? "撤销完成" : (item == nil ? "展开" : "完成任务"))

            MiniRollingLabel(value: .init(id: item?.id, title: title, detail: caption(item),
                                          failed: item?.syncStatus == .failed))
            .contentShape(Rectangle()).onTapGesture(perform: onExpand)
            .simultaneousGesture(WindowDragGesture())
            .help(title + " · 点击展开，拖动移动，右键更多选项")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { onExpand() }

            Group {
                Button { floats.toggle() } label: {
                    Image(systemName: floats ? "pin.fill" : "pin")
                        .foregroundStyle(floats ? WidgetTheme.accent : WidgetTheme.secondary)
                        .frame(width: 26, height: 34).contentShape(Rectangle())
                }.help(floats ? "取消胶囊置顶" : "胶囊置顶")
                .opacity(hovering ? 1 : 0)
                .allowsHitTesting(hovering)
                .accessibilityLabel(floats ? "取消胶囊置顶" : "胶囊置顶")
            }
            let canCycle = queue.count > 1
            Button {
                if let undo { restore(undo) }
                else if let item, let next = successor(item) { model.miniFocusID = next.id }
                else { onExpand() }
            } label: {
                Image(systemName: undo != nil ? "arrow.uturn.backward" : (canCycle ? "chevron.right" : "arrow.up.left.and.arrow.down.right"))
                    .foregroundStyle(WidgetTheme.secondary)
                    .frame(width: 29, height: 29).background(WidgetTheme.control, in: Circle())
                    .contentShape(Circle())
            }
            .help(undo != nil ? "撤销完成" : (canCycle ? "换下一条，不改任务排序" : "展开"))
            .accessibilityLabel(undo != nil ? "撤销完成" : (canCycle ? "下一条" : "展开"))
        }
        .font(.system(size: 12, weight: .semibold)).buttonStyle(.plain)
        .padding(.leading, 5).padding(.trailing, 10)
        .frame(width: Self.size.width, height: Self.size.height)
        .background {
            Capsule().fill(Color(nsColor: .windowBackgroundColor).opacity(opaque ? 1 : 0.62))
            Capsule().fill(LinearGradient(colors: [tint.opacity(0.17), tint.opacity(0.02), .clear], startPoint: .leading, endPoint: .trailing))
        }
        .modifier(MiniCapsuleGlassModifier())
        .overlay(Capsule().strokeBorder(WidgetTheme.border, lineWidth: 0.8))
        .contentShape(Capsule())
        .overlay {
            if let target {
                HStack(spacing: 2) {
                    ForEach([true,false], id: \.self) { task in
                        Label(task ? "今天待办" : "本机备忘", systemImage: task ? "checkmark.circle" : "note.text")
                            .font(.system(size: 12, weight: .semibold))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(WidgetTheme.accent.opacity(task == target ? 0.22 : 0), in: Capsule())
                    }
                }.padding(4).background(Color(nsColor: .windowBackgroundColor), in: Capsule()).allowsHitTesting(false)
            } else if let text = capture.notice, undo == nil {
                Text(text).font(.system(size: 12, weight: .medium))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(nsColor: .windowBackgroundColor), in: Capsule()).allowsHitTesting(false)
            }
        }
        .onDrop(of: MiniDrop.types, delegate: MiniDrop(target: $target) { text, todo in
            capture.receive(text, todo: todo, model: model)
        })
        .onContinuousHover { phase in
            switch phase {
            case .active(let point):
                hovering = true
                guard canFade, NSEvent.pressedMouseButtons == 0 else {
                    intent = MiniEdgeIntent()
                    return
                }
                intent.move(point, size: Self.size)
            case .ended:
                hovering = false
                intent = MiniEdgeIntent()
            }
        }
        .onChange(of: canFade) { _, allowed in
            if !allowed { intent = MiniEdgeIntent() }
        }
        .task(id: intent.anchor) {
            guard let anchor = intent.anchor, canFade else { return }
            do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
            guard !Task.isCancelled, NSEvent.pressedMouseButtons == 0 else { return }
            intent.settle(at: anchor)
        }
        .opacity(canFade && intent.faded ? 0.32 : 1)
        .animation(reduced ? nil : .easeOut(duration: intent.faded ? 0.2 : 0.1), value: intent.faded)
        .animation(motion, value: undo?.id)
        .animation(reduced ? nil : .easeOut(duration: 0.16), value: hovering)
        .onChange(of: floats) { _, _ in onLevelChange() }
        .onChange(of: model.selectedDate) { _, _ in model.miniFocusID = nil; undoID = nil }
        .onChange(of: undo?.id) { old, new in
            if old != nil && new == nil && old == undoID { undoID = nil }
        }
        .task(id: undoID) {
            guard undoID != nil else { return }
            do { try await Task.sleep(for: .seconds(2.5)) } catch { return }
            undoID = nil
        }
        .contextMenu {
            MiniCaptureMenu(capture: capture, model: model)
            Toggle("边缘避让", isOn: $avoid)
            Toggle("同项目接力", isOn: $relay)
            Toggle("胶囊置顶", isOn: $floats)
            if !queue.isEmpty {
                Menu("选择当前任务") {
                    ForEach(queue) { task in
                        Button(task.title) { undoID = nil; model.miniFocusID = task.id }
                    }
                }
            }
            if !Calendar.current.isDateInToday(model.selectedDate) {
                Button("回到今天") { Task { await model.jumpToToday() } }
            }
            Button("展开 Luma", action: onExpand)
            Button("隐藏胶囊", action: onClose)
        }
    }
}

struct JournalMiniCapsuleView: View {
    let wordCount: Int
    let statusMessage: String?
    let onExpand: () -> Void
    let onClose: () -> Void
    @EnvironmentObject private var languageStore: LanguageStore

    private var subtitle: String {
        let countText = languageStore.text(.wordCount, wordCount)
        if let statusMessage, !statusMessage.isEmpty {
            return "\(countText) · \(statusMessage)"
        }
        return countText
    }

    var body: some View {
        MiniCapsuleContainer(
            title: languageStore.text(.todayJournal),
            subtitle: subtitle,
            onExpand: onExpand,
            onClose: onClose
        ) {
            Image(systemName: "book")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(MiniCapsulePalette.accent)
        }
    }
}

private enum MiniCapsulePalette {
    static let background = WidgetTheme.shell
    static let border = WidgetTheme.border
    static let titleText = WidgetTheme.text
    static let subtitleText = WidgetTheme.secondary
    static let actionText = WidgetTheme.secondary
    static let accent = WidgetTheme.accent
    static let ringBackground = WidgetTheme.control
    static let ringFill = WidgetTheme.accent
}

private struct MiniRollingLabel: View {
    struct LabelValue: Equatable {
        let id: String?
        let title: String
        let detail: String
        let failed: Bool
    }

    let value: LabelValue
    @State private var displayed: LabelValue
    @State private var step = 0
    @Environment(\.accessibilityReduceMotion) private var reduced

    init(value: LabelValue) {
        self.value = value
        _displayed = State(initialValue: value)
    }

    var body: some View {
        ZStack(alignment: .leading) {
            VStack(alignment: .leading, spacing: 2) {
                Text(displayed.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(WidgetTheme.text)
                Text(displayed.detail).font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(displayed.failed ? WidgetTheme.danger : WidgetTheme.secondary)
            }
            .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            .id(step)
            .transition(reduced ? .identity : .push(from: .bottom))
        }
        .frame(height: 36).clipped()
        .onChange(of: value) { _, next in
            guard displayed.id != next.id else { displayed = next; return }
            // Never reuse an outgoing view on wraparound, even for a two-task queue.
            withAnimation(reduced ? nil : .easeOut(duration: 0.23)) {
                step &+= 1
                displayed = next
            }
        }
    }
}
