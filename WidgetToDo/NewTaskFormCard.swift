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
    @ObservedObject var viewModel: NewTaskViewModel
    /// 高频任务名（由 TodoListViewModel 提供），展示在标题输入框下方的「常用」标签行。
    var frequentTaskNames: [FrequentTaskName] = []
    @EnvironmentObject private var languageStore: LanguageStore
    @FocusState private var isTitleFocused: Bool
    @State private var isTypeOptionsPresented = false
    @State private var scrollTrigger = 0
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
                contentHeightLimit: scrollableContentHeightLimit(for: availableSize.height),
                scrollToBottomTrigger: scrollTrigger
            ) {
                newTaskScrollableContent
            }.frame(height: scrollableContentHeightLimit(for: availableSize.height))

            newTaskFooter
        }
        .frame(maxWidth: .infinity)
        .frame(maxHeight: NewTaskFormMetrics.cardMaxHeight)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: NewTaskFormMetrics.cardCornerRadius, style: .continuous))
        .background(
            RoundedRectangle(cornerRadius: NewTaskFormMetrics.cardCornerRadius, style: .continuous)
                .fill(NewTaskFormPalette.cardFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: NewTaskFormMetrics.cardCornerRadius, style: .continuous)
                .stroke(NewTaskFormPalette.cardBorder, lineWidth: 1)
        )
        .shadow(color: NewTaskFormPalette.cardShadow, radius: 18, y: 10)
        .animation(.easeInOut(duration: 0.22), value: isTypeOptionsPresented)
        .onChange(of: isTypeOptionsPresented) { _, presented in
            if presented {
                scrollTrigger += 1
            }
        }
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
                TaskChoicePicker(
                    field: choiceField,
                    selection: $viewModel.priority,
                    onOptionsPresentedChange: { isTypeOptionsPresented = $0 }
                )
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

private struct TaskChoicePicker: View {
    let field: TaskChoiceField
    @Binding var selection: String?
    let onOptionsPresentedChange: (Bool) -> Void
    @State private var searchText = ""
    @State private var isOptionsPresented = false
    @FocusState private var isSearchFocused: Bool

    private var selectedOption: NotionSelectOption? {
        field.options.first { $0.name == selection }
    }

    private var filteredOptions: [NotionSelectOption] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return field.options }
        return field.options.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    private var optionsListHeight: CGFloat {
        min(CGFloat(filteredOptions.count) * 30, 180)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            NewTaskFieldLabel(text: field.name)

            HStack(spacing: 0) {
                    Group {
                        if let selectedOption, !isOptionsPresented {
                            Circle()
                                .fill(TaskChoicePalette.dot(for: selectedOption))
                                .frame(width: 8, height: 8)
                        } else {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(NewTaskFormPalette.meta)
                        }
                    }
                    .frame(width: 32)

                    TextField("搜索或选择类型", text: $searchText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14, weight: .regular))
                        .foregroundStyle(NewTaskFormPalette.title)
                        .focused($isSearchFocused)
                        .simultaneousGesture(TapGesture().onEnded {
                            presentOptions()
                        })

                    Button {
                        toggleOptions()
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(NewTaskFormPalette.meta)
                            .frame(width: 34, height: NewTaskFormMetrics.fieldHeight)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .overlay(alignment: .leading) {
                        Rectangle()
                            .fill(NewTaskFormPalette.fieldBorder)
                            .frame(width: 1)
                            .padding(.vertical, 7)
                    }
            }
            .frame(maxWidth: .infinity)
            .frame(height: NewTaskFormMetrics.fieldHeight)
            .background(
                RoundedRectangle(cornerRadius: NewTaskFormMetrics.fieldCornerRadius, style: .continuous)
                    .fill(NewTaskFormPalette.fieldFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: NewTaskFormMetrics.fieldCornerRadius, style: .continuous)
                    .stroke(typePickerBorderColor(), lineWidth: 1)
            )

            if isOptionsPresented {
                typeOptionsMenu
            }
        }
        .onAppear {
            searchText = selection ?? ""
            onOptionsPresentedChange(isOptionsPresented)
        }
        .onChange(of: selection) { _, newSelection in
            guard !isOptionsPresented else { return }
            searchText = newSelection ?? ""
        }
    }

    private var typeOptionsMenu: some View {
        VStack(spacing: 2) {
            Button {
                clearSelection()
            } label: {
                typeOptionRow(title: "未选择", option: nil)
            }
            .buttonStyle(.plain)

            if filteredOptions.isEmpty {
                Text("没有匹配的类型")
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(NewTaskFormPalette.meta)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
            } else {
                VStack(spacing: 2) {
                    ForEach(filteredOptions, id: \.name) { option in
                        Button {
                            select(option)
                        } label: {
                            typeOptionRow(title: option.name, option: option)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(4)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: NewTaskFormMetrics.fieldCornerRadius, style: .continuous)
                .fill(NewTaskFormPalette.fieldFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: NewTaskFormMetrics.fieldCornerRadius, style: .continuous)
                .stroke(NewTaskFormPalette.fieldBorder, lineWidth: 1)
        )
    }

    @ViewBuilder
    private func typeOptionRow(title: String, option: NotionSelectOption?) -> some View {
        HStack(spacing: 8) {
            Circle()
                .fill(TaskChoicePalette.dot(for: option))
                .frame(width: 8, height: 8)
            Text(title)
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(NewTaskFormPalette.title)
            Spacer()
            if selection == option?.name {
                Image(systemName: "checkmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(NewTaskFormPalette.focusBorder)
            }
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity)
        .frame(height: 28)
        .contentShape(Rectangle())
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(selection == option?.name ? NewTaskFormPalette.focusBorder.opacity(0.10) : Color.clear)
        )
    }

    private func presentOptions() {
        guard !isOptionsPresented else { return }
        searchText = ""
        setOptionsPresented(true)
    }

    private func toggleOptions() {
        if isOptionsPresented {
            dismissOptions()
        } else {
            presentOptions()
            isSearchFocused = true
        }
    }

    private func dismissOptions() {
        setOptionsPresented(false)
        isSearchFocused = false
        searchText = selection ?? ""
    }

    private func clearSelection() {
        selection = nil
        searchText = ""
        setOptionsPresented(false)
        isSearchFocused = false
    }

    private func select(_ option: NotionSelectOption) {
        selection = option.name
        searchText = option.name
        setOptionsPresented(false)
        isSearchFocused = false
    }

    private func setOptionsPresented(_ isPresented: Bool) {
        isOptionsPresented = isPresented
        onOptionsPresentedChange(isOptionsPresented)
    }

    private func typePickerBorderColor() -> Color {
        isSearchFocused || isOptionsPresented
            ? NewTaskFormPalette.focusBorder
            : NewTaskFormPalette.fieldBorder
    }
}
