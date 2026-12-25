import SwiftUI

enum NewTaskFormMetrics {
    static let cardWidth: CGFloat = 286
    static let cardMinHeight: CGFloat = 242
    static let cardMaxHeight: CGFloat = 376
    static let cardCornerRadius: CGFloat = 18
    static let verticalSpacing: CGFloat = 14
    static let fieldCornerRadius: CGFloat = 10
    static let fieldHeight: CGFloat = 34
    static let contentPadding = EdgeInsets(top: 18, leading: 18, bottom: 16, trailing: 18)
}

enum NewTaskFormPalette {
    static let cardFill = WidgetTheme.content.opacity(0.96)
    static let cardBorder = WidgetTheme.border
    static let cardShadow = Color.black.opacity(0.28)
    static let title = WidgetTheme.text
    static let meta = WidgetTheme.secondary
    static let fieldFill = WidgetTheme.control
    static let fieldBorder = WidgetTheme.border
    static let validationBorder = WidgetTheme.danger.opacity(0.85)
    static let focusBorder = WidgetTheme.accent.opacity(0.78)
    static let accent = WidgetTheme.accent
    static let primaryButtonFill = WidgetTheme.primaryAction
    static let primaryButtonText = Color.white
    static let secondaryButtonFill = WidgetTheme.control
    static let secondaryButtonBorder = WidgetTheme.border
    static let secondaryButtonText = WidgetTheme.text
}

enum TaskChoicePalette {
    static let unset = NewTaskFormPalette.meta

    static func dot(for option: NotionSelectOption?) -> Color {
        if let priority = WidgetTheme.priority(option?.name) { return priority }
        switch option?.color {
        case .gray: return WidgetTheme.adaptive(0x898985, 0xC7C7C2)
        case .brown: return WidgetTheme.adaptive(0x916B52, 0xD7B99F)
        case .orange: return WidgetTheme.adaptive(0xD66E1A, 0xFFC08A)
        case .yellow: return WidgetTheme.adaptive(0xC29914, 0xFFE08A)
        case .green: return WidgetTheme.adaptive(0x338C4F, 0x8FE6AD)
        case .blue: return WidgetTheme.adaptive(0x337AC7, 0x9FCBFF)
        case .purple: return WidgetTheme.adaptive(0x7D52BD, 0xD2B5FF)
        case .pink: return WidgetTheme.adaptive(0xC74D87, 0xFFADD5)
        case .red: return WidgetTheme.adaptive(0xC74038, 0xFFBAB3)
        case .default, .none: return unset
        }
    }
}

struct NewTaskPrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(NewTaskFormPalette.primaryButtonText)
            .frame(maxWidth: .infinity)
            .frame(height: 38)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(NewTaskFormPalette.primaryButtonFill.opacity(configuration.isPressed ? 0.85 : 1))
            )
    }
}

struct NewTaskSecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(NewTaskFormPalette.secondaryButtonText)
            .frame(maxWidth: .infinity)
            .frame(height: 38)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(NewTaskFormPalette.secondaryButtonFill.opacity(configuration.isPressed ? 0.92 : 1))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(NewTaskFormPalette.secondaryButtonBorder, lineWidth: 1)
            )
    }
}

private struct NewTaskFieldLabel: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(NewTaskFormPalette.title)
    }
}

private struct PlainDatePicker: NSViewRepresentable {
    @Binding var date: Date

    func makeNSView(context: Context) -> NSDatePicker {
        let picker = NSDatePicker()
        picker.datePickerStyle = .textField
        picker.drawsBackground = false
        picker.isBezeled = false
        picker.isBordered = false
        picker.datePickerElements = .yearMonthDay
        picker.target = context.coordinator
        picker.action = #selector(Coordinator.dateChanged(_:))
        picker.font = NSFont.systemFont(ofSize: 14, weight: .regular)
        picker.textColor = NSColor(NewTaskFormPalette.title)
        return picker
    }

    func updateNSView(_ nsView: NSDatePicker, context: Context) {
        nsView.dateValue = date
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(date: $date)
    }

    final class Coordinator: NSObject {
        @Binding var date: Date

        init(date: Binding<Date>) {
            self._date = date
        }

        @objc func dateChanged(_ sender: NSDatePicker) {
            date = sender.dateValue
        }
    }
}

struct NewTaskFormCard: View {
    @StateObject private var inkBounds = PriorityOrigins()
    @State private var formInk = PriorityInk()
    @ObservedObject var viewModel: NewTaskViewModel
    /// 高频任务名（由 TodoListViewModel 提供），展示在标题输入框下方的「常用」标签行。
    var frequentTaskNames: [FrequentTaskName] = []
    @EnvironmentObject private var languageStore: LanguageStore
    @FocusState private var isTitleFocused: Bool
    /// 卡片实际拿到的高度（被 min/max 夹过）。滚动上限以它为基准，
    /// 窗口被拖小、或上方新增占位行时内容不会溢出卡片背景。

    private let headerHeight: CGFloat = 35
    private let footerHeight: CGFloat = 58

    private func scrollableContentHeightLimit(for cardHeight: CGFloat) -> CGFloat {
        min(
            NewTaskFormMetrics.cardMaxHeight - headerHeight - footerHeight,
            max(0, cardHeight - headerHeight - footerHeight)
        )
    }

    var body: some View {
        AdaptiveWidgetCard(maxHeight: NewTaskFormMetrics.cardMaxHeight) { availableSize in

        VStack(spacing: 0) {
            newTaskHeader

            SlimFormScrollView(
                usesContentHeight: true,
                contentHeightLimit: scrollableContentHeightLimit(for: availableSize.height)
            ) {
                newTaskScrollableContent.environment(\.sendPriorityWave) { formInk.accept(inkBounds.local($0)) }
            }.frame(height: scrollableContentHeightLimit(for: availableSize.height))

            newTaskFooter
        }
        .frame(maxWidth: .infinity)
        .frame(maxHeight: NewTaskFormMetrics.cardMaxHeight)
        .modifier(LumaGlass(radius: NewTaskFormMetrics.cardCornerRadius))
        .background { PriorityOrigin(name: "card", origins: inkBounds).allowsHitTesting(false) }
        .overlay { if !formInk.drops.isEmpty { PriorityWash(ink: formInk) } }
        .onSubmit {
            viewModel.submit()
        }

        }
    }

    private var newTaskHeader: some View {
        Text(languageStore.text(.newTask))
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(NewTaskFormPalette.title)
            .frame(maxWidth: .infinity, alignment: .center)
            .frame(height: headerHeight)
    }

    private var newTaskScrollableContent: some View {
        VStack(alignment: .leading, spacing: NewTaskFormMetrics.verticalSpacing) {
            VStack(alignment: .leading, spacing: 6) {
                NewTaskFieldLabel(text: languageStore.text(.taskLabel))

                TextField(languageStore.text(.taskLabel), text: $viewModel.title)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(NewTaskFormPalette.title)
                    .padding(.horizontal, 12)
                    .frame(maxWidth: .infinity)
                    .frame(height: NewTaskFormMetrics.fieldHeight)
                    .background(
                        RoundedRectangle(cornerRadius: NewTaskFormMetrics.fieldCornerRadius, style: .continuous)
                            .fill(NewTaskFormPalette.fieldFill)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: NewTaskFormMetrics.fieldCornerRadius, style: .continuous)
                            .stroke(
                                titleBorderColor(),
                                lineWidth: viewModel.formState == .validationFailed ? 1.5 : 1
                            )
                    )
                    .modifier(ShakeEffect(animatableData: viewModel.shakeAttempts))
                    .focused($isTitleFocused)
                    .onAppear {
                        isTitleFocused = true
                    }

                if viewModel.formState == .validationFailed {
                    Text(languageStore.text(.taskTitleRequired))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                if !frequentTaskNames.isEmpty {
                    FrequentTaskChipRail(
                        label: languageStore.text(.frequentTaskSection),
                        entries: frequentTaskNames
                    ) { entry in
                        viewModel.title = entry.name
                        // 连同最近使用的类型一起填入；未记录过类型则不覆盖当前选择
                        if let priority = entry.priority {
                            viewModel.priority = priority
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                NewTaskFieldLabel(text: languageStore.text(.dateLabel))

                HStack(spacing: 8) {
                    Image(systemName: "calendar")
                        .font(.system(size: 13, weight: .regular))
                        .foregroundStyle(NewTaskFormPalette.meta)
                        .frame(width: 18)

                    PlainDatePicker(date: $viewModel.taskDate)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 12)
                .frame(height: NewTaskFormMetrics.fieldHeight)
                .background(
                    RoundedRectangle(cornerRadius: NewTaskFormMetrics.fieldCornerRadius, style: .continuous)
                        .fill(NewTaskFormPalette.fieldFill)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: NewTaskFormMetrics.fieldCornerRadius, style: .continuous)
                        .stroke(NewTaskFormPalette.fieldBorder, lineWidth: 1)
                )
            }

            if let choiceField = viewModel.choiceField {
                PriorityStrip(field: choiceField, selection: $viewModel.priority)
            }
        }
        .padding(.horizontal, NewTaskFormMetrics.contentPadding.leading)
        .padding(.bottom, NewTaskFormMetrics.contentPadding.bottom)
    }

    private var newTaskFooter: some View {
        HStack(spacing: 8) {
            Button(languageStore.text(.cancel)) {
                viewModel.dismissForm()
            }
            .buttonStyle(NewTaskSecondaryButtonStyle())

            Button(languageStore.text(.create)) {
                viewModel.submit()
            }
            .buttonStyle(NewTaskPrimaryButtonStyle())
        }
        .padding(.top, 4)
        .padding(.horizontal, NewTaskFormMetrics.contentPadding.leading)
        .padding(.bottom, NewTaskFormMetrics.contentPadding.bottom)
        .frame(height: footerHeight, alignment: .bottom)
    }

    private func titleBorderColor() -> Color {
        if viewModel.formState == .validationFailed {
            return NewTaskFormPalette.validationBorder
        }
        if isTitleFocused {
            return NewTaskFormPalette.focusBorder
        }
        return NewTaskFormPalette.fieldBorder
    }
}

struct PriorityStrip: View {
    @Environment(\.sendPriorityWave) private var sendWave
    @StateObject private var origins = PriorityOrigins()
    let field: TaskChoiceField
    @Binding var selection: String?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if !field.options.isEmpty {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: min(3, field.options.count)), spacing: 5) {
                ForEach(field.options, id: \.name) { option in
                    let active = selection == option.name
                    let tint = WidgetTheme.priorityBadgeText(option.name, dark: scheme == .dark) ?? TaskChoicePalette.dot(for: option)
                    Button {
                        let active = selection == option.name
                        sendWave(PriorityWave(origin: origins.point(option.name),
                                              tint: WidgetTheme.priority(option.name) ?? tint, clearing: active))
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) {
                            selection = active ? nil : option.name
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: active ? "checkmark.circle.fill" : "circle.fill")
                                .font(.system(size: active ? 12 : 6)).frame(width: 12)
                            Text(option.name).font(.system(size: 11, weight: active ? .semibold : .medium))
                                .lineLimit(1).minimumScaleFactor(0.82)
                        }
                        .foregroundStyle(tint)
                        .frame(maxWidth: .infinity, minHeight: 30)
                        .background(tint.opacity(active ? 0.18 : 0.065), in: Capsule())
                        .overlay { Capsule().strokeBorder(tint.opacity(active ? 0.6 : 0.09), lineWidth: 1) }
                        .contentShape(Capsule())
                    }.buttonStyle(.plain)
                        .background { PriorityOrigin(name: option.name, origins: origins).allowsHitTesting(false) }
                        .accessibilityAddTraits(active ? .isSelected : [])
                        .help(active ? "点击取消优先级" : option.name)
                }
            }.accessibilityElement(children: .contain).accessibilityLabel(field.name)
        }
    }
}
