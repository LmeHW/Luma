import SwiftUI
import AppKit
import ServiceManagement

enum LifeOSTab: String, CaseIterable {
    case projects, weight
    var title:String { self == .projects ? "项目" : "足迹" }
}

struct LifeOSDetailPanel: View {
    @ObservedObject var model: LifeOSModel
    let tab: LifeOSTab
    @State private var expandedProject: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hoveredProject: String?
    @FocusState private var actionFocus: String?
    @State private var drafts: [String: String] = [:]
    @State private var editingProject: LifeRow?
    @State private var showingProjectForm = false
    @State private var projectTitle = ""
    @State private var hasDeadline = false
    @State private var dueDate = Date()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if tab == .projects { projects }
            else { LifeOSWeightContent(model: model) }
        }.foregroundStyle(WidgetTheme.text)
    }
    private var visibleProjects: [LifeRow] {
        model.projects.filter { ($0.value ?? 0) < 1 }.sorted { deadline($0) < deadline($1) }
    }
    private var projects: some View {
        ScrollView(.vertical, showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("长期项目").font(.system(size: 12, weight: .semibold))
                    Text("\(visibleProjects.count)").font(.system(size: 10)).foregroundStyle(WidgetTheme.secondary)
                    Spacer()
                    Button { beginProjectEdit(nil) } label: {
                        Image(systemName: "plus").font(.system(size: 12, weight: .semibold)).frame(width: 28, height: 28)
                            .foregroundStyle(WidgetTheme.accent)
                    }.buttonStyle(.plain).widgetGlassControl().keyboardShortcut("n").help("新建项目（⌘N）").accessibilityLabel("新建项目")
                        .disabled(model.uncertainProjectCreate)
                }.padding(.horizontal, 3)
                if showingProjectForm && editingProject == nil { projectForm }
                if let error = model.projectError {
                    HStack(alignment: .top, spacing: 7) {
                        Image(systemName: "exclamationmark.circle")
                        Text(error).textSelection(.enabled)
                        Spacer(minLength: 0)
                        Button { model.projectError = nil } label: { Image(systemName: "xmark") }.buttonStyle(.plain)
                    }.font(.system(size: 11)).foregroundStyle(WidgetTheme.warning).padding(12).modifier(LumaGlass())
                }
                if visibleProjects.isEmpty && !showingProjectForm {
                    VStack(spacing: 10) {
                        Image(systemName: "folder").font(.system(size: 26, weight: .light))
                        Text("从一个长期目标开始").font(.system(size: 13, weight: .medium))
                        Text("拆成小步骤，再安排到今天").font(.system(size: 11)).foregroundStyle(WidgetTheme.secondary)
                        Button("新建项目") { beginProjectEdit(nil) }.buttonStyle(.bordered).disabled(model.uncertainProjectCreate)
                    }.frame(maxWidth: .infinity).padding(.vertical, 28).modifier(LumaGlass())
                }
                if model.uncertainProjectCreate || !model.uncertainActionCreates.isEmpty {
                    Button("已确认未创建，允许重试") { model.acknowledgeUnconfirmedCreates() }
                        .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(WidgetTheme.accent)
                        .help("请先刷新或在 Notion 核对，确认没有创建成功再重试")
                }
                let list = visibleProjects
                if !list.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(list) { row in
                            let open = expandedProject == row.id
                            VStack(spacing: 0) {
                                Button {
                                    actionFocus = nil
                                    withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.92)) {
                                        expandedProject = open ? nil : row.id
                                    }
                                    if !open { Task { await model.loadProjectActions(row.id) } }
                                } label: { projectCard(row) }
                                .buttonStyle(.plain)
                                .help(open ? "收起项目" : "展开项目")
                                .onHover { inside in
                                    if inside { hoveredProject = row.id }
                                    else if hoveredProject == row.id { hoveredProject = nil }
                                }
                                if open {
                                    Group {
                                        if showingProjectForm && editingProject?.id == row.id { projectForm }
                                        else { projectActions(row) }
                                    }
                                    .padding(.horizontal, 14).padding(.bottom, 14)
                                    .transition(.opacity)
                                }
                            }
                            .background(WidgetTheme.accent.opacity(open ? 0.055 : hoveredProject == row.id ? 0.035 : 0))
                            if row.id != list.last?.id {
                                Rectangle().fill(WidgetTheme.border).frame(height: 0.5).padding(.leading, 58).padding(.trailing, 16)
                            }
                        }
                    }.clipShape(RoundedRectangle(cornerRadius: 21, style: .continuous))
                        .modifier(LumaGlass())
                }
            }.padding(.horizontal, 4).padding(.bottom, 14)
        }
        .onChange(of: model.lastSync) { _, _ in
            if let expandedProject { Task { await model.loadProjectActions(expandedProject) } }
        }
    }
    private func deadline(_ row: LifeRow) -> String {
        let raw = row.end.isEmpty ? row.date : row.end
        return raw.isEmpty ? "9999-99-99" : String(raw.prefix(10))
    }
    private func projectCard(_ row: LifeRow) -> some View {
        let progress = min(max(row.value ?? 0, 0), 1)
        let due = deadline(row)
        let today = LifeOSService.day()
        let open = expandedProject == row.id
        let percent = Int((progress * 100).rounded())
        return HStack(spacing: 11) {
            ZStack {
                Circle().stroke(WidgetTheme.accent.opacity(0.16), lineWidth: 2.5)
                Circle().trim(from: 0, to: progress)
                    .stroke(WidgetTheme.accent, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.35), value: progress)
                if progress > 0 {
                    Text("\(percent)%").font(.system(size: 9, weight: .semibold, design: .rounded)).monospacedDigit()
                } else {
                    Image(systemName: open ? "folder.fill" : "folder").font(.system(size: 13, weight: .medium))
                }
            }.foregroundStyle(WidgetTheme.accent).frame(width: 32, height: 32)
                .accessibilityElement(children: .ignore).accessibilityLabel("进度 \(percent)%")
                .help(progress == 0 ? "未开始" : "已完成 \(percent)%")
            Text(row.title.isEmpty ? "未命名项目" : row.title)
                .font(.system(size: 14, weight: .semibold)).multilineTextAlignment(.leading)
                .lineLimit(open ? nil : 2).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if due != "9999-99-99" {
                let short = due.prefix(4) == today.prefix(4) ? String(due.dropFirst(5)) : due
                Text(due == today ? "今天" : short.replacingOccurrences(of: "-", with: "/"))
                    .font(.system(size: 11, weight: .medium, design: .rounded)).monospacedDigit()
                    .foregroundStyle(due < today ? WidgetTheme.danger : due == today ? WidgetTheme.accent : WidgetTheme.secondary)
                    .fixedSize().help("截止日期 " + due)
            }
            Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                .foregroundStyle(open ? WidgetTheme.accent : WidgetTheme.secondary)
                .rotationEffect(.degrees(open ? 90 : 0)).frame(width: 12)
        }.padding(.horizontal, 15).padding(.vertical, 14).contentShape(Rectangle())
    }

    private func projectActions(_ project: LifeRow) -> some View {
        let rows = model.projectActions[project.id] ?? []
        let pending = rows.filter { !$0.done }
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Text("下一步行动").font(.system(size: 11, weight: .semibold))
                if !rows.isEmpty {
                    Text("\(rows.count - pending.count)/\(rows.count)").monospacedDigit().help("已完成 / 总数")
                }
                Spacer(minLength: 2)
                if model.loadingProjects.contains(project.id) { ProgressView().controlSize(.mini).frame(width: 28) }
                else {
                    Button { Task { await model.loadProjectActions(project.id, force: true) } } label: {
                        Image(systemName: "arrow.clockwise").frame(width: 28, height: 28).contentShape(Rectangle())
                    }.help("刷新行动")
                }
                Button { beginProjectEdit(project) } label: {
                    Image(systemName: "pencil").frame(width: 28, height: 28).contentShape(Rectangle())
                }.help("修改项目")
                Button { openProject(project) } label: {
                    Image(systemName: "arrow.up.right").frame(width: 28, height: 28).contentShape(Rectangle())
                }.help("在 Notion 查看项目")
            }.buttonStyle(.plain).font(.system(size: 12, weight: .medium))
                .foregroundStyle(WidgetTheme.secondary).padding(.leading, 3)
            ForEach(pending) { action in
                HStack(spacing: 9) {
                    Circle().fill(WidgetTheme.accent.opacity(0.65)).frame(width: 5, height: 5)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(action.title).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                        if !action.date.isEmpty && String(action.date.prefix(10)) != LifeOSService.day() {
                            Text(String(action.date.prefix(10))).font(.caption).foregroundStyle(WidgetTheme.secondary)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    if model.projectOperations.contains(action.id) {
                        ProgressView().controlSize(.mini).frame(width: 48)
                    } else if String(action.date.prefix(10)) == LifeOSService.day() {
                        Label("今天", systemImage: "sun.max.fill").font(.caption).foregroundStyle(WidgetTheme.accent)
                            .fixedSize().help("已加入今天")
                    } else {
                        Button { Task { await model.scheduleToday(action, projectID: project.id) } } label: {
                            Label("加入今天", systemImage: "sun.max").font(.system(size: 11, weight: .medium))
                                .padding(.horizontal, 9).frame(height: 28).fixedSize()
                                .background(WidgetTheme.accent.opacity(0.1), in: Capsule())
                        }.buttonStyle(.plain).foregroundStyle(WidgetTheme.accent)
                    }
                }.padding(.horizontal, 4).padding(.vertical, 6).frame(minHeight: 40)
            }
            actionComposer(project).padding(.top, 7)
        }
    }

    private func actionComposer(_ project: LifeRow) -> some View {
        let id = project.id
        let busy = model.projectOperations.contains("create-" + id)
        let blocked = model.uncertainActionCreates.contains(id) || (model.loadingProjects.contains(id) && model.projectActions[id] == nil)
        let ready = !drafts[id, default: ""].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return HStack(spacing: 9) {
            Image(systemName: "plus").foregroundStyle(WidgetTheme.accent)
            TextField("添加行动", text: Binding(get: { drafts[id] ?? "" }, set: { drafts[id] = $0 }), axis: .vertical)
                .textFieldStyle(.plain).lineLimit(1...4).focused($actionFocus, equals: id)
                .onSubmit { if !blocked { createAction(project) } }
            if busy { ProgressView().controlSize(.mini) }
            else if ready {
                Button { createAction(project) } label: {
                    Image(systemName: "arrow.up.circle.fill").font(.system(size: 23))
                        .foregroundStyle(WidgetTheme.accent).frame(width: 28, height: 28)
                }.buttonStyle(.plain).disabled(blocked).help("添加行动")
            }
        }.font(.system(size: 13)).disabled(busy)
            .padding(.leading, 12).padding(.trailing, 6).padding(.vertical, 6).frame(minHeight: 40)
            .background(Color(nsColor: .textBackgroundColor).opacity(actionFocus == id ? 0.84 : 0.52), in: RoundedRectangle(cornerRadius: 13))
            .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(actionFocus == id ? WidgetTheme.accent.opacity(0.5) : WidgetTheme.border).allowsHitTesting(false) }
            .contentShape(Rectangle()).onTapGesture { actionFocus = id }
    }
    private func createAction(_ project: LifeRow) {
        let text = drafts[project.id, default: ""].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        Task {
            if await model.createAction(title: text, projectID: project.id) { drafts[project.id] = "" }
        }
    }
    private func beginProjectEdit(_ row: LifeRow?) {
        guard !showingProjectForm || !model.projectOperations.contains(editingProject?.id ?? "new-project") else { return }
        editingProject = row; projectTitle = row?.title ?? ""
        let raw = row.map { $0.end.isEmpty ? $0.date : $0.end } ?? ""
        let format = DateFormatter(); format.dateFormat = "yyyy-MM-dd"
        dueDate = format.date(from: String(raw.prefix(10))) ?? Date()
        hasDeadline = !raw.isEmpty
        showingProjectForm = true
    }
    private var projectForm: some View {
        let busy = model.projectOperations.contains(editingProject?.id ?? "new-project")
        return GlassComposer(symbol: "folder", prompt: "项目名称", title: $projectTitle,
                             busy: busy, blocked: editingProject == nil && model.uncertainProjectCreate,
                             cancel: { showingProjectForm = false }, submit: saveProject) {
            ComposerDate(date: hasDeadline ? dueDate : nil, pick: { day in
                dueDate = day
                hasDeadline = true
            }, clear: { hasDeadline = false })
        }
    }
    private func saveProject() {
        let original = editingProject
        let title = projectTitle
        let due = hasDeadline ? LifeOSService.day(dueDate) : nil
        let isRange = original?.end.isEmpty == false
        let start = hasDeadline && isRange ? original?.date : due
        let end = hasDeadline && isRange ? due : nil
        let originalDue = original.map { $0.end.isEmpty ? $0.date : $0.end } ?? ""
        let changed = original == nil || hasDeadline != !originalDue.isEmpty || (hasDeadline && due != String(originalDue.prefix(10)))
        Task {
            if await model.saveProject(original: original, title: title, date: start, end: end, writeDate: changed) {
                showingProjectForm = false
            }
        }
    }
    private func openProject(_ row: LifeRow) {
        if let url = URL(string: "https://www.notion.so/" + row.id.replacingOccurrences(of: "-", with: "")) { NSWorkspace.shared.open(url) }
    }
}

struct LifeOSWeightContent: View {
    @ObservedObject var model:LifeOSModel
    @State private var input=""
    @State private var loadedValue=""
    @State private var showHistory=false
    @State private var chartRange: WeightChartRange = .thirtyDays
    @FocusState private var inputFocused:Bool
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var parsed:Double? {
        guard let n=Double(input.trimmingCharacters(in:.whitespacesAndNewlines).replacingOccurrences(of:",",with:".")),n.isFinite,n>0,n<=500 else { return nil }
        return n
    }
    private var savedUnchanged:Bool { parsed != nil && model.today?.value == parsed && model.weightError == nil }
    var body: some View {
        ScrollView(.vertical) {
        VStack(alignment:.leading,spacing:14) {
            WeightTrendChartCard(
                records: chronologicalRecords,
                range: $chartRange,
                todayValue: model.today?.value,
                yesterdayValue: model.yesterday?.value
            )

            ViewThatFits(in: .horizontal) {
                HStack(spacing:8) {
                    weightInput.frame(minWidth:160)
                    Text("kg").font(.system(size:11)).foregroundStyle(WidgetTheme.secondary)
                    saveButton.fixedSize(horizontal:true,vertical:false)
                }
                VStack(spacing:8) {
                    HStack(spacing:8) {
                        weightInput
                        Text("kg").font(.system(size:11)).foregroundStyle(WidgetTheme.secondary)
                    }
                    saveButton.frame(maxWidth:.infinity)
                }
            }
            if let error=model.weightError {
                Text(error).font(.system(size:10)).foregroundStyle(WidgetTheme.danger).lineLimit(3)
            } else if !input.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && parsed == nil {
                Text("请输入有效的体重数字").font(.system(size:10)).foregroundStyle(WidgetTheme.danger)
            } else {
                HStack(spacing:4) {
                    if let recent=model.weights.first(where:{$0.value != nil && !$0.date.isEmpty}), model.yesterday == nil, model.today == nil {
                        Text("最近 \(String(recent.date.prefix(10))) · \(recent.value!,specifier:"%.2f") kg")
                    } else { Text(model.today == nil ? "回车即可记录" : "今日已记录，再次保存会更新") }
                    Spacer(minLength:0)
                }.font(.system(size:10)).foregroundStyle(WidgetTheme.secondary).lineLimit(1)
            }
            if model.reminderVisible && model.today == nil {
                Label("今天还没记录体重", systemImage: "bell")
                    .font(.system(size:10)).foregroundStyle(WidgetTheme.accent)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
            Button { withAnimation(reduceMotion ? nil : .easeInOut(duration:0.18)){showHistory.toggle()} } label: {
                HStack {
                    Text("最近记录"); Text("\(records.count)").foregroundStyle(WidgetTheme.secondary).monospacedDigit()
                    Spacer(); Image(systemName:showHistory ? "chevron.up":"chevron.down")
                }.font(.system(size:11,weight:.medium)).foregroundStyle(WidgetTheme.secondary)
            }.buttonStyle(.plain).padding(.top,2)
            if showHistory {
                LazyVStack(spacing:0) {
                        ForEach(records.prefix(30)) { row in
                            HStack {
                                Text(String(row.date.prefix(10))).foregroundStyle(WidgetTheme.secondary).monospacedDigit()
                                Spacer()
                                Text(row.value.map{String(format:"%.2f kg",$0)} ?? "—").fontWeight(.medium).monospacedDigit()
                            }.font(.system(size:12)).padding(.horizontal,12).padding(.vertical,8)
                            if row.id != records.prefix(30).last?.id {
                                Rectangle().fill(colorScheme == .dark ? Color.white.opacity(0.05) : Color.black.opacity(0.05)).frame(height:1)
                            }
                        }
                }.lifeOSCard()
            }
        }.padding(.bottom,8).frame(maxWidth:480).frame(maxWidth:.infinity)
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: model.today?.value)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: model.reminderVisible)
        .onAppear { loadToday() }
        .onChange(of:model.today?.value) { _,_ in
            if input.isEmpty || input == loadedValue { loadToday() }
        }
    }
    private var weightInput: some View {
                TextField("",text:$input,prompt:Text(model.today == nil ? "输入今日体重" : "更新今日体重").foregroundColor(WidgetTheme.secondary))
                    .textFieldStyle(.plain).font(.system(size:15,weight:.medium)).monospacedDigit().foregroundStyle(WidgetTheme.text)
                    .focused($inputFocused).padding(11)
                    .background(WidgetTheme.control,in:RoundedRectangle(cornerRadius:12,style:.continuous))
                    .overlay(RoundedRectangle(cornerRadius:12,style:.continuous).stroke(inputFocused ? WidgetTheme.accent.opacity(0.65) : .clear,lineWidth:1.2))
                    .onSubmit(save).disabled(model.isSavingWeight)
                    .accessibilityLabel("今日体重")
    }
    private var saveButton: some View {
                Button(action:save) {
                    if model.isSavingWeight { ProgressView().controlSize(.small) }
                    else {
                        Label(savedUnchanged ? "已记录" : (model.today == nil ? "记录" : "更新"), systemImage: savedUnchanged ? "checkmark" : "plus")
                            .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                    }
                }.buttonStyle(LifeOSPrimaryButtonStyle())
                    .disabled(model.busy || parsed == nil || !model.connected || savedUnchanged)
                    .help("回车保存；当天已有记录时更新原记录")
    }
    private var records:[LifeRow] { model.weights.filter{$0.value != nil && !$0.date.isEmpty} }
    private var chronologicalRecords: [WeightDataPoint] {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        let display = DateFormatter()
        display.locale = Locale(identifier: "zh_CN")
        display.dateFormat = "M月d日"
        return records.compactMap { row -> WeightDataPoint? in
            guard let val = row.value else { return nil }
            let dayStr = String(row.date.prefix(10))
            guard let date = formatter.date(from: dayStr) else { return nil }
            return WeightDataPoint(id: row.id, date: date, label: display.string(from: date), value: val)
        }
        .sorted { $0.date < $1.date }
    }
    private func compactMetric(_ label:String,value:Double?)->some View {
        HStack(alignment:.firstTextBaseline) {
            Text(label).font(.system(size:11)).foregroundStyle(WidgetTheme.secondary)
            Spacer(minLength:8)
            Text(value.map { String(format:"%.2f kg",$0) } ?? "暂无记录")
                .font(.system(size:17,weight:.medium)).monospacedDigit()
                .contentTransition(.numericText(value: value ?? 0))
        }
    }
    private func metric(_ label:String,value:Double?)->some View {
        VStack(alignment:.leading,spacing:5) {
            Text(label).font(.system(size:11)).foregroundStyle(WidgetTheme.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value.map { String(format: "%.2f", $0) } ?? "—")
                    .font(.system(size: 24, weight: .semibold)).monospacedDigit()
                    .contentTransition(.numericText(value: value ?? 0))
                    .foregroundStyle(WidgetTheme.text)
                if value != nil {
                    Text("kg").font(.system(size: 10, weight: .medium)).foregroundStyle(WidgetTheme.secondary)
                }
            }
            if value == nil { Text("暂无记录").font(.system(size:9)).foregroundStyle(WidgetTheme.secondary) }
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
    private func loadToday() {
        loadedValue=model.today?.value.map{String(format:"%.2f",$0)} ?? ""
        input=loadedValue
    }
    private func save() {
        guard parsed != nil, !model.busy, !model.isSavingWeight, !savedUnchanged else { return }
        let submitted=input
        Task {
            if await model.saveWeight(submitted) {
                loadedValue=model.today?.value.map{String(format:"%.2f",$0)} ?? submitted
                if input == submitted { input=loadedValue; inputFocused=false }
            }
        }
    }
}

struct LifeOSSyncCaption: View {
    @ObservedObject var model:LifeOSModel
    var body: some View {
        HStack(spacing:5) {
            if let error=model.syncError {
                Button { Task { await model.refresh() } } label: {
                    Label(model.busy ? "正在重试…" : "连接异常 · 点击重试",systemImage:"exclamationmark.circle")
                }.buttonStyle(.plain).foregroundStyle(WidgetTheme.warning).help(error).disabled(model.busy)
            } else if model.lastSync != nil {
                Image(systemName:"checkmark.circle").foregroundStyle(WidgetTheme.success.opacity(0.8))
                Text(model.busy ? "正在同步…" : "已同步")
                Spacer()
                if let last=model.lastSync { Text(last,style:.time).monospacedDigit() }
            } else { Image(systemName:"clock"); Text(model.connected ? "正在连接…" : "请在设置中连接 Notion") }
        }.font(.system(size:10)).foregroundStyle(WidgetTheme.secondary)
    }
}

struct LifeOSSettingsPanel: View {
    @ObservedObject var model:LifeOSModel
    @ObservedObject var motivation:MotivationViewModel
    let onBack:()->Void
    @State private var token=""
    @State private var showConnection=false
    @State private var settingsError:String?
    @AppStorage(WidgetAppearance.preferenceKey) private var appearance: WidgetAppearance = .system
    @AppStorage(WidgetTheme.glassOpacityKey) private var glassOpacity: Double = WidgetTheme.defaultGlassOpacity
    @AppStorage(WidgetTheme.glassBlurKey) private var glassBlur: Double = WidgetTheme.defaultGlassBlur
    @AppStorage("priorityInkStrength") private var inkStrength = 0.7
    @AppStorage("priorityInkDuration") private var inkDuration = 2.6
    @AppStorage(WidgetTheme.cardOpacityKey) private var cardOpacity: Double = WidgetTheme.defaultCardOpacity
    var body: some View {
        VStack(spacing:0) {
            HStack {
                Button(action:onBack) { Image(systemName:"chevron.left") }.buttonStyle(FloatingWidgetActionButtonStyle())
                Spacer(); Text("设置").font(.system(size:13,weight:.medium)); Spacer()
                Color.clear.frame(width:26,height:26)
            }.padding(.horizontal,16).padding(.vertical,12)
                .background(Color.clear.contentShape(Rectangle()).gesture(WindowDragGesture()))
            Rectangle().fill(WidgetTheme.border).frame(height:1)
            ScrollView(showsIndicators:false) {
                VStack(alignment:.leading,spacing:14) {
                    DisclosureGroup(isExpanded:$showConnection) {
                        VStack(alignment:.leading,spacing:10) {
                            Text("Tasks · Projects · Weight Tracker").font(.system(size:10)).foregroundStyle(WidgetTheme.secondary)
                            SecureField("更换 Notion Token",text:$token).textFieldStyle(.plain).font(.system(size:12))
                                .padding(11).background(WidgetTheme.control,in:RoundedRectangle(cornerRadius:10))
                            Button("保存并验证连接") { let value=token; token=""; Task { await model.connect(value) } }
                                .buttonStyle(LifeOSPrimaryButtonStyle()).disabled(token.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || model.busy)
                            Text("凭证安全保存在 macOS 钥匙串").font(.system(size:10)).foregroundStyle(WidgetTheme.secondary)
                        }.padding(.top,10)
                    } label: {
                        HStack {
                            Label("Notion",systemImage:"link").font(.system(size:12,weight:.medium))
                            Spacer()
                            Text(model.syncError == nil && model.connected ? "已连接" : "检查连接")
                                .font(.system(size:10)).foregroundStyle(WidgetTheme.secondary)
                        }
                    }.padding(12).lifeOSCard()
                    VStack(alignment:.leading,spacing:12) {
                        HStack {
                            Label("体重提醒",systemImage:"bell").font(.system(size:12,weight:.medium))
                            Spacer()
                            PomodoroSwitch(isOn:$model.reminderEnabled).accessibilityLabel("启用体重提醒")
                        }
                        if model.reminderEnabled {
                            HStack {
                                Text("每天").font(.system(size:12)); Spacer()
                                DatePicker("提醒时间",selection:reminderTime,displayedComponents:.hourAndMinute)
                                    .labelsHidden().datePickerStyle(.field).font(.system(size:12))
                            }
                            Text("当天已记录则跳过；休眠后唤醒补检查")
                                .font(.system(size:10)).foregroundStyle(WidgetTheme.secondary)
                        }
                    }.padding(12).lifeOSCard()
                    VStack(spacing:12) {
                        Picker(selection: $appearance) {
                            ForEach(WidgetAppearance.allCases) { option in
                                Text(option.title).tag(option)
                            }
                        } label: {
                            Label("外观", systemImage: "circle.lefthalf.filled").font(.system(size: 12))
                        }
                        .onChange(of: appearance) { _, option in option.apply() }
                        Rectangle().fill(WidgetTheme.border).frame(height:1)
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Label("玻璃模糊度", systemImage: "aqi.medium").font(.system(size: 12))
                                Spacer()
                                Text("\(Int((glassBlur * 100).rounded()))%")
                                    .font(.system(size: 11, weight: .medium, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(WidgetTheme.secondary)
                            }
                            Slider(value: $glassBlur, in: 0.0...1.0, step: 0.05)
                                .tint(WidgetTheme.accent)
                        }
                        Rectangle().fill(WidgetTheme.border).frame(height:1)
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Label("玻璃底色浓度", systemImage: "drop.halffull").font(.system(size: 12))
                                Spacer()
                                Text("\(Int((glassOpacity * 100).rounded()))%")
                                    .font(.system(size: 11, weight: .medium, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(WidgetTheme.secondary)
                            }
                            Slider(value: $glassOpacity, in: 0.0...0.85, step: 0.05)
                                .tint(WidgetTheme.accent)
                        }
                        Rectangle().fill(WidgetTheme.border).frame(height:1)
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Label("组件背景透明度", systemImage: "square.on.square").font(.system(size: 12))
                                Spacer()
                                Text("\(Int((cardOpacity * 100).rounded()))%")
                                    .font(.system(size: 11, weight: .medium, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(WidgetTheme.secondary)
                            }
                            Slider(value: $cardOpacity, in: 0.05...0.95, step: 0.05)
                                .tint(WidgetTheme.accent)
                        }
                        Rectangle().fill(WidgetTheme.border).frame(height:1)
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Label("优先级墨色", systemImage: "drop.fill")
                                Spacer()
                                Text(inkStrength == 0 ? "关闭" : "\(Int((inkStrength * 100).rounded()))%")
                                    .foregroundStyle(WidgetTheme.secondary).monospacedDigit()
                            }
                            Slider(value: $inkStrength, in: 0...1, step: 0.05)
                                .accessibilityLabel("优先级墨色浓度")
                            if inkStrength > 0 {
                                HStack {
                                    Label("晕开时间", systemImage: "timer")
                                    Spacer()
                                    Text("\(inkDuration, specifier: "%.1f") 秒")
                                        .foregroundStyle(WidgetTheme.secondary).monospacedDigit()
                                }
                                Slider(value: $inkDuration, in: 0.1...4, step: 0.1)
                                    .accessibilityLabel("晕开时间")
                            }
                        }.font(.system(size: 12)).tint(WidgetTheme.accent)
                        Rectangle().fill(WidgetTheme.border).frame(height:1)
                        HStack {
                            Text("登录时启动").font(.system(size:12)); Spacer()
                            PomodoroSwitch(isOn:Binding(get:{model.loginEnabled},set:{setLogin($0)})).accessibilityLabel("登录时启动")
                        }
                        Rectangle().fill(WidgetTheme.border).frame(height:1)
                        HStack {
                            Text("显示激励话术").font(.system(size:12)); Spacer()
                            PomodoroSwitch(isOn:Binding(get:{motivation.isEnabled},set:{motivation.setEnabled($0)})).accessibilityLabel("激励话术")
                        }
                    }.padding(12).lifeOSCard()
                    if let settingsError { Text(settingsError).font(.system(size:10)).foregroundStyle(.red) }
                    Text("提醒和显示设置即时保存").font(.system(size:10)).foregroundStyle(WidgetTheme.secondary)
                    LifeOSSyncCaption(model:model)
                }.padding(16).frame(maxWidth:480).frame(maxWidth:.infinity)
            }
        }
        .foregroundStyle(WidgetTheme.text).tint(WidgetTheme.accent)
        .onChange(of:model.hour){_,_ in model.saveReminderPreferences()}
        .onChange(of:model.minute){_,_ in model.saveReminderPreferences()}
        .onChange(of:model.reminderEnabled){_,_ in model.saveReminderPreferences()}
    }
    private var reminderTime:Binding<Date> {
        Binding(get:{Calendar.current.date(bySettingHour:model.hour,minute:model.minute,second:0,of:Date()) ?? Date()},set:{value in
            let parts=Calendar.current.dateComponents([.hour,.minute],from:value)
            model.hour=parts.hour ?? 8; model.minute=parts.minute ?? 0
        })
    }
    private func setLogin(_ enabled:Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            model.loginEnabled=SMAppService.mainApp.status == .enabled
            settingsError=nil
        } catch { settingsError=error.localizedDescription }
    }
}
struct LifeOSPrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) var enabled
    func makeBody(configuration:Configuration)->some View {
        configuration.label.font(.system(size:12,weight:.medium)).foregroundStyle(.white)
            .padding(.horizontal,14).padding(.vertical,11)
            .background(WidgetTheme.primaryAction,in:RoundedRectangle(cornerRadius:12))
            .opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.4)
    }
}
private extension View {
    func lifeOSCard()->some View {
        self.modifier(LumaGlass())
    }
}

private enum WeightChartRange: String, CaseIterable, Identifiable {
    case sevenDays = "7天"
    case thirtyDays = "30天"
    case all = "全部"
    var id: String { rawValue }
}

private struct WeightDataPoint: Identifiable, Equatable {
    let id: String
    let date: Date
    let label: String
    let value: Double
}

private struct WeightTrendChartCard: View {
    let records: [WeightDataPoint]
    @Binding var range: WeightChartRange
    let todayValue: Double?
    let yesterdayValue: Double?

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var rangeNamespace
    @State private var hoveredIndex: Int?
    @State private var drawProgress: CGFloat = 0
    @State private var pulseExpanded = false

    private var filteredPoints: [WeightDataPoint] {
        guard !records.isEmpty else { return [] }
        let cal = Calendar(identifier: .gregorian)
        let now = Date()
        switch range {
        case .sevenDays:
            let cutoff = cal.date(byAdding: .day, value: -7, to: now) ?? now
            let sub = records.filter { $0.date >= cutoff }
            return sub.isEmpty ? Array(records.suffix(7)) : sub
        case .thirtyDays:
            let cutoff = cal.date(byAdding: .day, value: -30, to: now) ?? now
            let sub = records.filter { $0.date >= cutoff }
            return sub.isEmpty ? Array(records.suffix(30)) : sub
        case .all:
            return records
        }
    }

    private var activePoint: WeightDataPoint? {
        if let hoveredIndex, filteredPoints.indices.contains(hoveredIndex) {
            return filteredPoints[hoveredIndex]
        }
        return filteredPoints.last
    }

    private var deltaValue: Double? {
        guard let current = activePoint?.value, let baseline = filteredPoints.first?.value, filteredPoints.count > 1 else {
            if let todayValue, let yesterdayValue { return todayValue - yesterdayValue }
            return nil
        }
        return current - baseline
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(hoveredIndex != nil ? (activePoint?.label ?? "当前") : (todayValue != nil ? "今日体重" : "近期体重"))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(WidgetTheme.secondary)
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(activePoint.map { String(format: "%.2f", $0.value) } ?? "—")
                            .font(.system(size: 25, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(WidgetTheme.text)
                            .contentTransition(.numericText(value: activePoint?.value ?? 0))
                        if activePoint != nil {
                            Text("kg")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(WidgetTheme.secondary)
                        }
                        if let deltaValue {
                            let down = deltaValue <= 0
                            Text(String(format: "%@%.2f", down ? "" : "+", deltaValue))
                                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(down ? WidgetTheme.accent : WidgetTheme.warning)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(
                                    Capsule().fill((down ? WidgetTheme.accent : WidgetTheme.warning).opacity(0.14))
                                )
                        }
                    }
                }

                Spacer()

                HStack(spacing: 2) {
                    ForEach(WeightChartRange.allCases) { item in
                        let selected = range == item
                        Button {
                            withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.82)) {
                                range = item
                                hoveredIndex = nil
                            }
                        } label: {
                            Text(item.rawValue)
                                .font(.system(size: 10.5, weight: selected ? .semibold : .medium))
                                .foregroundStyle(selected ? WidgetTheme.text : WidgetTheme.secondary)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 4)
                                .background {
                                    if selected {
                                        Capsule()
                                            .fill(colorScheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.08))
                                            .matchedGeometryEffect(id: "weightRange", in: rangeNamespace)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            chartBody
                .frame(height: 112)
        }
        .padding(14)
        .lifeOSCard()
        .onAppear {
            animateReveal()
            if !reduceMotion {
                withAnimation(.easeInOut(duration: 1.8).repeatCount(3, autoreverses: true)) {
                    pulseExpanded = true
                }
            }
        }
        .onChange(of: range) { _, _ in
            animateReveal()
        }
        .onChange(of: records.count) { _, _ in
            animateReveal()
        }
    }

    private func animateReveal() {
        if reduceMotion {
            drawProgress = 1
            return
        }
        drawProgress = 0
        withAnimation(.easeOut(duration: 0.55)) {
            drawProgress = 1
        }
    }

    @ViewBuilder
    private var chartBody: some View {
        if filteredPoints.isEmpty {
            VStack(spacing: 6) {
                DashedBaseline()
                Text("记录体重后将在此生成趋势曲线")
                    .font(.system(size: 11))
                    .foregroundStyle(WidgetTheme.secondary.opacity(0.8))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if filteredPoints.count == 1, let only = filteredPoints.first {
            ZStack {
                DashedBaseline()
                VStack(spacing: 8) {
                    haloDot
                    Text("再记录几天，趋势就会慢慢长出来 · \(String(format: "%.2f kg", only.value))")
                        .font(.system(size: 10.5))
                        .foregroundStyle(WidgetTheme.secondary)
                }
            }
        } else {
            GeometryReader { geo in
                let pts = mappedPoints(in: geo.size)
                let linePath = smoothPath(points: pts)
                let areaPath = areaFillPath(points: pts, height: geo.size.height)

                ZStack(alignment: .topLeading) {
                    // Subtle dashed average baseline
                    DashedBaseline()
                        .position(x: geo.size.width / 2, y: geo.size.height * 0.5)

                    // Soft vertical area gradient
                    areaPath
                        .fill(
                            LinearGradient(
                                stops: [
                                    .init(color: WidgetTheme.emeraldGlow.opacity(0.24 * drawProgress), location: 0),
                                    .init(color: WidgetTheme.emeraldGlow.opacity(0.06 * drawProgress), location: 0.5),
                                    .init(color: .clear, location: 1)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )

                    // Outer soft emerald glow
                    linePath
                        .trim(from: 0, to: drawProgress)
                        .stroke(
                            WidgetTheme.emeraldGlow.opacity(0.24),
                            style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round)
                        )
                        .blur(radius: 3)

                    // Main crisp gradient spline
                    linePath
                        .trim(from: 0, to: drawProgress)
                        .stroke(
                            LinearGradient(
                                colors: [WidgetTheme.accent.opacity(0.8), WidgetTheme.accent],
                                startPoint: .leading,
                                endPoint: .trailing
                            ),
                            style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
                        )

                    // Resting latest-day breathing dot
                    if hoveredIndex == nil, let last = pts.last, drawProgress > 0.92 {
                        haloDot
                            .position(last)
                    }

                    // Interactive scrub guide + bullseye dot
                    if let hoveredIndex, pts.indices.contains(hoveredIndex) {
                        let target = pts[hoveredIndex]
                        Rectangle()
                            .fill(
                                LinearGradient(
                                    colors: [.clear, Color.white.opacity(colorScheme == .dark ? 0.32 : 0.25), .clear],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            .frame(width: 1, height: geo.size.height)
                            .position(x: target.x, y: geo.size.height / 2)

                        bullseyeDot
                            .position(target)
                    }
                }
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let location):
                        hoveredIndex = nearestIndex(for: location.x, points: pts)
                    case .ended:
                        hoveredIndex = nil
                    }
                }
            }
        }
    }

    private var haloDot: some View {
        ZStack {
            Circle()
                .fill(WidgetTheme.emeraldGlow.opacity(pulseExpanded ? 0.14 : 0.28))
                .frame(width: pulseExpanded ? 18 : 12, height: pulseExpanded ? 18 : 12)
            Circle()
                .fill(Color.white)
                .frame(width: 7, height: 7)
                .overlay(Circle().stroke(WidgetTheme.emeraldGlow, lineWidth: 2))
                .shadow(color: WidgetTheme.emeraldGlow.opacity(0.6), radius: 4)
        }
    }

    private var bullseyeDot: some View {
        ZStack {
            Circle()
                .fill(WidgetTheme.emeraldGlow.opacity(0.24))
                .frame(width: 18, height: 18)
            Circle()
                .fill(Color.white)
                .frame(width: 8, height: 8)
                .overlay(Circle().stroke(WidgetTheme.emeraldGlow, lineWidth: 2))
                .shadow(color: WidgetTheme.emeraldGlow.opacity(0.65), radius: 5)
        }
    }

    private func mappedPoints(in size: CGSize) -> [CGPoint] {
        let vals = filteredPoints.map(\.value)
        let minV = vals.min() ?? 0
        let maxV = vals.max() ?? 1
        let span = max(0.4, maxV - minV)
        let padY: CGFloat = 14
        let padX: CGFloat = 6
        let usableH = max(1, size.height - padY * 2)
        let usableW = max(1, size.width - padX * 2)
        let count = filteredPoints.count
        return filteredPoints.enumerated().map { idx, pt in
            let x = padX + (count > 1 ? CGFloat(idx) / CGFloat(count - 1) * usableW : usableW / 2)
            let normalized = CGFloat((pt.value - minV) / span)
            let y = padY + (1 - normalized) * usableH
            return CGPoint(x: x, y: y)
        }
    }

    private func smoothPath(points: [CGPoint]) -> Path {
        var path = Path()
        guard points.count > 1 else { return path }
        path.move(to: points[0])
        for i in 0..<(points.count - 1) {
            let p0 = i > 0 ? points[i - 1] : points[i]
            let p1 = points[i]
            let p2 = points[i + 1]
            let p3 = i + 2 < points.count ? points[i + 2] : p2
            let cp1 = CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6)
            let cp2 = CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6)
            path.addCurve(to: p2, control1: cp1, control2: cp2)
        }
        return path
    }

    private func areaFillPath(points: [CGPoint], height: CGFloat) -> Path {
        var path = smoothPath(points: points)
        guard let first = points.first, let last = points.last else { return path }
        path.addLine(to: CGPoint(x: last.x, y: height))
        path.addLine(to: CGPoint(x: first.x, y: height))
        path.closeSubpath()
        return path
    }

    private func nearestIndex(for x: CGFloat, points: [CGPoint]) -> Int? {
        guard !points.isEmpty else { return nil }
        return points.enumerated().min(by: { abs($0.element.x - x) < abs($1.element.x - x) })?.offset
    }
}

private struct DashedBaseline: View {
    @Environment(\.colorScheme) private var colorScheme
    var body: some View {
        Rectangle()
            .fill(.clear)
            .frame(height: 1)
            .overlay(
                GeometryReader { geo in
                    Path { p in
                        p.move(to: .zero)
                        p.addLine(to: CGPoint(x: geo.size.width, y: 0))
                    }
                    .stroke(
                        colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.08),
                        style: StrokeStyle(lineWidth: 1, dash: [4, 4])
                    )
                }
            )
    }
}
