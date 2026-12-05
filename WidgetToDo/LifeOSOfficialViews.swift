import SwiftUI
import AppKit
import ServiceManagement

enum LifeOSTab: String, CaseIterable {
    case projects, weight
    var title:String { self == .projects ? "项目" : "追踪" }
}

enum TrackerHubSection: String, CaseIterable, Identifiable {
    case habits = "日常习惯"
    case weight = "体重曲线"
    var id: String { rawValue }
}

struct LifeOSDetailPanel: View {
    @ObservedObject var model:LifeOSModel
    @ObservedObject var habitStore: DailyHabitStore
    let tab:LifeOSTab
    @Binding var trackerSection: TrackerHubSection
    @Namespace private var trackerSectionNamespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        model: LifeOSModel,
        habitStore: DailyHabitStore,
        tab: LifeOSTab,
        trackerSection: Binding<TrackerHubSection> = .constant(.habits)
    ) {
        self.model = model
        self.habitStore = habitStore
        self.tab = tab
        _trackerSection = trackerSection
    }

    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            if tab == .projects {
                projects
            } else {
                trackerHubHeader
                if trackerSection == .habits {
                    DailyTrackerHubContent(store: habitStore)
                } else {
                    LifeOSWeightContent(model: model)
                }
            }
        }.foregroundStyle(WidgetTheme.text)
    }

    private var trackerHubHeader: some View {
        HStack(spacing: 3) {
            ForEach(TrackerHubSection.allCases) { item in
                let active = trackerSection == item
                Button {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.8)) {
                        trackerSection = item
                    }
                } label: {
                    Text(item.rawValue)
                        .font(.system(size: 11, weight: active ? .semibold : .regular))
                        .foregroundStyle(active ? WidgetTheme.text : WidgetTheme.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .background {
                            if active {
                                Capsule(style: .continuous)
                                    .fill(WidgetTheme.control)
                                    .matchedGeometryEffect(id: "trackerSectionPill", in: trackerSectionNamespace)
                            }
                        }
                        .contentShape(Capsule(style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(WidgetTheme.control.opacity(0.6), in: Capsule(style: .continuous))
    }
    private var projects: some View {
        ScrollView(.vertical,showsIndicators:false) {
            LazyVStack(alignment:.leading,spacing:10) {
                if model.projects.isEmpty {
                    VStack(spacing:8) {
                        Image(systemName:"checkmark.seal").font(.system(size:24)).foregroundStyle(WidgetTheme.accent)
                        Text("暂无进行中的项目").font(.system(size:12)).foregroundStyle(WidgetTheme.secondary)
                    }.frame(maxWidth:.infinity).padding(.vertical,30)
                }
                ForEach(model.projects.sorted{deadline($0) < deadline($1)}) { row in
                    Button { openProject(row) } label: { projectCard(row) }
                        .buttonStyle(.plain).help("在 Notion 打开项目")
                }
            }
        }
    }
    private func deadline(_ row:LifeRow)->String {
        let raw=row.end.isEmpty ? row.date : row.end
        return raw.isEmpty ? "9999-99-99" : String(raw.prefix(10))
    }
    private func projectCard(_ row:LifeRow)->some View {
        let progress=min(max(row.value ?? 0,0),1)
        let due=deadline(row)
        let overdue=due < LifeOSService.day()
        return VStack(alignment:.leading,spacing:10) {
            HStack(alignment:.top,spacing:10) {
                Text(row.title.isEmpty ? "未命名项目" : row.title)
                    .font(.system(size:13,weight:.semibold)).lineLimit(2).multilineTextAlignment(.leading)
                Spacer(minLength:0)
                Text("\(Int((progress*100).rounded()))%")
                    .font(.system(size:12,weight:.semibold)).monospacedDigit().foregroundStyle(WidgetTheme.accent)
            }
            GeometryReader { geometry in
                Capsule().fill(WidgetTheme.control)
                    .overlay(alignment:.leading) { Capsule().fill(WidgetTheme.accent).frame(width:geometry.size.width*progress) }
            }.frame(height:4)
            HStack(spacing:6) {
                Circle().fill(progress == 0 ? WidgetTheme.secondary.opacity(0.5) : WidgetTheme.accent).frame(width:4,height:4)
                Text(progress == 0 ? "未开始" : "进行中")
                Spacer()
                if due != "9999-99-99" {
                    Image(systemName:overdue ? "clock.badge.exclamationmark" : "calendar")
                    Text((overdue ? "已逾期 · " : "截止 ")+String(due.dropFirst(5)).replacingOccurrences(of:"-",with:"/"))
                        .foregroundStyle(overdue ? WidgetTheme.warning : WidgetTheme.secondary)
                } else { Text("未设截止日") }
            }.font(.system(size:10)).foregroundStyle(WidgetTheme.secondary)
        }.padding(13).lifeOSCard()
    }
    private func openProject(_ row:LifeRow) {
        if let url=URL(string:"https://www.notion.so/"+row.id.replacingOccurrences(of:"-",with:"")) { NSWorkspace.shared.open(url) }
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
        self.modifier(LifeOSElevatedCardModifier())
    }
}

private struct LifeOSElevatedCardModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(WidgetTheme.cardOpacityKey) private var cardOpacity: Double = WidgetTheme.defaultCardOpacity
    func body(content: Content) -> some View {
        let clamped = min(max(cardOpacity, 0.05), 0.95)
        content.background(
            colorScheme == .dark ? Color(red: 0.09, green: 0.08, blue: 0.08).opacity(clamped) : Color.white.opacity(clamped),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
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
                withAnimation(.easeInOut(duration: 1.8).repeatForever(autoreverses: true)) {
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
