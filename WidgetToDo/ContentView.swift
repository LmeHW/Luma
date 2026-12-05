import Combine
import AppKit
import SwiftUI

private enum AppWindowChrome {
    static let cornerRadius: CGFloat = WidgetTheme.cornerRadius
}

struct ContentView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var rootViewModel: RootViewModel

    var body: some View {
        Group {
            switch rootViewModel.screen {
            case .loading:
                ProgressView(rootViewModel.languageStore.text(.appLoading))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .welcome:
                WelcomeView(
                    onStartConfig: {
                        rootViewModel.screen = .onboarding
                    },
                    onClose: {
                        NSApp.keyWindow?.orderOut(nil)
                    }
                )
            case .onboarding:
                OnboardingView(
                    viewModel: rootViewModel.onboardingViewModel,
                    mode: .onboarding,
                    onBack: {
                        rootViewModel.screen = .welcome
                    },
                    onLanguageChange: rootViewModel.selectLanguage
                )
            case .settings:
                if let lifeOS = rootViewModel.lifeOSModel {
                    LifeOSSettingsPanel(model:lifeOS, motivation:rootViewModel.motivationViewModel,
                                        onBack:rootViewModel.returnFromSettings)
                } else {
                OnboardingView(
                    viewModel: rootViewModel.onboardingViewModel,
                    motivationViewModel: rootViewModel.motivationViewModel,
                mode: .settings,
                onBack: rootViewModel.returnFromSettings,
                onResetConfiguration: {
                    await rootViewModel.resetConfigurationFromSettings()
                },
                onLanguageChange: rootViewModel.selectLanguage
                )
                }
            case .widget:
                widgetContent
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            if !rootViewModel.isMiniMode {
                ZStack {
                    WidgetPanelSurface()
                    Color.black.opacity(0.004)
                        .contentShape(RoundedRectangle(cornerRadius: AppWindowChrome.cornerRadius, style: .continuous))
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: AppWindowChrome.cornerRadius, style: .continuous))
        .overlay(alignment: .bottomTrailing) {
            if !rootViewModel.isMiniMode {
                WidgetResizeHandle()
                    .frame(width: 30, height: 30)
                    .padding(3)
            }
        }
        .environmentObject(rootViewModel.languageStore)
        .environment(\.locale, rootViewModel.languageStore.language.locale)
        .tint(WidgetTheme.accent)
        .task {
            if rootViewModel.screen == .loading && rootViewModel.lifeOSModel == nil {
                await rootViewModel.bootstrap()
            }
        }
    }

    private var widgetContent: some View {
        GeometryReader { geometry in
            if rootViewModel.isMiniMode {
                miniCapsuleView
                    .frame(width: MiniModeLayoutEngine.defaultMiniSize.width,
                           height: MiniModeLayoutEngine.defaultMiniSize.height)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .transition(miniModeTransition)
            } else {
                FloatingWidgetView(
                    todoViewModel: rootViewModel.todoListViewModel,
                    journalViewModel: rootViewModel.journalViewModel,
                    motivationViewModel: rootViewModel.motivationViewModel,
                    habitStore: rootViewModel.habitStore,
                    refreshAction: rootViewModel.synchronizeWorkspace,
                    bannerMessage: rootViewModel.bannerMessage,
                    bannerMessageKey: rootViewModel.bannerMessageKey,
                    activeTab: rootViewModel.miniActiveTab,
                    onActiveTabChange: { tab in
                        rootViewModel.miniActiveTab = tab
                        Task { await rootViewModel.persistMiniModeState() }
                    },
                    onCollapse: {
                        rootViewModel.collapse()
                    },
                    lifeOSModel: rootViewModel.lifeOSModel,
                    lifeTab: $rootViewModel.lifeTab,
                    showPulse: $rootViewModel.showFootprint,
                    footprintSection: $rootViewModel.footprintSection,
                    isPinned: rootViewModel.isPinned,
                    onTogglePin: { rootViewModel.togglePin() },
                    onSettings: rootViewModel.openSettings
                )
                .frame(width: geometry.size.width, height: geometry.size.height)
                .transition(miniModeTransition)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: rootViewModel.isMiniMode)
    }

    private var miniModeTransition: AnyTransition {
        reduceMotion ? .identity : .opacity.combined(with: .scale(scale: 0.92, anchor: .topTrailing))
    }

    private var miniCapsuleView: some View {
        Group {
            switch rootViewModel.miniActiveTab {
            case .todo:
                TodoMiniCapsuleView(
                    completedCount: completedTaskCount,
                    totalCount: rootViewModel.todoListViewModel.tasks.count,
                    onExpand: { rootViewModel.expand() },
                    onClose: { NSApp.keyWindow?.orderOut(nil) }
                )
            case .journal:
                JournalMiniCapsuleView(
                    wordCount: rootViewModel.journalViewModel.editorText.count,
                    statusMessage: rootViewModel.journalViewModel.statusMessage.map {
                        rootViewModel.languageStore.text($0)
                    },
                    onExpand: { rootViewModel.expand() },
                    onClose: { NSApp.keyWindow?.orderOut(nil) }
                )
            }
        }
    }

    private var completedTaskCount: Int {
        rootViewModel.todoListViewModel.tasks.filter(\.isDone).count
    }
}

@MainActor
final class RootViewModel: ObservableObject {
    enum Screen {
        case loading
        case welcome
        case onboarding
        case settings
        case widget
    }

    @Published var screen: Screen = .loading
    @Published var bannerMessage: AppMessage?
    @Published var bannerMessageKey: AppText.Key?
    @Published var isMiniMode: Bool = false
    @Published var isPinned: Bool = false
    @Published var miniActiveTab: MiniActiveTab = .todo
    @Published var lifeTab: LifeOSTab?
    @Published var showFootprint: Bool = false
    @Published var footprintSection: FootprintSection = .heatmap

    let languageStore = LanguageStore.shared

    private var screenBeforeSettings: Screen = .widget
    private var cancellables = Set<AnyCancellable>()
    private let repository: NotionRepository
    weak var windowManager: FloatingWindowManager?

    let lifeOSModel: LifeOSModel?
    let onboardingViewModel: OnboardingViewModel
    let todoListViewModel: TodoListViewModel
    let journalViewModel: JournalViewModel
    let motivationViewModel = MotivationViewModel()
    let habitStore = DailyHabitStore()

    init(repository: NotionRepository, lifeOSModel: LifeOSModel? = nil, openURL: @escaping @MainActor (URL) -> Void) {
        self.repository = repository
        self.lifeOSModel = lifeOSModel
        todoListViewModel = TodoListViewModel(repository: repository, hasPriorityField: true, openURL: openURL)
        journalViewModel = JournalViewModel(repository: repository, openURL: openURL)
        onboardingViewModel = OnboardingViewModel(repository: repository)
        lifeOSModel?.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in:&cancellables)
        languageStore.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        onboardingViewModel.didFinishSetup = { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let snapshot = try? await self.onboardingViewModel.loadSnapshot() {
                    self.todoListViewModel.configure(choiceField: snapshot.choiceField)
                }
                await self.refreshWorkspace()
            }
        }
    }

    func applyMiniModeState(_ state: MiniModeState) {
        isMiniMode = state.isMiniMode
        miniActiveTab = state.activeTab
        windowManager?.setInitialState(isMiniMode: state.isMiniMode, normalFrame: state.normalFrame)
    }

    func collapse() {
        guard !isMiniMode else { return }
        // 先启动窗口 frame 动画，再切换内容状态：让面板立即开始移动，降低点击后的感知延迟
        windowManager?.collapse { [weak self] in
            Task { await self?.persistMiniModeState() }
        }
        isMiniMode = true
    }

    func expand() {
        guard isMiniMode else { return }
        windowManager?.expand { [weak self] in
            Task { await self?.persistMiniModeState() }
        }
        isMiniMode = false
    }

    func toggleMiniMode() {
        isMiniMode ? expand() : collapse()
    }

    func persistMiniModeState() async {
        do {
            let normalFrame = windowManager?.currentFrameForPersistence()
            let state = MiniModeState(
                isMiniMode: isMiniMode,
                activeTab: miniActiveTab,
                normalFrame: normalFrame
            )
            try await repository.saveMiniModeState(state)
        } catch {
            // 窗口状态持久化失败不影响主流程；下次启动回退到默认形态。
        }
    }

    func bootstrap() async {
        if let language = try? await repository.loadAppLanguage() {
            languageStore.apply(language)
        }
        await motivationViewModel.load()
        do {
            let snapshot = try await onboardingViewModel.loadSnapshot()
            todoListViewModel.configure(choiceField: snapshot.choiceField)
            if snapshot.hasToken, snapshot.tasksDatabaseID != nil, (lifeOSModel != nil || snapshot.journalDatabaseID != nil) {
                screen = .widget
                await refreshWorkspace()
            } else {
                screen = .welcome
            }
        } catch {
            screen = .welcome
            bannerMessageKey = nil
            bannerMessage = AppMessage(.startupFailed, arguments: [error.localizedDescription])
        }
    }

    func synchronizeWorkspace() async {
        _ = await repository.drainPendingMutations()
        await lifeOSModel?.refresh()
        await refreshWorkspace()
    }

    func refreshWorkspace() async {
        screen = .widget
        if let snapshot = try? await onboardingViewModel.loadSnapshot() {
            todoListViewModel.configure(choiceField: snapshot.choiceField)
        }
        await todoListViewModel.load()
        // 日记走编辑感知同步：有未保存编辑时先落盘再拉取，避免覆盖正在输入的内容。
        if lifeOSModel == nil { await journalViewModel.reloadFromNotion() }
        if todoListViewModel.errorMessage == nil, (lifeOSModel != nil || journalViewModel.errorMessage == nil) {
            bannerMessage = AppMessage(.workspaceSynced)
            bannerMessageKey = nil
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                self?.bannerMessage = nil
            }
        } else if let message = todoListViewModel.errorMessage ?? journalViewModel.errorMessage {
            bannerMessageKey = nil
            bannerMessage = message
        }
    }

    func openWeight() {
        guard lifeOSModel != nil else { return }
        let mainScreen = screen == .settings ? screenBeforeSettings : screen
        guard mainScreen == .widget else { return }
        if isMiniMode { expand() }
        lifeTab = nil
        footprintSection = .weight
        showFootprint = true
        screen = .widget
    }

    func togglePin() {
        isPinned.toggle()
        windowManager?.setPinned(isPinned)
    }

    func openSettings() {
        guard screen != .settings else { return }
        if isMiniMode { expand() }
        screenBeforeSettings = screen
        screen = .settings
        guard lifeOSModel == nil else { return }
        Task { @MainActor [weak self] in
            do {
                let snapshot = try await self?.onboardingViewModel.loadSnapshot()
                if let snapshot {
                    self?.todoListViewModel.configure(choiceField: snapshot.choiceField)
                }
            } catch {
                self?.onboardingViewModel.statusMessageKey = nil
                self?.onboardingViewModel.statusMessage = AppMessage(.settingsLoadFailed, arguments: [error.localizedDescription])
                self?.onboardingViewModel.isErrorState = true
            }
        }
    }

    func selectLanguage(_ language: AppLanguage) {
        guard languageStore.language != language else { return }
        let previousLanguage = languageStore.language
        languageStore.apply(language)

        Task { @MainActor [weak self] in
            do {
                try await self?.repository.saveAppLanguage(language)
            } catch {
                self?.languageStore.apply(previousLanguage)
                self?.onboardingViewModel.statusMessageKey = nil
                self?.onboardingViewModel.statusMessage = AppMessage(.savingLanguageFailed)
                self?.onboardingViewModel.isErrorState = true
            }
        }
    }

    func resetConfigurationFromSettings() async {
        do {
            try await onboardingViewModel.resetConfigurationForRestart()
            screenBeforeSettings = .welcome
            bannerMessage = nil
            bannerMessageKey = nil
            screen = .welcome
        } catch {
            onboardingViewModel.statusMessageKey = nil
            onboardingViewModel.statusMessage = AppMessage(.resetConfigurationFailed)
            onboardingViewModel.isErrorState = true
        }
    }

    func returnFromSettings() {
        screen = screenBeforeSettings
    }
}

struct OnboardingView: View {
    enum Mode {
        case onboarding
        case settings
    }

    private enum DatabaseHelpTopic: String, Identifiable {
        case tasks
        case journal

        var id: String { rawValue }
    }

    @ObservedObject var viewModel: OnboardingViewModel
    @ObservedObject var motivationViewModel: MotivationViewModel = MotivationViewModel()
    let mode: Mode
    var onBack: (() -> Void)?
    var onResetConfiguration: (() async -> Void)?
    var onLanguageChange: ((AppLanguage) -> Void)?
    @EnvironmentObject private var languageStore: LanguageStore
    @State private var isShowingTokenHelp = false
    @State private var activeDatabaseHelpTopic: DatabaseHelpTopic?
    @State private var showingResetConfirmation = false
    @State private var isResetActionPending = false
    @State private var isAppeared = false
    @State private var isPrimaryButtonHovered = false

    private var isOnboardingMode: Bool {
        mode == .onboarding
    }

    var body: some View {
        ZStack {
            WidgetTheme.shell
                .ignoresSafeArea()

            VStack(spacing: 0) {
                modalHeader

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: OnboardingModalMetrics.onboardingContentSpacing) {
                        if mode == .settings {
                            settingsIntro
                            languageSection
                            motivationSection
                        } else {
                            onboardingHero
                            languageSection
                        }

                        tokenSection
                        databaseSection(
                            title: languageStore.text(mode == .settings ? .tasksDatabaseID : .tasksDatabase),
                            placeholder: languageStore.text(mode == .settings ? .tasksDatabasePrompt : .pasteFullURL),
                            text: $viewModel.tasksDatabaseInput,
                            normalize: viewModel.normalizeTasksDatabaseInput,
                            helpAccessibilityLabel: languageStore.text(.howToGet),
                            helpAction: {
                                activeDatabaseHelpTopic = .tasks
                            }
                        )
                        databaseSection(
                            title: languageStore.text(mode == .settings ? .journalDatabaseID : .journalDatabase),
                            placeholder: languageStore.text(mode == .settings ? .journalDatabasePrompt : .pasteFullURL),
                            text: $viewModel.journalDatabaseInput,
                            normalize: viewModel.normalizeJournalDatabaseInput,
                            helpAccessibilityLabel: languageStore.text(.howToGet),
                            helpAction: {
                                activeDatabaseHelpTopic = .journal
                            }
                        )

                        if let messageKey = viewModel.statusMessageKey {
                            statusBanner(message: languageStore.text(messageKey))
                        } else if let message = viewModel.statusMessage {
                            statusBanner(message: languageStore.text(message))
                        }

                        if mode == .settings {
                            resetSection
                        }

                        primaryButton
                    }
                    .padding(.horizontal, OnboardingModalMetrics.onboardingHorizontalPadding)
                    .padding(.top, OnboardingModalMetrics.onboardingTopPadding)
                    .padding(.bottom, OnboardingModalMetrics.onboardingBottomPadding)
                }
            }
            .background(
                RoundedRectangle(cornerRadius: OnboardingModalMetrics.cardCornerRadius, style: .continuous)
                    .fill(OnboardingModalPalette.modalBackground)
                    .shadow(
                        color: OnboardingModalPalette.cardShadow,
                        radius: 24,
                        x: 0,
                        y: 12
                    )
            )
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .opacity(isAppeared ? 1 : 0)
            .offset(y: isAppeared ? 0 : 10)
            .animation(.timingCurve(0.16, 1, 0.3, 1, duration: 0.32), value: isAppeared)
        }
        .sheet(isPresented: $isShowingTokenHelp) {
            NotionTokenHelpView()
        }
        .sheet(item: $activeDatabaseHelpTopic) { topic in
            switch topic {
            case .tasks:
                TasksDatabaseHelpView()
            case .journal:
                JournalDatabaseHelpView()
            }
        }
        .confirmationDialog(
            languageStore.text(.resetConfiguration),
            isPresented: $showingResetConfirmation,
            titleVisibility: .visible
        ) {
            Button(languageStore.text(.resetConfiguration), role: .destructive) {
                guard !(viewModel.isWorking || isResetActionPending) else { return }
                isResetActionPending = true
                Task {
                    await onResetConfiguration?()
                    await MainActor.run {
                        isResetActionPending = false
                    }
                }
            }
            Button(languageStore.text(.cancel), role: .cancel) {}
        } message: {
            Text(languageStore.text(.resetConfigurationConfirmation))
        }
        .onAppear {
            guard !isAppeared else { return }
            isAppeared = true
        }
    }

    private var modalHeader: some View {
        ZStack {
            if mode == .settings {
                Text(languageStore.text(.settingsTitle))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(OnboardingModalPalette.primaryText)
            }

            HStack {
                if let onBack {
                    Button {
                        onBack()
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(OnboardingModalPalette.secondaryText)
                    }
                    .buttonStyle(.plain)
                    .disabled(mode == .settings && (viewModel.isWorking || isResetActionPending))
                } else {
                    headerBalancePlaceholder
                }

                Spacer()
                if mode == .onboarding {
                    Text(languageStore.text(.initialConfiguration))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(OnboardingModalPalette.primaryText)
                        .frame(maxWidth: .infinity)
                }
                Spacer()
                headerBalancePlaceholder
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(OnboardingModalPalette.border)
                .frame(height: 1)
        }
    }

    private var headerBalancePlaceholder: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(OnboardingModalPalette.placeholderDecoration)
                .frame(width: 4, height: 4)
            Circle()
                .fill(OnboardingModalPalette.placeholderDecoration.opacity(0.7))
                .frame(width: 4, height: 4)
            Circle()
                .fill(OnboardingModalPalette.placeholderDecoration.opacity(0.45))
                .frame(width: 4, height: 4)
        }
        .frame(width: 32, height: 32)
        .accessibilityHidden(true)
    }

    private var onboardingHero: some View {
        HStack(alignment: .top, spacing: OnboardingModalMetrics.onboardingHeroSpacing) {
            Image("ConnectModalHero")
                .resizable()
                .scaledToFit()
                .frame(
                    width: OnboardingModalMetrics.onboardingHeroIllustrationSize,
                    height: OnboardingModalMetrics.onboardingHeroIllustrationSize
                )
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: OnboardingModalMetrics.onboardingHeroTextSpacing) {
                Text(languageStore.text(.connectNotion))
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(OnboardingModalPalette.primaryText)
                Text(languageStore.text(.connectNotionSubtitle))
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(OnboardingModalPalette.secondaryText)
                    .lineSpacing(3)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var settingsIntro: some View {
        ZStack(alignment: .topTrailing) {
            VStack(alignment: .leading, spacing: 8) {
                Text(languageStore.text(.onboardingDescription))
                    .font(.system(size: 14))
                    .foregroundStyle(OnboardingModalPalette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            settingsDecorationCluster
        }
        .padding(.bottom, 4)
    }

    private var languageSection: some View {
        HStack {
            Label("Language", systemImage: "globe")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(OnboardingModalPalette.primaryText)

            Spacer()

            Menu {
                ForEach(AppLanguage.allCases, id: \.self) { language in
                    Button {
                        onLanguageChange?(language)
                    } label: {
                        Text(language.displayName)
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(languageStore.language.displayName)
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(OnboardingModalPalette.secondaryText)
            }
            .menuStyle(.borderlessButton)
            .disabled(viewModel.isWorking || isResetActionPending)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(OnboardingModalPalette.inputBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(OnboardingModalPalette.inputBorder, lineWidth: 1)
        )
        .accessibilityElement(children: .contain)
    }

    /// 激励话术开关行：行皮肤沿用 `languageSection`，开关沿用 `PomodoroSwitch`，默认关闭。
    private var motivationSection: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Label {
                    Text(languageStore.text(.motivationSettingTitle))
                } icon: {
                    Image(systemName: "bolt")
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(OnboardingModalPalette.primaryText)

                Text(languageStore.text(.motivationSettingHint))
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(OnboardingModalPalette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)

            PomodoroSwitch(
                isOn: Binding(
                    get: { motivationViewModel.isEnabled },
                    set: { motivationViewModel.setEnabled($0) }
                )
            )
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(OnboardingModalPalette.inputBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(OnboardingModalPalette.inputBorder, lineWidth: 1)
        )
        .accessibilityElement(children: .contain)
    }

    private var tokenSection: some View {
        VStack(alignment: .leading, spacing: OnboardingModalMetrics.onboardingSectionSpacing) {
            HStack(alignment: .firstTextBaseline) {
                Text(languageStore.text(.notionToken))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(OnboardingModalPalette.primaryText)
                Spacer()
                Button {
                    isShowingTokenHelp = true
                } label: {
                    HStack(spacing: 4) {
                        Text(languageStore.text(.howToGet))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(OnboardingModalPalette.secondaryText)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(languageStore.text(.howToGet))
            }

            inputShell(icon: "lock") {
                SecureField("", text: $viewModel.token, prompt: Text(languageStore.text(.tokenPrompt)).foregroundColor(OnboardingModalPalette.placeholderText))
                    .textFieldStyle(.plain)
                    .disabled(viewModel.isWorking)
                    .accessibilityLabel(languageStore.text(.notionToken))
            }

            HStack(alignment: .center, spacing: 6) {
                Image(systemName: "lock")
                    .font(.system(size: 10, weight: .medium))
                Text(languageStore.text(mode == .settings ? .tokenStoredSettings : .tokenStoredOnboarding))
                    .font(.system(size: 12))
            }
            .foregroundStyle(OnboardingModalPalette.secondaryText)
        }
    }

    private func databaseSection(
        title: String,
        placeholder: String,
        text: Binding<String>,
        normalize: @escaping () -> Void,
        helpAccessibilityLabel: String? = nil,
        helpAction: (() -> Void)? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: OnboardingModalMetrics.onboardingSectionSpacing) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(OnboardingModalPalette.primaryText)
                Spacer()
                Text(languageStore.text(.pasteFullURL))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(OnboardingModalPalette.secondaryText)
            }

            HStack(alignment: .center, spacing: 8) {
                inputShell(icon: "doc.text") {
                    TextField("", text: text, prompt: Text(placeholder).foregroundColor(OnboardingModalPalette.placeholderText))
                        .textFieldStyle(.plain)
                        .disabled(viewModel.isWorking)
                        .accessibilityLabel(title)
                        .onChange(of: text.wrappedValue) {
                            normalize()
                        }
                }
                .frame(maxWidth: .infinity)

                if let helpAction {
                    Button(action: helpAction) {
                        Image(systemName: "questionmark.circle")
                            .font(.system(size: 15, weight: .semibold))
                            .frame(width: 18, height: 18)
                            .foregroundStyle(OnboardingModalPalette.secondaryText)
                    }
                    .buttonStyle(DatabaseHelpButtonStyle())
                    .disabled(viewModel.isWorking)
                    .accessibilityLabel(helpAccessibilityLabel ?? languageStore.text(.howToGet))
                }
            }
        }
    }

    private var settingsDecorationCluster: some View {
        ZStack {
            VStack(spacing: 4) {
                ForEach(0..<3, id: \.self) { _ in
                    HStack(spacing: 4) {
                        ForEach(0..<5, id: \.self) { _ in
                            Circle()
                                .fill(OnboardingModalPalette.decoDot)
                                .frame(width: 3, height: 3)
                        }
                    }
                }
            }
            .offset(x: -8, y: -2)

            Image(systemName: "sparkle")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(OnboardingModalPalette.decoAccent)
                .offset(x: 26, y: 8)

            SettingsCurveShape()
                .stroke(OnboardingModalPalette.decoAccent.opacity(0.45), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                .frame(width: 26, height: 18)
                .offset(x: 18, y: 28)
        }
        .frame(width: 72, height: 54)
        .accessibilityHidden(true)
    }

    private func inputShell<Field: View>(icon: String, @ViewBuilder field: () -> Field) -> some View {
        HStack(spacing: OnboardingModalMetrics.onboardingInputIconSpacing) {
            Image(systemName: icon)
                .font(.system(size: OnboardingModalMetrics.onboardingInputIconSize, weight: .medium))
                .foregroundStyle(OnboardingModalPalette.tertiaryText)
                .frame(width: OnboardingModalMetrics.onboardingInputIconWidth)

            field()
                .font(.system(size: 13))
                .foregroundStyle(OnboardingModalPalette.primaryText)
        }
        .padding(.horizontal, OnboardingModalMetrics.onboardingInputHorizontalPadding)
        .padding(.vertical, OnboardingModalMetrics.onboardingInputVerticalPadding)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(OnboardingModalPalette.inputBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(OnboardingModalPalette.inputBorder, lineWidth: 1)
        )
    }

    private func statusBanner(message: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: viewModel.isErrorState ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                .font(.system(size: 14, weight: .semibold))
            Text(message)
                .font(.system(size: 12))
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(viewModel.isErrorState ? OnboardingModalPalette.errorText : OnboardingModalPalette.successText)
        .padding(.horizontal, OnboardingModalMetrics.onboardingStatusHorizontalPadding)
        .padding(.vertical, OnboardingModalMetrics.onboardingStatusVerticalPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(viewModel.isErrorState ? OnboardingModalPalette.errorBackground : OnboardingModalPalette.successBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(viewModel.isErrorState ? OnboardingModalPalette.errorBorder : OnboardingModalPalette.successBorder, lineWidth: 1)
        )
    }

    private var resetSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(languageStore.text(.resetConfiguration))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(OnboardingModalPalette.errorText)

            Text(languageStore.text(.resetConfigurationDescription))
                .font(.system(size: 12))
                .foregroundStyle(OnboardingModalPalette.secondaryText)
                .fixedSize(horizontal: false, vertical: true)

            Button {
                showingResetConfirmation = true
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 12, weight: .medium))
                    Text(languageStore.text(.resetConfiguration))
                        .font(.system(size: 13, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
                .frame(height: 42)
            }
            .buttonStyle(DestructiveSecondaryButtonStyle())
            .disabled(viewModel.isWorking || isResetActionPending)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(OnboardingModalPalette.errorBackground.opacity(0.72))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(OnboardingModalPalette.errorBorder, lineWidth: 1)
        )
    }

    private var primaryButton: some View {
        Button {
            Task {
                await viewModel.validateAndSave()
            }
        } label: {
            HStack(spacing: OnboardingModalMetrics.onboardingButtonSpacing) {
                if viewModel.isWorking {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.white)
                } else {
                    notionMark
                }

                Text(languageStore.text(mode == .settings ? .saveSettings : .verifyAndContinue))
                    .font(.system(size: 13, weight: .semibold))

                if !viewModel.isWorking {
                    Image(systemName: "arrow.right")
                        .font(.system(size: 12, weight: .medium))
                        .offset(x: isPrimaryButtonHovered ? OnboardingModalMetrics.onboardingButtonHoverOffset : 0)
                }
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(height: OnboardingModalMetrics.onboardingButtonHeight)
        }
        .buttonStyle(OnboardingPrimaryButtonStyle(isHovered: isPrimaryButtonHovered))
        .onHover { isHovering in
            isPrimaryButtonHovered = isHovering
        }
        .disabled(viewModel.isWorking)
    }

    private var notionMark: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                .fill(Color.white)
                .frame(width: 16, height: 16)
            RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                .stroke(Color.black.opacity(0.18), lineWidth: 0.8)
                .frame(width: 16, height: 16)
            Text("N")
                .font(.system(size: 9, weight: .black))
                .foregroundStyle(Color.black)
        }
        .accessibilityHidden(true)
    }
}

private enum OnboardingModalMetrics {
    static let onboardingHorizontalPadding: CGFloat = 16
    static let onboardingTopPadding: CGFloat = 20
    static let onboardingBottomPadding: CGFloat = 20
    static let onboardingContentSpacing: CGFloat = 18
    static let onboardingHeroSpacing: CGFloat = 14
    static let onboardingHeroIllustrationSize: CGFloat = 68
    static let onboardingHeroTextSpacing: CGFloat = 6
    static let onboardingSectionSpacing: CGFloat = 8
    static let onboardingInputHorizontalPadding: CGFloat = 12
    static let onboardingInputVerticalPadding: CGFloat = 10
    static let onboardingInputIconSpacing: CGFloat = 8
    static let onboardingInputIconSize: CGFloat = 13
    static let onboardingInputIconWidth: CGFloat = 14
    static let onboardingStatusHorizontalPadding: CGFloat = 12
    static let onboardingStatusVerticalPadding: CGFloat = 10
    static let onboardingButtonHeight: CGFloat = 44
    static let onboardingButtonSpacing: CGFloat = 8
    static let onboardingButtonHoverOffset: CGFloat = 2
    static let cardCornerRadius: CGFloat = 18
}

private enum OnboardingModalPalette {
    static let modalBackground = WidgetTheme.content
    static let cardShadow = Color.black.opacity(0.055)
    static let inputBackground = Color.white
    static let inputBorder = WidgetTheme.border
    static let border = WidgetTheme.border
    static let primaryText = WidgetTheme.text
    static let secondaryText = WidgetTheme.secondary
    static let tertiaryText = WidgetTheme.secondary
    static let placeholderText = WidgetTheme.secondary.opacity(0.7)
    static let placeholderDecoration = WidgetTheme.control
    static let buttonFill = WidgetTheme.primaryAction
    static let buttonPressed = WidgetTheme.primaryAction.opacity(0.85)
    static let buttonShadow = Color.black.opacity(0.10)
    static let buttonHoverShadow = Color.black.opacity(0.14)
    static let successText = Color(red: 0.298, green: 0.686, blue: 0.314)
    static let successBackground = Color(red: 0.953, green: 0.985, blue: 0.953)
    static let successBorder = Color(red: 0.808, green: 0.925, blue: 0.812)
    static let errorText = Color(red: 0.76, green: 0.208, blue: 0.208)
    static let errorBackground = Color(red: 0.996, green: 0.949, blue: 0.949)
    static let errorBorder = Color(red: 0.945, green: 0.792, blue: 0.792)
    static let decoDot = WidgetTheme.accent.opacity(0.15)
    static let decoAccent = WidgetTheme.accent.opacity(0.5)
}

private struct OnboardingPrimaryButtonStyle: ButtonStyle {
    let isHovered: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(configuration.isPressed ? OnboardingModalPalette.buttonPressed : OnboardingModalPalette.buttonFill)
            )
            .shadow(
                color: isHovered ? OnboardingModalPalette.buttonHoverShadow : OnboardingModalPalette.buttonShadow,
                radius: configuration.isPressed ? 6 : (isHovered ? 16 : 12),
                y: configuration.isPressed ? 4 : (isHovered ? 10 : 8)
            )
            .offset(y: isHovered && !configuration.isPressed ? -1 : 0)
            .scaleEffect(configuration.isPressed ? 0.995 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .animation(.easeOut(duration: 0.16), value: isHovered)
    }
}

private struct DestructiveSecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(foregroundColor(for: configuration))
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(backgroundColor(for: configuration))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(borderColor, lineWidth: 1)
            )
            .opacity(isEnabled ? 1 : 0.72)
            .scaleEffect(configuration.isPressed && isEnabled ? 0.992 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .animation(.easeOut(duration: 0.12), value: isEnabled)
    }

    private func foregroundColor(for configuration: Configuration) -> Color {
        guard isEnabled else {
            return OnboardingModalPalette.errorText.opacity(0.45)
        }
        return configuration.isPressed ? Color.white.opacity(0.95) : OnboardingModalPalette.errorText
    }

    private func backgroundColor(for configuration: Configuration) -> Color {
        guard isEnabled else {
            return OnboardingModalPalette.errorBackground.opacity(0.42)
        }
        return configuration.isPressed ? OnboardingModalPalette.errorText : Color.white.opacity(0.9)
    }

    private var borderColor: Color {
        guard isEnabled else {
            return OnboardingModalPalette.errorBorder.opacity(0.45)
        }
        return OnboardingModalPalette.errorBorder
    }
}

private struct SettingsCurveShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY),
            control: CGPoint(x: rect.midX * 0.9, y: rect.midY)
        )
        return path
    }
}

private struct NotionTokenHelpView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var languageStore: LanguageStore

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(languageStore.text(.notionTokenHelpTitle))
                    .font(.title3.weight(.semibold))
                Spacer()
                Button(languageStore.text(.close)) {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }

            ScrollView(showsIndicators: true) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(languageStore.text(.tokenHelpStep1))
                    Text(languageStore.text(.tokenHelpStep2))
                    Text(languageStore.text(.tokenHelpStep3))
                    Text(languageStore.text(.tokenHelpStep4))
                }
                .font(.callout)
                .foregroundStyle(WidgetTheme.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            }

            Link(languageStore.text(.openNotionIntegrations), destination: URL(string: "https://www.notion.so/my-integrations")!)

            Spacer()
        }
        .padding(24)
        .frame(width: 420, height: 260)
    }
}

private struct TasksDatabaseHelpView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var languageStore: LanguageStore

    var body: some View {
        HelpSheetLayout(titleKey: .tasksDatabaseHelpTitle, onClose: { dismiss() }) {
            Group {
                Text(languageStore.text(.tasksHelpStep1))
                Text(languageStore.text(.tasksHelpStep2))
                Text(languageStore.text(.tasksHelpStep3))
                Text(languageStore.text(.tasksHelpStep4))
                Text(languageStore.text(.tasksHelpStep5))
                Text(languageStore.text(.tasksHelpStep6))
            }
        }
    }
}

private struct JournalDatabaseHelpView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var languageStore: LanguageStore

    var body: some View {
        HelpSheetLayout(titleKey: .journalDatabaseHelpTitle, onClose: { dismiss() }) {
            Group {
                Text(languageStore.text(.journalHelpStep1))
                Text(languageStore.text(.journalHelpStep2))
                Text(languageStore.text(.journalHelpStep3))
                Text(languageStore.text(.journalHelpStep4))
                Text(languageStore.text(.journalHelpStep5))
                Text(languageStore.text(.journalHelpStep6))
                Text(languageStore.text(.journalHelpStep7))
            }
        }
    }
}

private struct HelpSheetLayout<Content: View>: View {
    @EnvironmentObject private var languageStore: LanguageStore
    let titleKey: AppText.Key
    let onClose: () -> Void
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(languageStore.text(titleKey))
                    .font(.title3.weight(.semibold))
                Spacer()
                Button(languageStore.text(.close)) {
                    onClose()
                }
                .keyboardShortcut(.cancelAction)
            }

            ScrollView(showsIndicators: true) {
                VStack(alignment: .leading, spacing: 10) {
                    content
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            }

            Link(languageStore.text(.openNotion), destination: URL(string: "https://www.notion.so")!)
        }
        .padding(24)
        .frame(width: 460)
        .frame(minHeight: 320, idealHeight: 360)
    }
}

private struct DatabaseHelpButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(width: 38, height: 38)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isEnabled ? OnboardingModalPalette.inputBackground : OnboardingModalPalette.inputBackground.opacity(0.72))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(OnboardingModalPalette.inputBorder, lineWidth: 1)
            )
            .opacity(configuration.isPressed ? 0.82 : 1)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

enum FloatingWidgetPalette {
    static let shellBackground = WidgetTheme.shell
    static let tabPillBg = WidgetTheme.control
    static let tabPillBorder = WidgetTheme.border
    static let tabPillShadow = Color.clear
    static let tabText = WidgetTheme.text
    static let activeTabTop = Color.white
    static let activeTabBottom = Color.white
    static let activeTabShadow = Color.black.opacity(0.045)
    static let todoToolbarText = WidgetTheme.secondary
    static let syncBannerBg = WidgetTheme.control
    static let syncBannerText = WidgetTheme.secondary
    static let taskTitle = WidgetTheme.text
    static let taskTitleCompleted = WidgetTheme.secondary
    static let checkboxBorder = Color.primary.opacity(0.32)
    static let checkboxCompleteTop = Color(red: 0.898, green: 0.541, blue: 0.329)
    static let checkboxCompleteBottom = Color(red: 0.722, green: 0.325, blue: 0.157)
    static let metaText = WidgetTheme.secondary
    static let dangerText = WidgetTheme.danger
    static let warningText = WidgetTheme.warning
    static let durationText = WidgetTheme.secondary
    static let durationBg = WidgetTheme.control
    static let retryText = WidgetTheme.accent
    static let dividerColor = Color.primary.opacity(0.08)
    static let journalDate = WidgetTheme.secondary
    static let editorBg = WidgetTheme.content
    static let editorBorder = WidgetTheme.border
    static let editorText = WidgetTheme.text
    static let statusText = WidgetTheme.secondary
    static let actionBtnColor = WidgetTheme.secondary
    static let actionBtnHoverBg = WidgetTheme.hover
    static let actionBtnActiveBg = WidgetTheme.control
    static let moreBtnBg = Color.clear
    static let moreBtnBorder = WidgetTheme.border
    static let scrollbarThumb = Color.black.opacity(0.15)
    static let actionBtnHoverColor = WidgetTheme.text
    static let expandHintBg = Color(red: 0.176, green: 0.176, blue: 0.176).opacity(0.88)
    static let editorInset = WidgetTheme.control
    static let todoDateTitle = WidgetTheme.text
    static let checkBg = Color.clear
}

enum FloatingWidgetMetrics {
    static let shellPadding = EdgeInsets(top: 12, leading: 16, bottom: 16, trailing: 16)
    static let topBarBottomSpacing: CGFloat = 18

    static let todoToolbarBottomSpacing: CGFloat = 18
    static let quickAddRailBottomSpacing: CGFloat = 10
    static let todoDateTitleFontSize: CGFloat = 14
    static let todoDateTitleMinWidth: CGFloat = 60
    static let todoDateNavigationSpacing: CGFloat = 4
    static let jumpToTodayWidth: CGFloat = 44
    static let jumpToTodayLeadingPadding: CGFloat = 2
    static let headerIconButtonSpacing: CGFloat = 12
    static let headerIconButtonSize: CGFloat = 24
    static let headerIconSymbolSize: CGFloat = 16
    static let syncBannerBottomSpacing: CGFloat = 14
    /// 激励话术条与下方日期行之间的间距。
    static let motivationStripBottomSpacing: CGFloat = 10
    /// 条渲染时 tab 行的底距（关闭时仍用 `topBarBottomSpacing` 的 18）。
    static let topBarBottomSpacingWithMotivation: CGFloat = 10

    static let taskRowHorizontalSpacing: CGFloat = 10
    static let taskRowTextStackSpacing: CGFloat = 6
    static let taskRowMetaSpacing: CGFloat = 4
    static let taskRowActionSpacing: CGFloat = 6
    static let taskRowTopPadding: CGFloat = 14
    static let taskRowBottomPadding: CGFloat = 16
    static let todoListContentInsets = EdgeInsets(top: 14, leading: 14, bottom: 36, trailing: 16)

    static let journalDateBottomSpacing: CGFloat = 14
    static let journalEditorFontSize: CGFloat = 13
    static let journalEditorLineSpacing: CGFloat = 6
    static let journalEditorInsets = EdgeInsets(top: 16, leading: 16, bottom: 40, trailing: 18)
    static let journalStatusSpacing: CGFloat = 4
    static let journalStatusTopSpacing: CGFloat = 10

    static let panelCornerRadius: CGFloat = 12
    static let panelBorderLineWidth: CGFloat = 0.5
}

private struct CalendarButtonBounds: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil

    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = nextValue() ?? value
    }
}

struct FloatingWidgetView: View {
    private enum WidgetTab: CaseIterable {
        case todo
        case journal

        var textKey: AppText.Key {
            switch self {
            case .todo:
                return .todoTab
            case .journal:
                return .journalTab
            }
        }
    }

    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var languageStore: LanguageStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(WidgetTheme.cardOpacityKey) private var cardOpacity: Double = WidgetTheme.defaultCardOpacity
    @FocusState private var composerFocused: Bool
    @State private var composerVisible = false
    @State private var manualSyncInProgress = false
    @State private var syncOutcome = 0
    @State private var syncFeedbackID = UUID()
    @State private var detailAnchor: UnitPoint = .center
    @State private var motionWindowSize: CGSize = .zero
    @State private var editCloseTrigger = 0
    @Binding private var showPulse: Bool
    @Binding private var footprintSection: FootprintSection
    @State private var hoveredTaskID: String?
    @State private var shimmerPhase: CGFloat = -0.35
    @State private var headerWhisper: String?
    @State private var headerWhisperTask: Task<Void, Never>?
    @State private var inlineTaskTitle = ""
    @State private var inlineTaskSubmitting = false
    @State private var inlineTaskFailed = false
    @Binding private var lifeTab: LifeOSTab?
    @State private var selectedTab: WidgetTab
    @ObservedObject var todoViewModel: TodoListViewModel
    @ObservedObject var journalViewModel: JournalViewModel
    @ObservedObject var motivationViewModel: MotivationViewModel
    @ObservedObject var habitStore: DailyHabitStore
    @ObservedObject private var newTaskViewModel: NewTaskViewModel
    @State private var taskPendingDeletion: TaskItem?
    /// 月历弹层：当前展开弹层的 tab（nil = 收起）。
    @State private var activeCalendarTab: WidgetTab?
    /// 月历当前展示的月份（当月任意一天）。
    @State private var calendarMonth: Date = Date()
    /// 月历印记：day -> 有任务/有日记（只读缓存，只示有无）。
    @State private var calendarMarks: [Int: CalendarDayMark] = [:]
    let refreshAction: @MainActor () async -> Void
    var bannerMessage: AppMessage?
    var bannerMessageKey: AppText.Key?
    let initialActiveTab: MiniActiveTab
    let onActiveTabChange: ((MiniActiveTab) -> Void)?
    let onCollapse: (() -> Void)?
    let lifeOSModel: LifeOSModel?
    let isPinned: Bool
    let onTogglePin: (() -> Void)?
    let onSettings: (() -> Void)?

    init(
        todoViewModel: TodoListViewModel,
        journalViewModel: JournalViewModel,
        motivationViewModel: MotivationViewModel,
        habitStore: DailyHabitStore,
        refreshAction: @escaping @MainActor () async -> Void,
        bannerMessage: AppMessage?,
        bannerMessageKey: AppText.Key?,
        activeTab: MiniActiveTab = .todo,
        onActiveTabChange: ((MiniActiveTab) -> Void)? = nil,
        onCollapse: (() -> Void)? = nil,
        lifeOSModel: LifeOSModel? = nil,
        lifeTab: Binding<LifeOSTab?> = .constant(nil),
        showPulse: Binding<Bool> = .constant(false),
        footprintSection: Binding<FootprintSection> = .constant(.heatmap),
        isPinned: Bool = false,
        onTogglePin: (() -> Void)? = nil,
        onSettings: (() -> Void)? = nil
    ) {
        self.todoViewModel = todoViewModel
        self.journalViewModel = journalViewModel
        self.motivationViewModel = motivationViewModel
        self.habitStore = habitStore
        _newTaskViewModel = ObservedObject(wrappedValue: todoViewModel.newTaskViewModel)
        self.initialActiveTab = activeTab
        _selectedTab = State(initialValue: FloatingWidgetView.widgetTab(from: activeTab))
        self.refreshAction = refreshAction
        self.bannerMessage = bannerMessage
        self.bannerMessageKey = bannerMessageKey
        self.onActiveTabChange = onActiveTabChange
        self.onCollapse = onCollapse
        self.lifeOSModel = lifeOSModel
        _lifeTab = lifeTab
        _showPulse = showPulse
        _footprintSection = footprintSection
        self.isPinned = isPinned
        self.onTogglePin = onTogglePin
        self.onSettings = onSettings
    }

    private static func widgetTab(from miniTab: MiniActiveTab) -> WidgetTab {
        switch miniTab {
        case .todo:
            return .todo
        case .journal:
            return .journal
        }
    }

    // MARK: - Calendar Popover

    /// 印记加载的代际 key：弹层 tab + 展示月份任一变化时重新加载。
    private var calendarReloadKey: String {
        guard activeCalendarTab != nil else { return "inactive" }
        return "\(activeCalendarTab == .todo ? "todo" : "journal")-\(Int(calendarMonth.timeIntervalSince1970))"
    }

    private func dismissCalendar() {
        withAnimation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.95)) {
            activeCalendarTab = nil
        }
    }

    private func toggleCalendar(for tab: WidgetTab) {
        withAnimation(motion) {
            if activeCalendarTab == tab {
                activeCalendarTab = nil
            } else {
                // 切换弹层时重置为对应 tab 的当前日期所在月。
                calendarMonth = tab == .todo ? todoViewModel.selectedDate : journalViewModel.selectedDate
                calendarMarks = [:]
                activeCalendarTab = tab
            }
        }
    }

    private func pickCalendarDay(_ date: Date) {
        guard let tab = activeCalendarTab else { return }
        dismissCalendar()
        Task {
            if tab == .todo {
                await todoViewModel.load(for: date)
            } else {
                await journalViewModel.switchDate(to: date)
            }
        }
    }

    private func shiftCalendarMonth(by delta: Int) {
        guard let calendar = Calendar(identifier: .gregorian).date(
            byAdding: .month, value: delta, to: calendarMonth
        ) else { return }
        calendarMonth = calendar
    }

    /// 两段式印记加载：
    /// 1. 先读本地缓存即时渲染（打开月历立刻有反馈）；
    /// 2. 再拉远端当月真实数据与缓存结果 OR 合并（Notion 里写的日记/任务也能显示印记），
    ///    并把缓存缺失的条目补进本地（下次离线也有印记）。
    /// 远端刷新只补「缓存中不存在」的条目，已有条目一律不覆盖，避免踩到本地未保存编辑。
    private func reloadCalendarMarks() async {
        guard let tab = activeCalendarTab else { return }

        let calendar = Calendar(identifier: .gregorian)
        guard let monthStart = calendar.date(
            from: calendar.dateComponents([.year, .month], from: calendarMonth)
        ), let days = calendar.range(of: .day, in: .month, for: monthStart)?.count else {
            calendarMarks = [:]
            return
        }

        // 第一段：本地缓存（按模块上下文只查对应数据源）。
        var loaded: [Int: CalendarDayMark] = [:]
        for day in 1...days {
            guard let date = calendar.date(byAdding: .day, value: day - 1, to: monthStart) else { continue }
            switch tab {
            case .todo:
                loaded[day] = CalendarDayMark(hasTasks: await todoViewModel.hasCachedTasks(on: date), hasJournal: false)
            case .journal:
                loaded[day] = CalendarDayMark(hasTasks: false, hasJournal: await journalViewModel.hasCachedJournal(on: date))
            }
        }
        calendarMarks = loaded

        // 第二段：远端刷新（打开月历时拉取真实数据）。
        let remote: [Int: Bool]
        switch tab {
        case .todo:
            remote = await todoViewModel.refreshMonthTaskDays(containing: monthStart)
        case .journal:
            remote = await journalViewModel.refreshMonthContentDays(containing: monthStart)
        }

        // 竞态防护：远端期间用户已翻月/收起/切 tab，丢弃本次结果。
        guard activeCalendarTab == tab,
              calendar.isDate(calendarMonth, equalTo: monthStart, toGranularity: .month) else { return }

        var merged = calendarMarks
        for day in 1...days where remote[day] == true {
            switch tab {
            case .todo:
                merged[day] = CalendarDayMark(hasTasks: true, hasJournal: false)
            case .journal:
                merged[day] = CalendarDayMark(hasTasks: false, hasJournal: true)
            }
        }
        calendarMarks = merged
    }

    private func miniActiveTab(from widgetTab: WidgetTab) -> MiniActiveTab {
        switch widgetTab {
        case .todo:
            return .todo
        case .journal:
            return .journal
        }
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            VStack(spacing: 0) {
                Group {
                    if lifeOSModel != nil { compactHeader }
                    else { topBar }
                }
                    // 条渲染时收紧 tab 行底距；关闭时仍是原来的 18，不影响既有布局。
                    .padding(.bottom, motivationViewModel.isEnabled
                             ? FloatingWidgetMetrics.topBarBottomSpacingWithMotivation
                             : 12)

                if syncOutcome == 2 {
                    Button { performManualSync() } label: {
                        Label("同步失败，点此重试", systemImage: "arrow.clockwise")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(WidgetTheme.danger)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.plain)
                    .disabled(manualSyncInProgress || lifeOSModel?.busy == true)
                    .transition(.opacity)
                }

                if lifeOSModel?.reminderVisible == true && !(showPulse && footprintSection == .weight) {
                    Button {
                        withAnimation(motion) {
                            lifeTab = nil
                            selectedTab = .todo
                            footprintSection = .weight
                            showPulse = true
                        }
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: "scalemass")
                            Text("今日体重待记录")
                            Spacer(minLength: 4)
                            Text("记录").fontWeight(.semibold)
                            Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
                        }
                        .font(.system(size: 11))
                        .foregroundStyle(WidgetTheme.accent)
                        .padding(.horizontal, 10).padding(.vertical, 8)
                        .background(WidgetTheme.accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                    .padding(.bottom, 10)
                    .accessibilityLabel("今日体重尚未记录，前往记录")
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
                }

                // 激励话术条：tab 行下方、日期行上方，随内容列左右内缩；关闭时整条不渲染。
                if motivationViewModel.isEnabled {
                    MotivationStripView(
                        quote: motivationViewModel.quote,
                        placeholderText: languageStore.text(.motivationPlaceholder),
                        editAction: { motivationViewModel.beginEditing() }
                    )
                    .padding(.bottom, FloatingWidgetMetrics.motivationStripBottomSpacing)
                }

                animatedSectionContent

                syncHeartbeatBar
            }
            .padding(FloatingWidgetMetrics.shellPadding)
            .background(Color.clear)

            .overlayPreferenceValue(CalendarButtonBounds.self) { anchor in
                if let calendarTab = activeCalendarTab {
                    calendarOverlay(for: calendarTab, anchor: anchor)
                        .transition(reduceMotion ? .identity : .scale(scale: 0.97, anchor: .top).combined(with: .opacity))
                }
            }

            // 激励话术编辑弹框：与其他弹层一致，只留透明点击层，不加灰色遮罩。
            // 外层 ZStack 是 .topLeading 对齐，必须自己铺满再居中，否则弹框会贴左上角。
            if motivationViewModel.isEnabled && motivationViewModel.isEditorPresented {
                ZStack {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { motivationViewModel.cancelEditing() }

                    MotivationEditorCard(
                        title: languageStore.text(.motivationEditorTitle),
                        placeholder: languageStore.text(.motivationPlaceholder),
                        wordCountText: { count in languageStore.text(.wordCount, count) },
                        cancelLabel: languageStore.text(.cancel),
                        saveLabel: languageStore.text(.save),
                        initialText: motivationViewModel.quote,
                        onSave: { motivationViewModel.save($0) },
                        onCancel: { motivationViewModel.cancelEditing() }
                    )
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .zIndex(20)
            }

            // 任务新建/编辑弹框：提升到窗口级并居中。
            // 原来挂在 todoPanel 的 ZStack 里，高度预算只有内容列剩余高度；
            // 顶部激励条占用后预算低于卡片 376 的固有高度，内容会溢出卡片背景（标题跑到框外）。
            // 窗口级拿到整窗预算，376 放得下；窗口被拖小时由自适应滚动上限兜底。
            if newTaskViewModel.showForm {
                ZStack {
                    Rectangle()
                        .fill(Color.clear)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            newTaskViewModel.dismissForm()
                        }
                    NewTaskFormCard(
                        viewModel: newTaskViewModel,
                        frequentTaskNames: todoViewModel.frequentTaskNames
                    )
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .zIndex(15)
            }

            if todoViewModel.editingTask != nil {
                ZStack {
                    Rectangle()
                        .fill(Color.clear)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            editCloseTrigger += 1
                        }
                    EditTaskFormCard(viewModel: todoViewModel, closeTrigger: editCloseTrigger)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .transition(reduceMotion ? .opacity : .scale(scale: 0.91, anchor: detailAnchor).combined(with: .opacity))
                .zIndex(16)
            }
        }
        .overlay {
            if let started = todoViewModel.completionCelebration, !reduceMotion {
                CompletionFireworks(startedAt: started, milestone: todoViewModel.completionIsMilestone)
                    .id(started)
                    .clipped()
            }
        }
        .overlay(alignment: .bottom) {
            if let message = todoViewModel.allTasksCompletedMessage {
                Label(message, systemImage: "sparkles")
                    .font(.system(size: 12, weight: .medium))
                    .padding(12)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                    .padding(20)
                    .transition(.opacity)
                    .allowsHitTesting(false)
                    .accessibilityAddTraits(.updatesFrequently)
            }
        }
        .coordinateSpace(name: "luma.window")
        .onGeometryChange(for: CGSize.self) { $0.size } action: { motionWindowSize = $0 }
        .animation(motion, value: todoViewModel.editingTask?.id)
        .animation(motion, value: newTaskViewModel.showForm)
        .animation(motion, value: todoViewModel.allTasksCompletedMessage)
        .animation(motion, value: lifeOSModel?.reminderVisible)
        .task(id: calendarReloadKey) {
            await reloadCalendarMarks()
        }
    }

    private func calendarOverlay(for tab: WidgetTab, anchor: Anchor<CGRect>?) -> some View {
        GeometryReader { geometry in
            let inset: CGFloat = 12
            let width = max(1, min(300, geometry.size.width - 2 * inset))
            let button = anchor.map { geometry[$0] } ?? .zero
            let preferredHeight = CalendarPopoverView.preferredHeight(for: calendarMonth)
            let x = max(inset, min(button.midX - width / 2, geometry.size.width - width - inset))
            let y = max(inset, min(button.maxY + 8, geometry.size.height - preferredHeight - inset))
            let height = max(1, min(preferredHeight, geometry.size.height - y - inset))

            ZStack(alignment: .topLeading) {
                Color.clear.contentShape(Rectangle()).onTapGesture { dismissCalendar() }
                CalendarPopoverView(
                    language: languageStore.language,
                    month: calendarMonth,
                    selectedDate: tab == .todo ? todoViewModel.selectedDate : journalViewModel.selectedDate,
                    marks: calendarMarks,
                    context: tab == .todo ? .todo : .journal,
                    textProvider: { languageStore.text($0) },
                    onPickDay: { pickCalendarDay($0) },
                    onChangeMonth: { shiftCalendarMonth(by: $0) },
                    onPickToday: { pickCalendarDay(Date()) }
                )
                .frame(width: width, height: height)
                .offset(x: x, y: y)
            }
        }
    }

    private var animatedSectionContent: some View {
                Group {
                    if let lifeTab, let model = lifeOSModel {
                        LifeOSDetailPanel(model:model, tab:lifeTab)
                            .id(lifeTab)
                            .transition(.opacity)
                    } else if selectedTab == .todo && showPulse {
                        FootprintHubView(
                            days: todoViewModel.heatmapDays,
                            habitStore: habitStore,
                            lifeOSModel: lifeOSModel,
                            section: $footprintSection
                        ) { date in
                            withAnimation(motion) { showPulse = false }
                            Task { await todoViewModel.load(for: date) }
                        }
                        .task {
                            await todoViewModel.refreshHeatmap()
                        }
                        .transition(.opacity)
                    } else if selectedTab == .todo {
                        todoPanel
                    } else {
                        journalPanel
                    }
                }
                .id(lifeTab?.rawValue ?? (showPulse ? "pulse" : (selectedTab == .todo ? "todo" : "journal")))
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(x: 10)))
                .animation(motion, value: lifeTab)
                .animation(motion, value: selectedTab)
    }

    private var compactHeader: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 9) {
                Button {
                    triggerHeaderWhisper()
                } label: {
                    Text(lifeTab?.title ?? (showPulse ? "足迹" : (todoViewModel.isShowingToday ? "今天" : "待办")))
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(WidgetTheme.text)
                        .accessibilityAddTraits(.isHeader)
                        .contentTransition(.opacity)
                }
                .buttonStyle(.plain)

                Spacer()

                let pulseActive = lifeTab == nil && showPulse
                Button {
                    withAnimation(motion) {
                        if pulseActive {
                            showPulse = false
                        } else {
                            lifeTab = nil
                            selectedTab = .todo
                            showPulse = true
                        }
                    }
                    if !pulseActive {
                        Task { await todoViewModel.refreshHeatmap() }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "square.grid.3x3.fill")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text("足迹")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundStyle(pulseActive ? WidgetTheme.accent : WidgetTheme.secondary)
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    .background(
                        Capsule()
                            .fill(pulseActive ? WidgetTheme.accent.opacity(0.14) : WidgetTheme.control)
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("查看近期任务足迹与热点图")

                if lifeTab == nil {
                    Button {
                        showPulse = false
                        withAnimation(motion) { composerVisible = true }
                        composerFocused = true
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(WidgetTheme.accent)
                            .frame(width: 33, height: 33)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .widgetGlassControl()
                    .keyboardShortcut("n")
                    .accessibilityLabel("新建待办")
                    .help("新建待办（⌘N）")
                }
                syncControl

                WidgetOptionsButton(items: optionsItems)
                    .frame(width: 36, height: 36)
                    .widgetGlassControl(interactive: false)
                    .help(lifeOSModel?.reminderVisible == true ? "今日体重尚未记录，可在足迹中记录" : "切换待办、日记和项目")

                if let onTogglePin {
                    Button {
                        onTogglePin()
                    } label: {
                        Image(systemName: isPinned ? "pin.fill" : "pin")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(isPinned ? WidgetTheme.accent : WidgetTheme.secondary)
                            .frame(width: 30, height: 30)
                            .background(
                                Circle()
                                    .fill(isPinned ? WidgetTheme.accent.opacity(0.14) : .clear)
                            )
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isPinned ? "取消置顶" : "窗口置顶")
                    .help(isPinned ? "取消置顶" : "置顶悬浮在其他窗口上方")
                }

                Button {
                    onSettings?()
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(WidgetTheme.secondary)
                        .frame(width: 36, height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("设置")
                .help("设置（⌘,）")
            }
            .frame(minHeight: 37)

            if let headerWhisper {
                Text(headerWhisper)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(WidgetTheme.accent)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .background {
            Color.clear.contentShape(Rectangle()).gesture(WindowDragGesture())
        }
    }

    private func triggerHeaderWhisper() {
        headerWhisperTask?.cancel()
        let hour = Calendar.current.component(.hour, from: Date())
        let isWeekend = Calendar.current.isDateInWeekend(Date())
        let message: String
        if hour < 9 {
            message = "早安，先挑一件小事热热身"
        } else if hour < 12 {
            message = "上午精力正好，专注推进最重要的一件"
        } else if hour < 18 {
            message = isWeekend ? "周末也记得留点空白给生活" : "稳步推进中，记得起身喝口水"
        } else if hour < 23 {
            message = "傍晚的节奏慢下来，收尾今天吧"
        } else {
            message = "夜深了，剩下的交给明天"
        }
        withAnimation(motion) {
            headerWhisper = message
        }
        headerWhisperTask = Task {
            try? await Task.sleep(for: .seconds(2.6))
            guard !Task.isCancelled else { return }
            await MainActor.run {
                withAnimation(motion) {
                    headerWhisper = nil
                }
            }
        }
    }

    private var syncControl: some View {
            Button {
                performManualSync()
            } label: {
                Image(systemName: syncOutcome == 1 ? "checkmark" : syncOutcome == 2 ? "exclamationmark" : "arrow.clockwise")
                    .font(.system(size: 13, weight: .medium))
                    .symbolEffect(.rotate, options: .repeating, isActive: manualSyncInProgress && !reduceMotion)
                    .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                    .foregroundStyle(syncOutcome == 1 ? WidgetTheme.success : syncOutcome == 2 ? WidgetTheme.danger : WidgetTheme.accent)
                    .frame(width: 33, height: 33).contentShape(Circle())
            }
            .buttonStyle(.plain)
            .widgetGlassControl()
            .disabled(manualSyncInProgress || todoViewModel.isLoading || lifeOSModel?.busy == true)
            .accessibilityLabel("同步 Notion")
            .help(syncOutcome == 2 ? "同步失败，点击重试" : syncOutcome == 1 ? "同步成功" : "同步待办、项目和足迹")
            .animation(motion, value: syncOutcome)
    }

    private func performManualSync() {
                guard !manualSyncInProgress else { return }
                manualSyncInProgress = true
                syncOutcome = 0
                let feedbackID = UUID()
                syncFeedbackID = feedbackID
                Task {
                    await refreshAction()
                    manualSyncInProgress = false
                    syncOutcome = todoViewModel.errorMessage == nil && lifeOSModel?.syncError == nil ? 1 : 2
                    if syncOutcome == 1 {
                        try? await Task.sleep(for: .seconds(1.6))
                        if syncFeedbackID == feedbackID { syncOutcome = 0 }
                    }
                }

    }

    private var optionsItems: [WidgetOptionsButton.Item] {
        var items: [WidgetOptionsButton.Item] = [
            .action("待办", symbol: "checklist") { showPulse = false; selectSection(nil) },
            .action("项目", symbol: "folder") { showPulse = false; selectSection(.projects) },
            .separator
        ]
        if lifeTab == nil {
            items += [
                .action("详细新建…") { todoViewModel.openNewTaskForm() },
                .action("在 Notion 打开待办", enabled: todoViewModel.tasksDatabaseURL != nil) {
                    todoViewModel.openTasksDatabaseInNotion()
                },
                .action("同步待办") { Task { await refreshAction() } }
            ]
        } else if let model = lifeOSModel {
            items.append(.action("同步 Notion") { Task { await model.refresh() } })
        }
        items += [
            .separator,
            .action("收起为迷你胶囊") { onCollapse?() },
            .action("隐藏窗口") { NSApp.keyWindow?.orderOut(nil) }
        ]
        return items
    }

    private var motion: Animation? {
        reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.86)
    }

    private func selectSection(_ tab: LifeOSTab?) {
        withAnimation(motion) {
            activeCalendarTab = nil
            selectedTab = .todo
            lifeTab = tab
        }
    }

    private var topBar: some View {
        ZStack {
            HStack(spacing: 0) {
                ForEach(WidgetTab.allCases, id: \.self) { tab in
                    tabButton(tab)
                }
            }
            .padding(3)
            .background(
                Capsule(style: .continuous)
                    .fill(FloatingWidgetPalette.tabPillBg)
            )
            .overlay(
                Capsule(style: .continuous)
                    .stroke(FloatingWidgetPalette.tabPillBorder, lineWidth: 1)
            )
            .shadow(color: FloatingWidgetPalette.tabPillShadow, radius: 6, y: 0)

            HStack {
                Color.clear.frame(width:26,height:26).accessibilityHidden(true)

                Spacer()

                Button {
                    onCollapse?()
                } label: {
                    Image(systemName: "chevron.up")
                        .font(.system(size: 13, weight: .medium))
                }
                .buttonStyle(FloatingWidgetActionButtonStyle())

                Button {
                    NSApp.keyWindow?.orderOut(nil)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .medium))
                }
                .buttonStyle(FloatingWidgetActionButtonStyle())
            }
        }
        .background {
            Color.clear
                .contentShape(Rectangle())
                .gesture(WindowDragGesture())
        }
    }

    private func tabButton(_ tab: WidgetTab) -> some View {
        let isActive = selectedTab == tab && lifeTab == nil
        return Button {
            withAnimation(.easeOut(duration: 0.22)) {
                if activeCalendarTab != nil {
                    activeCalendarTab = nil
                }
                lifeTab = nil
                selectedTab = tab
                onActiveTabChange?(miniActiveTab(from: tab))
            }
        } label: {
            Text(languageStore.text(tab.textKey))
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(FloatingWidgetPalette.tabText)
                .modifier(TrackingModifier(value: -0.13))
                .frame(minWidth: 64)
                .frame(height: 32)
                .contentShape(Rectangle())
                .background(
                    Group {
                        if isActive {
                            RoundedRectangle(cornerRadius: 15, style: .continuous)
                                .fill(LinearGradient(
                                    colors: [FloatingWidgetPalette.activeTabTop, FloatingWidgetPalette.activeTabBottom],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ))
                                .shadow(color: FloatingWidgetPalette.activeTabShadow, radius: 4, y: 2)
                        }
                    }
                )
        }
        .buttonStyle(.plain)
    }

    private var inlineTaskInput: some View {
        VStack(alignment:.leading,spacing:5) {
            HStack(spacing:8) {
                Image(systemName:"plus").font(.system(size:12,weight:.medium)).foregroundStyle(WidgetTheme.accent)
                TextField("",text:$inlineTaskTitle,prompt:Text("添加待办，回车保存").foregroundColor(WidgetTheme.secondary))
                    .textFieldStyle(.plain).font(.system(size:12)).foregroundStyle(WidgetTheme.text)
                    .focused($composerFocused)
                    .onSubmit(submitInlineTask)
                    .onExitCommand { withAnimation(motion) { composerVisible = false } }
                    .accessibilityLabel("待办名称")
                    .disabled(inlineTaskSubmitting)
                if inlineTaskSubmitting { ProgressView().controlSize(.mini) }
                else if !inlineTaskTitle.isEmpty {
                    Button(action:submitInlineTask) { Image(systemName:"arrow.turn.down.left") }
                        .buttonStyle(.plain).foregroundStyle(WidgetTheme.accent).help("添加待办")
                        .disabled(todoViewModel.pendingTask != nil || todoViewModel.isLoading)
                }
            }
            .padding(.horizontal,12).padding(.vertical,11)
            .background(WidgetTheme.control,in:RoundedRectangle(cornerRadius:12))
            .overlay(RoundedRectangle(cornerRadius:12).stroke(WidgetTheme.border,lineWidth:1))
            if inlineTaskFailed {
                Text("添加失败，内容已保留；请检查连接后重试")
                    .font(.system(size:10)).foregroundStyle(FloatingWidgetPalette.dangerText)
            }
        }
    }
    private func submitInlineTask() {
        let title=inlineTaskTitle.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !title.isEmpty, title.count <= 2000, !inlineTaskSubmitting,
              todoViewModel.pendingTask == nil, !todoViewModel.isLoading else { return }
        inlineTaskSubmitting=true; inlineTaskFailed=false
        newTaskViewModel.quickAdd(title:title,priority:nil,date:todoViewModel.selectedDate) { succeeded in
            inlineTaskSubmitting=false
            inlineTaskFailed = !succeeded
            if succeeded && inlineTaskTitle.trimmingCharacters(in:.whitespacesAndNewlines) == title {
                inlineTaskTitle = ""
                withAnimation(motion) { composerVisible = false }
            }
        }
    }

    private var todoPanel: some View {
        ZStack {
            VStack(alignment: .leading, spacing: 0) {
                todoToolbar
                    .padding(.bottom, FloatingWidgetMetrics.todoToolbarBottomSpacing)

                if lifeOSModel != nil && composerVisible {
                    inlineTaskInput
                        .padding(.bottom, 12)
                        .transition(reduceMotion ? .identity : .offset(y: -5).combined(with: .opacity))
                }
                if lifeOSModel == nil && !todoViewModel.frequentTaskNames.isEmpty {
                    FrequentTaskChipRail(
                        label: languageStore.text(.quickAddSection),
                        entries: todoViewModel.frequentTaskNames
                    ) { entry in
                        todoViewModel.quickAddTask(entry)
                    }
                    .padding(.bottom, FloatingWidgetMetrics.quickAddRailBottomSpacing)
                }

                if lifeOSModel == nil {
                    syncBanner.padding(.bottom, FloatingWidgetMetrics.syncBannerBottomSpacing)
                }

                if !todoViewModel.tasks.isEmpty {
                    todayProgressStrip
                        .padding(.bottom, 10)
                }

                DailyHabitRailView(store: habitStore, selectedDate: todoViewModel.selectedDate) {
                    withAnimation(motion) {
                        lifeTab = nil
                        selectedTab = .todo
                        footprintSection = .habits
                        showPulse = true
                    }
                }
                .padding(.bottom, 10)


                Group {
                if todoViewModel.isLoading && todoViewModel.tasks.isEmpty && todoViewModel.pendingTask == nil {
                    ProgressView(languageStore.text(.loadingTasks))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if todoViewModel.tasks.isEmpty && todoViewModel.pendingTask == nil {
                    emptyTasksView
                } else {
                    taskListView
                }

                }
                .id(todoViewModel.selectedDate)
                .transition(reduceMotion ? .opacity : .asymmetric(
                    insertion: .opacity.combined(with: .offset(x: todoViewModel.dateNavigationForward ? 14 : -14)),
                    removal: .opacity.combined(with: .offset(x: todoViewModel.dateNavigationForward ? -14 : 14))))
                .animation(motion, value: todoViewModel.selectedDate)

                if let message = todoViewModel.errorMessage {
                    Text(languageStore.text(message))
                        .font(.system(size: 10, weight: .regular))
                        .foregroundStyle(FloatingWidgetPalette.dangerText)
                        .padding(.top, 8)
                }
            }





            VStack {
                Spacer()
                ToastHostView(toast: todoViewModel.toast)
                    .padding(.bottom, 8)
            }
        }
        .confirmationDialog(
            languageStore.text(.deleteTaskConfirmation),
            isPresented: Binding(
                get: { taskPendingDeletion != nil },
                set: { isPresented in
                    if !isPresented {
                        taskPendingDeletion = nil
                    }
                }
            ),
            titleVisibility: .visible
        ) {
            if let taskPendingDeletion {
                Button(languageStore.text(.deleteTask), role: .destructive) {
                    let taskToDelete = taskPendingDeletion
                    self.taskPendingDeletion = nil
                    Task {
                        await todoViewModel.deleteTask(taskToDelete)
                    }
                }
            }
        } message: {
            Text(languageStore.text(.deleteTaskArchiveMessage))
        }
    }

    /// 统一日期切换组件：左右箭头 + 当前日期 + 回到今天。
    /// 待办与日记各自持有独立日期（互不同步），仅复用同一组件的样式与交互；
    /// 加载中禁用切换按钮，防止连点产生无效的并发请求。
    /// 点击日期标题展开月历弹层（onDateTap），点某天跳转到该日期。
    private func dateNavigationBar<Actions: View>(
        title: String,
        isShowingToday: Bool,
        isLoading: Bool = false,
        isCalendarActive: Bool = false,
        onDateTap: (() -> Void)? = nil,
        onPreviousDay: @escaping @MainActor () async -> Void,
        onNextDay: @escaping @MainActor () async -> Void,
        onJumpToToday: @escaping @MainActor () async -> Void,
        @ViewBuilder actions: () -> Actions
    ) -> some View {
        HStack(spacing: 0) {
            HStack(spacing: FloatingWidgetMetrics.todoDateNavigationSpacing) {
                Button {
                    Task { await onPreviousDay() }
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 13, weight: .medium))
                }
                .buttonStyle(FloatingWidgetNavButtonStyle())
                .cursor(.pointingHand)
                .disabled(isLoading)
                .opacity(isLoading ? 0.4 : 1)

                if let onDateTap {
                    Button {
                        onDateTap()
                    } label: {
                        Text(title)
                            .contentTransition(.numericText())
                            .animation(motion, value: title)
                            .font(.system(size: FloatingWidgetMetrics.todoDateTitleFontSize, weight: .semibold))
                            .foregroundStyle(FloatingWidgetPalette.todoDateTitle)
                            .modifier(TrackingModifier(value: -0.28))
                            .lineLimit(1)
                            .allowsTightening(true)
                            .fixedSize(horizontal: true, vertical: false)
                            .frame(minWidth: FloatingWidgetMetrics.todoDateTitleMinWidth, alignment: .center)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(isCalendarActive
                                          ? FloatingWidgetPalette.todoDateTitle.opacity(0.08)
                                          : .clear)
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .cursor(.pointingHand)
                    .disabled(isLoading)
                    .opacity(isLoading ? 0.4 : 1)
                    .anchorPreference(key: CalendarButtonBounds.self, value: .bounds) { $0 }
                } else {
                    Text(title)
                        .font(.system(size: FloatingWidgetMetrics.todoDateTitleFontSize, weight: .semibold))
                        .foregroundStyle(FloatingWidgetPalette.todoDateTitle)
                        .modifier(TrackingModifier(value: -0.28))
                        .lineLimit(1)
                        .allowsTightening(true)
                        .fixedSize(horizontal: true, vertical: false)
                        .frame(minWidth: FloatingWidgetMetrics.todoDateTitleMinWidth, alignment: .center)
                }

                Button {
                    Task { await onNextDay() }
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .medium))
                }
                .buttonStyle(FloatingWidgetNavButtonStyle())
                .cursor(.pointingHand)
                .disabled(isLoading)
                .opacity(isLoading ? 0.4 : 1)
            }

            if !isShowingToday {
                Button(languageStore.text(.backToToday)) {
                    Task { await onJumpToToday() }
                }
                .buttonStyle(.plain)
                .cursor(.pointingHand)
                .font(.system(size: 10, weight: .regular))
                .foregroundStyle(FloatingWidgetPalette.metaText)
                .padding(.leading, FloatingWidgetMetrics.jumpToTodayLeadingPadding)
                .frame(width: FloatingWidgetMetrics.jumpToTodayWidth, alignment: .trailing)
                .disabled(isLoading)
            } else {
                Spacer(minLength: 0)
                    .frame(width: FloatingWidgetMetrics.jumpToTodayWidth)
            }

            Spacer()

            actions()
        }
        // 日期导航栏整体兜底为箭头：按钮之间的空隙、Spacer 区域不再呈 I-beam；
        // 各按钮已单独覆盖为手型（内层后触发/后恢复，层级正确）。
        .cursor(.arrow)
    }

    private var todoToolbar: some View {
        dateNavigationBar(
            title: todoTitle,
            isShowingToday: todoViewModel.isShowingToday,
            isCalendarActive: activeCalendarTab == .todo,
            onDateTap: { toggleCalendar(for: .todo) },
            onPreviousDay: { await todoViewModel.showPreviousDay() },
            onNextDay: { await todoViewModel.showNextDay() },
            onJumpToToday: { await todoViewModel.jumpToToday() }
        ) {
            if lifeOSModel == nil {
                HStack(spacing: FloatingWidgetMetrics.headerIconButtonSpacing) {
                    Button {
                        todoViewModel.openNewTaskForm()
                    } label: {
                        headerActionIcon(systemName: "plus")
                    }
                    .buttonStyle(FloatingWidgetIconButtonStyle())

                    Button {
                        Task { await refreshAction() }
                    } label: {
                        headerActionIcon(systemName: "arrow.triangle.2.circlepath")
                    }
                    .buttonStyle(FloatingWidgetIconButtonStyle())

                    if todoViewModel.tasksDatabaseURL != nil {
                        Button {
                            todoViewModel.openTasksDatabaseInNotion()
                        } label: {
                            headerActionIcon(systemName: "arrow.up.forward.square")
                        }
                        .buttonStyle(FloatingWidgetIconButtonStyle())
                    }
                }
            } else if !todoViewModel.tasks.isEmpty {
                let incomplete = todoViewModel.tasks.filter { !$0.isDone }.count
                Text(incomplete == 0 ? "全部完成" : "\(incomplete) 项未完成")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(WidgetTheme.secondary)
                    .monospacedDigit()
            }
        }
    }

    private var todayProgressStrip: some View {
        let total = todoViewModel.tasks.count
        let done = todoViewModel.tasks.filter(\.isDone).count
        let ratio = total > 0 ? Double(done) / Double(total) : 0
        let percent = Int((ratio * 100).rounded())

        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(todoViewModel.isShowingToday ? "今日进度" : "当日进度")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(WidgetTheme.secondary)
                Spacer()
                Text("\(done)/\(total) · \(percent)%")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(done == total && total > 0 ? WidgetTheme.accent : WidgetTheme.text.opacity(0.85))
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(colorScheme == .dark ? Color.white.opacity(0.16) : Color.black.opacity(0.12))
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [WidgetTheme.accent.opacity(0.85), WidgetTheme.accent],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: max(ratio > 0 ? 6 : 0, geo.size.width * ratio))
                        .overlay {
                            if done == total && total > 0 && !reduceMotion {
                                LinearGradient(
                                    colors: [.clear, Color.white.opacity(0.45), .clear],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                                .frame(width: 44)
                                .offset(x: geo.size.width * shimmerPhase)
                                .clipShape(Capsule())
                            }
                        }
                        .shadow(color: WidgetTheme.accent.opacity(ratio > 0 ? 0.20 : 0), radius: 4, y: 0)
                        .animation(motion, value: ratio)
                }
            }
            .frame(height: 5)
            .onChange(of: done == total && total > 0) { _, completed in
                if completed && !reduceMotion {
                    shimmerPhase = -0.35
                    withAnimation(.easeInOut(duration: 1.15)) {
                        shimmerPhase = 0.65
                    }
                }
            }
        }
        .padding(.horizontal, 2)
        .padding(.vertical, 6)
    }

    private var syncHeartbeatBar: some View {
        let pendingCount = todoViewModel.tasks.filter { $0.syncStatus != .synced }.count
        let syncDate = todoViewModel.lastSyncedAt ?? lifeOSModel?.lastSync
        let isLifeOSContext = lifeTab != nil || (showPulse && footprintSection == .weight)
        return HStack(spacing: 6) {
            if isLifeOSContext, let lifeOS = lifeOSModel, let error = lifeOS.syncError {
                Button { Task { await lifeOS.refresh() } } label: {
                    Label(lifeOS.busy ? "正在重试…" : "连接异常 · 点击重试", systemImage: "exclamationmark.circle")
                        .font(.system(size: 10, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(WidgetTheme.warning)
                .help(error)
                .disabled(lifeOS.busy)
            } else if isLifeOSContext, let lifeOS = lifeOSModel, lifeOS.busy {
                Circle()
                    .fill(WidgetTheme.accent)
                    .frame(width: 5, height: 5)
                Text("正在同步…")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(WidgetTheme.secondary.opacity(0.85))
            } else if isLifeOSContext, let lifeOS = lifeOSModel, !lifeOS.connected, lifeOS.lastSync == nil {
                Circle()
                    .fill(WidgetTheme.secondary.opacity(0.5))
                    .frame(width: 5, height: 5)
                Text("请在设置中连接 Notion")
                    .font(.system(size: 10, weight: .regular))
                    .foregroundStyle(WidgetTheme.secondary.opacity(0.75))
            } else {
                Circle()
                    .fill(pendingCount > 0 ? WidgetTheme.accent : WidgetTheme.accent.opacity(0.65))
                    .frame(width: 5, height: 5)
                if pendingCount > 0 {
                    Text("后台同步中 · \(pendingCount) 项待落盘")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(WidgetTheme.secondary.opacity(0.85))
                } else if let syncDate {
                    Text("已同步 · \(syncDate, format: .dateTime.hour().minute())")
                        .font(.system(size: 10, weight: .regular))
                        .monospacedDigit()
                        .foregroundStyle(WidgetTheme.secondary.opacity(0.75))
                } else {
                    Text("Notion 实时同步就绪")
                        .font(.system(size: 10, weight: .regular))
                        .foregroundStyle(WidgetTheme.secondary.opacity(0.7))
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 6)
        .frame(height: 20)
    }

    private var syncBanner: some View {
        Group {
            if let banner = localizedBannerMessage {
                HStack(spacing: 6) {
                    Image(systemName: "clock.arrow.2.circlepath")
                        .font(.system(size: 12, weight: .medium))
                        .opacity(0.7)
                    Text(banner)
                        .font(.system(size: 10, weight: .regular))
                }
                .foregroundStyle(FloatingWidgetPalette.syncBannerText)
                .frame(maxWidth: .infinity)
                .frame(height: 32)
                .background(
                    Capsule(style: .continuous)
                        .fill(FloatingWidgetPalette.syncBannerBg)
                )
            }
        }
    }

    private var taskListView: some View {
        ScrollView(.vertical, showsIndicators: false) {
            LazyVStack(spacing: 7) {
                if let pending = todoViewModel.pendingTask {
                    PendingTodoRowView(item: pending, showFailure: todoViewModel.showFailureHighlight)
                        .padding(.top, FloatingWidgetMetrics.taskRowTopPadding)
                        .padding(.bottom, FloatingWidgetMetrics.taskRowBottomPadding)
                    Rectangle()
                        .fill(FloatingWidgetPalette.dividerColor)
                        .frame(height: 1)
                }

                ForEach(todoViewModel.tasks) { task in
                    taskRowView(task)

                }
            }
            .padding(.bottom, 4)
            .animation(motion, value: todoViewModel.tasks.map(\.id))
        }
    }

    private func taskRowView(_ task: TaskItem) -> some View {
        HStack(alignment: .center, spacing: 0) {
            HStack(alignment: .center, spacing: FloatingWidgetMetrics.taskRowHorizontalSpacing) {
                Button { Task { await todoViewModel.toggleTask(task) } } label: {
                    CompletionCheckmark(isDone: task.isDone)
                        .frame(width:32,height:32)
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .disabled(todoViewModel.completingTaskIDs.contains(task.id))
                    .accessibilityLabel(task.isDone ? "标记未完成" : "完成任务")
                    .accessibilityValue(task.isDone ? "已完成" : "未完成")

                VStack(alignment: .leading, spacing: FloatingWidgetMetrics.taskRowTextStackSpacing) {
                    Text(task.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(task.isDone ? FloatingWidgetPalette.taskTitleCompleted : FloatingWidgetPalette.taskTitle)
                        .strikethrough(task.isDone)
                        .modifier(TrackingModifier(value: -0.24))
                        .lineLimit(2)
                        .truncationMode(.tail)

                    if todoViewModel.overdueDays(for: task) > 0 {
                        OverdueTaskBadge(days: todoViewModel.overdueDays(for: task))
                    }

                    HStack(spacing: FloatingWidgetMetrics.taskRowMetaSpacing) {
                        if let estimatedMinutes = task.estimatedMinutes {
                            Text(languageStore.text(.minutesValue, estimatedMinutes))
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(FloatingWidgetPalette.durationText)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(
                                    Capsule()
                                        .fill(FloatingWidgetPalette.durationBg)
                                )
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                                .layoutPriority(1)
                        }

                        let choiceOption = todoViewModel.choiceField.flatMap { field in
                            task.priority.flatMap { priority in field.options.first { $0.name == priority } }
                        }

                        if task.estimatedMinutes != nil, choiceOption != nil {
                            Text("·")
                                .font(.system(size: 10, weight: .regular))
                                .foregroundStyle(FloatingWidgetPalette.metaText)
                        }

                        if let priority = task.priority, let choiceOption {
                            let tint = WidgetTheme.priorityBadgeText(priority, dark: colorScheme == .dark) ?? TaskChoicePalette.dot(for: choiceOption)
                            Text(priority)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(tint)
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(
                                    Capsule().fill(tint.opacity(colorScheme == .dark ? 0.22 : 0.11))
                                )
                                .overlay {
                                    Capsule().strokeBorder(tint.opacity(colorScheme == .dark ? 0.48 : 0.22), lineWidth: 0.75)
                                }
                                .help(priority)
                        }

                        if task.syncStatus != .synced {
                            Text(syncText(for: task.syncStatus))
                                .font(.system(size: 10, weight: .regular))
                                .foregroundStyle(syncColor(for: task.syncStatus))
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture(coordinateSpace: .named("luma.window")) { location in
                    detailAnchor = UnitPoint(x: min(1, max(0, location.x / max(1, motionWindowSize.width))),
                                             y: min(1, max(0, location.y / max(1, motionWindowSize.height))))
                    todoViewModel.beginEditing(task)
                }

                Spacer()
            }
            .padding(.trailing, FloatingWidgetMetrics.taskRowHorizontalSpacing)
            .contentShape(Rectangle())
            .layoutPriority(1)


            HStack(spacing: FloatingWidgetMetrics.taskRowActionSpacing) {
                if todoViewModel.deletingTaskID == task.id {
                    ProgressView()
                        .controlSize(.small)
                }

                if task.syncStatus == .failed {
                    Button(languageStore.text(.retry)) {
                        Task { await todoViewModel.retry(task) }
                    }
                    .font(.system(size: 10, weight: .regular))
                    .foregroundStyle(FloatingWidgetPalette.retryText)
                    .buttonStyle(.plain)
                }



                Menu {
                    taskActionMenu(for: task)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(FloatingWidgetPalette.todoToolbarText)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .frame(width: 24, height: 24)
                .opacity(hoveredTaskID == task.id ? 1.0 : 0.16)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hoveredTaskID)
            }
            .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background {
            let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
            let tint = task.isDone ? nil : WidgetTheme.priority(task.priority)
            let clamped = min(max(cardOpacity, 0.05), 0.95)
            let alpha = task.isDone ? clamped * 0.58 : clamped
            let base = colorScheme == .dark
                ? Color(red: 0.09, green: 0.08, blue: 0.08).opacity(alpha)
                : Color.white.opacity(alpha)
            shape.fill(base)
                .overlay { shape.fill(tint?.opacity(0.08) ?? .clear) }
                .overlay { shape.fill(WidgetTheme.accent.opacity(todoViewModel.newlyCreatedTaskID == task.id ? 0.10 : 0)) }
        }
        .scaleEffect(task.isDone && !reduceMotion ? 0.992 : 1.0)
        .onHover { hovering in
            hoveredTaskID = hovering ? task.id : (hoveredTaskID == task.id ? nil : hoveredTaskID)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 13).strokeBorder(WidgetTheme.accent.opacity(todoViewModel.newlyCreatedTaskID == task.id ? 0.65 : 0), lineWidth: 1.5)
                .allowsHitTesting(false)
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.8), value: todoViewModel.newlyCreatedTaskID == task.id)
        .animation(motion, value: task.isDone)
        .transition(reduceMotion ? .opacity : .scale(scale: 0.97, anchor: .top).combined(with: .offset(y: 6)).combined(with: .opacity))
        .contextMenu {
            taskActionMenu(for: task)
        }
    }

    private func taskCheckbox(isDone: Bool) -> some View {
        ZStack {
            if isDone {
                Circle()
                    .fill(LinearGradient(
                        colors: [FloatingWidgetPalette.checkboxCompleteTop, FloatingWidgetPalette.checkboxCompleteBottom],
                        startPoint: .top,
                        endPoint: .bottom
                    ))
                    .frame(width: 16, height: 16)

                Image(systemName: "checkmark")
                    .font(.system(size: 7, weight: .bold))
                    .foregroundStyle(.white)
            } else {
                Circle()
                    .stroke(FloatingWidgetPalette.checkboxBorder, lineWidth: 1.5)
                    .background(Circle().fill(FloatingWidgetPalette.checkBg))
                    .frame(width: 16, height: 16)
            }
        }
    }

    @ViewBuilder
    private func taskActionMenu(for task: TaskItem) -> some View {
        Button(languageStore.text(.editTask)) {
            detailAnchor = .center
            todoViewModel.beginEditing(task)
        }

        Button(languageStore.text(.deleteTask), role: .destructive) {
            taskPendingDeletion = task
        }
    }

    private var journalPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            dateNavigationBar(
                title: journalTitle,
                isShowingToday: journalViewModel.isShowingToday,
                isLoading: journalViewModel.isLoading,
                isCalendarActive: activeCalendarTab == .journal,
                onDateTap: { toggleCalendar(for: .journal) },
                onPreviousDay: { await journalViewModel.showPreviousDay() },
                onNextDay: { await journalViewModel.showNextDay() },
                onJumpToToday: { await journalViewModel.jumpToToday() }
            ) {
                HStack(spacing: FloatingWidgetMetrics.headerIconButtonSpacing) {
                    Button {
                        Task { await journalViewModel.reloadFromNotion() }
                    } label: {
                        headerActionIcon(systemName: "arrow.triangle.2.circlepath")
                    }
                    .buttonStyle(FloatingWidgetIconButtonStyle())
                    .disabled(journalViewModel.isLoading)

                    if let url = journalViewModel.entry?.url {
                        Button {
                            journalViewModel.openInNotion(url)
                        } label: {
                            headerActionIcon(systemName: "arrow.up.forward.square")
                        }
                        .buttonStyle(FloatingWidgetIconButtonStyle())
                        .disabled(journalViewModel.isLoading)
                    }
                }
            }
            .padding(.bottom, FloatingWidgetMetrics.journalDateBottomSpacing)

            if journalViewModel.isLoading {
                ProgressView(languageStore.text(.loadingJournal))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                JournalTextEditor(
                    text: $journalViewModel.editorText,
                    fontSize: FloatingWidgetMetrics.journalEditorFontSize,
                    lineSpacing: FloatingWidgetMetrics.journalEditorLineSpacing,
                    contentInsets: FloatingWidgetMetrics.journalEditorInsets,
                    textColor: NSColor(FloatingWidgetPalette.editorText),
                    isSelectable: activeCalendarTab != .journal
                )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(
                        RoundedRectangle(cornerRadius: FloatingWidgetMetrics.panelCornerRadius, style: .continuous)
                            .fill(FloatingWidgetPalette.editorBg)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: FloatingWidgetMetrics.panelCornerRadius, style: .continuous)
                            .stroke(FloatingWidgetPalette.editorBorder, lineWidth: FloatingWidgetMetrics.panelBorderLineWidth)
                    )
                    .onChange(of: journalViewModel.editorText) { _, newValue in
                        journalViewModel.scheduleAutosave(text: newValue)
                    }

                if journalViewModel.conflict != nil {
                    journalConflictBanner
                        .padding(.top, FloatingWidgetMetrics.journalStatusTopSpacing)
                }
            }

            HStack(spacing: FloatingWidgetMetrics.journalStatusSpacing) {
                Image(systemName: "clock.arrow.2.circlepath")
                    .font(.system(size: 12, weight: .medium))
                    .opacity(0.7)
                Text(journalStatusText)
                    .font(.system(size: 11, weight: .semibold))
                    .modifier(TrackingModifier(value: -0.11))
                    .foregroundStyle(
                        journalViewModel.errorMessage == nil
                            ? FloatingWidgetPalette.statusText
                            : FloatingWidgetPalette.dangerText
                    )

                Spacer()

                if journalViewModel.needsSaveRetry {
                    Button(languageStore.text(.retry)) {
                        Task { await journalViewModel.forceSave() }
                    }
                    .font(.system(size: 10, weight: .regular))
                    .foregroundStyle(FloatingWidgetPalette.dangerText)
                    .buttonStyle(.plain)
                }
            }
            .padding(.top, FloatingWidgetMetrics.journalStatusTopSpacing)
        }
    }

    private var journalConflictBanner: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 12, weight: .medium))
                Text(languageStore.text(.journalConflictNotice))
                    .font(.system(size: 11, weight: .semibold))
                    .modifier(TrackingModifier(value: -0.11))
            }
            .foregroundStyle(FloatingWidgetPalette.warningText)

            HStack(spacing: 14) {
                Button(languageStore.text(.journalConflictKeepLocal)) {
                    journalViewModel.resolveConflictKeepingLocal()
                }
                Button(languageStore.text(.journalConflictUseCloud)) {
                    journalViewModel.resolveConflictUsingCloud()
                }
                Button(languageStore.text(.journalConflictMerge)) {
                    journalViewModel.resolveConflictByMerging()
                }
            }
            .font(.system(size: 10, weight: .regular))
            .buttonStyle(.plain)
            .foregroundStyle(FloatingWidgetPalette.actionBtnColor)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: FloatingWidgetMetrics.panelCornerRadius, style: .continuous)
                .fill(FloatingWidgetPalette.editorBg)
        )
        .overlay(
            RoundedRectangle(cornerRadius: FloatingWidgetMetrics.panelCornerRadius, style: .continuous)
                .stroke(FloatingWidgetPalette.warningText.opacity(0.45), lineWidth: FloatingWidgetMetrics.panelBorderLineWidth)
        )
    }

    private var emptyTasksView: some View {
        VStack(spacing: 12) {
            Image(systemName: "checkmark.circle")
                .font(.system(size: 22, weight: .light))
                .foregroundStyle(FloatingWidgetPalette.metaText)

            Text(emptyTasksTitle)
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(FloatingWidgetPalette.metaText)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var todoTitle: String {
        TodoDateDisplayFormatter.title(
            for: todoViewModel.selectedDate,
            language: languageStore.language
        )
    }

    /// 日记 tab 的日期标题：待办与日记日期各自独立，互不同步。
    private var journalTitle: String {
        TodoDateDisplayFormatter.title(
            for: journalViewModel.selectedDate,
            language: languageStore.language
        )
    }

    private var localizedBannerMessage: String? {
        if let bannerMessageKey {
            return languageStore.text(bannerMessageKey)
        }
        return bannerMessage.map { languageStore.text($0) }
    }

    private var emptyTasksTitle: String {
        TodoDateDisplayFormatter.emptyStateTitle(
            for: todoViewModel.selectedDate,
            language: languageStore.language
        )
    }

    private var journalStatusText: String {
        if let errorMessage = journalViewModel.errorMessage {
            return languageStore.text(errorMessage)
        }
        return languageStore.text(journalViewModel.statusMessage ?? .journalAutosaveHint)
    }

    private func syncText(for status: SyncStatus) -> String {
        switch status {
        case .synced:
            languageStore.text(.syncSynced)
        case .syncing:
            languageStore.text(.syncSyncing)
        case .failed:
            languageStore.text(.syncFailed)
        case .localPending:
            languageStore.text(.syncPending)
        }
    }

    private func syncColor(for status: SyncStatus) -> Color {
        switch status {
        case .synced:
            FloatingWidgetPalette.metaText
        case .syncing, .localPending:
            FloatingWidgetPalette.warningText
        case .failed:
            FloatingWidgetPalette.dangerText
        }
    }

    private func headerActionIcon(systemName: String) -> some View {
        Image(systemName: headerActionSystemName(for: systemName))
            .font(.system(size: FloatingWidgetMetrics.headerIconSymbolSize, weight: .regular))
            .foregroundStyle(FloatingWidgetPalette.todoDateTitle)
            .frame(
                width: FloatingWidgetMetrics.headerIconSymbolSize,
                height: FloatingWidgetMetrics.headerIconSymbolSize
            )
            .accessibilityHidden(true)
    }

    private func headerActionSystemName(for systemName: String) -> String {
        switch systemName {
        case "arrow.triangle.2.circlepath":
            return "arrow.clockwise"
        default:
            return systemName
        }
    }
}

struct FloatingWidgetActionButtonStyle: ButtonStyle {
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isHovered ? FloatingWidgetPalette.actionBtnHoverColor : FloatingWidgetPalette.actionBtnColor)
            .frame(width: 26, height: 26)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(configuration.isPressed
                        ? FloatingWidgetPalette.actionBtnActiveBg
                        : (isHovered ? FloatingWidgetPalette.actionBtnHoverBg : Color.clear))
            )
            .scaleEffect(configuration.isPressed ? 0.96 : 1.0)
            .animation(.easeOut(duration: 0.18), value: isHovered)
            .animation(.easeOut(duration: 0.18), value: configuration.isPressed)
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .onHover { hovering in
                isHovered = hovering
            }
    }
}

private struct FloatingWidgetNavButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(FloatingWidgetPalette.todoDateTitle)
            .frame(width: 22, height: 22)
            .background(
                Circle()
                    .fill(configuration.isPressed
                        ? FloatingWidgetPalette.actionBtnHoverBg
                        : Color.clear)
            )
            .contentShape(Circle())
    }
}

private struct FloatingWidgetIconButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(FloatingWidgetPalette.todoDateTitle)
            .frame(
                width: FloatingWidgetMetrics.headerIconButtonSize,
                height: FloatingWidgetMetrics.headerIconButtonSize
            )
            .background(
                Circle()
                    .fill(configuration.isPressed
                        ? FloatingWidgetPalette.actionBtnHoverBg
                        : Color.clear)
            )
            .contentShape(Circle())
    }
}

private struct JournalTextEditor: NSViewRepresentable {
    @Binding var text: String
    let fontSize: CGFloat
    let lineSpacing: CGFloat
    let contentInsets: EdgeInsets
    let textColor: NSColor
    /// 是否可选中。月历弹层打开时设为 false：NSTextView 的 I-beam 光标会
    /// 覆盖整个浮窗（包括叠在上方的 SwiftUI 弹层），只有关掉可选性才能根治。
    let isSelectable: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> OverflowAwareTextScrollView {
        let scrollView = OverflowAwareTextScrollView()
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasHorizontalScroller = false
        scrollView.hasVerticalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.verticalScrollElasticity = .allowed
        scrollView.horizontalScrollElasticity = .none

        let textView = NSTextView()
        textView.delegate = context.coordinator
        textView.drawsBackground = false
        textView.isRichText = false
        textView.isEditable = true
        textView.isSelectable = isSelectable
        textView.allowsUndo = true
        textView.importsGraphics = false
        textView.textContainerInset = NSSize(width: contentInsets.leading, height: contentInsets.top)
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.heightTracksTextView = false
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]

        scrollView.documentView = textView
        context.coordinator.textView = textView
        context.coordinator.scrollView = scrollView
        context.coordinator.apply(configuration: self)
        scrollView.updateScrollerVisibility()
        return scrollView
    }

    func updateNSView(_ scrollView: OverflowAwareTextScrollView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.scrollView = scrollView
        if let textView = scrollView.documentView as? NSTextView {
            context.coordinator.textView = textView
            // 弹层开合时同步可选性：关闭 I-beam 光标泄漏（弹层打开）→ 恢复编辑（弹层关闭）。
            if textView.isSelectable != isSelectable {
                textView.isSelectable = isSelectable
            }
            if textView.string != text {
                textView.string = text
            }
        }
        context.coordinator.apply(configuration: self)
        scrollView.updateScrollerVisibility()
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: JournalTextEditor
        weak var textView: NSTextView?
        weak var scrollView: OverflowAwareTextScrollView?

        init(_ parent: JournalTextEditor) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            parent.text = textView.string
            scrollView?.updateScrollerVisibility()
        }

        func apply(configuration: JournalTextEditor) {
            guard let textView else { return }
            textView.font = .systemFont(ofSize: configuration.fontSize)
            textView.textColor = configuration.textColor
            textView.typingAttributes = attributes(for: configuration)
            textView.textStorage?.setAttributes(
                attributes(for: configuration),
                range: NSRange(location: 0, length: textView.string.utf16.count)
            )
            textView.textContainerInset = NSSize(
                width: configuration.contentInsets.leading,
                height: configuration.contentInsets.top
            )
        }

        private func attributes(for configuration: JournalTextEditor) -> [NSAttributedString.Key: Any] {
            let paragraphStyle = NSMutableParagraphStyle()
            paragraphStyle.lineSpacing = configuration.lineSpacing
            return [
                .font: NSFont.systemFont(ofSize: configuration.fontSize),
                .foregroundColor: configuration.textColor,
                .paragraphStyle: paragraphStyle
            ]
        }
    }
}

private final class OverflowAwareTextScrollView: NSScrollView {
    override func layout() {
        super.layout()
        updateScrollerVisibility()
    }

    func updateScrollerVisibility() {
        guard let textView = documentView as? NSTextView else {
            hasVerticalScroller = false
            return
        }

        textView.layoutManager?.ensureLayout(for: textView.textContainer!)
        let contentHeight = textView.textContainerInset.height * 2
            + textView.layoutManager!.usedRect(for: textView.textContainer!).height
        let contentOverflows = contentHeight > contentView.bounds.height + 0.5
        hasVerticalScroller = contentOverflows
    }
}

private struct TrackingModifier: ViewModifier {
    let value: CGFloat

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(macOS 13.0, *) {
            content.tracking(value)
        } else {
            content
        }
    }
}

struct EditTaskFormCard: View {
    @ObservedObject var viewModel: TodoListViewModel
    var closeTrigger: Int = 0
    @EnvironmentObject private var languageStore: LanguageStore
    @FocusState private var isTitleFocused: Bool
    @FocusState private var isTypeSearchFocused: Bool
    @StateObject private var richEditor = RichMarkdownBridge()
    @State private var typeSearchText = ""
    @State private var isTypeOptionsPresented = false
    @State private var scrollTrigger = 0
    @State private var escMonitor: Any?
    /// 卡片实际拿到的高度（被 min/max 夹过）。滚动上限以它为基准，
    /// 窗口被拖小、或上方新增占位行时内容不会溢出卡片背景。

    private var selectedTypeOption: NotionSelectOption? {
        viewModel.choiceField?.options.first { $0.name == viewModel.editingPriority }
    }

    private var filteredTypeOptions: [NotionSelectOption] {
        let query = typeSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return viewModel.choiceField?.options ?? [] }
        return (viewModel.choiceField?.options ?? []).filter {
            $0.name.localizedCaseInsensitiveContains(query)
        }
    }

    private var typeOptionsListHeight: CGFloat {
        min(CGFloat(filteredTypeOptions.count) * 30, 180)
    }

    private let headerHeight: CGFloat = 40

    private func scrollableContentHeightLimit(for cardHeight: CGFloat) -> CGFloat {
        min(
            560 - headerHeight,
            max(0, cardHeight - headerHeight)
        )
    }

    var body: some View {
        AdaptiveWidgetCard(maxWidth: 440, maxHeight: 560) { availableSize in

        VStack(spacing: 0) {
            editTaskHeader

            SlimFormScrollView(
                usesContentHeight: true,
                contentHeightLimit: scrollableContentHeightLimit(for: availableSize.height),
                scrollToBottomTrigger: scrollTrigger
            ) {
                editTaskScrollableContent
            }.frame(height: scrollableContentHeightLimit(for: availableSize.height))
        }
        .frame(maxWidth: .infinity)
        .frame(maxHeight: 560)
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
        .onAppear {
            typeSearchText = viewModel.editingPriority ?? ""
            if escMonitor == nil {
                escMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                    if event.keyCode == 53 {
                        requestCloseEditing()
                        return nil
                    }
                    return event
                }
            }
        }
        .onDisappear {
            if let escMonitor {
                NSEvent.removeMonitor(escMonitor)
                self.escMonitor = nil
            }
        }
        .onChange(of: viewModel.editingPriority) { _, newSelection in
            if !isTypeOptionsPresented {
                typeSearchText = newSelection ?? ""
            }
            viewModel.scheduleAutoSave(immediate: true)
        }
        .onChange(of: viewModel.editingTitle) { _, _ in
            viewModel.scheduleAutoSave()
        }
        .onChange(of: viewModel.editingMarkdown) { _, _ in
            viewModel.scheduleAutoSave()
        }
        .onChange(of: closeTrigger) { _, _ in
            requestCloseEditing()
        }
        .onExitCommand {
            requestCloseEditing()
        }

        }
    }

    private var editTaskHeader: some View {
        ZStack {
            Text(languageStore.text(.editTask))
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(NewTaskFormPalette.title)

            HStack {
                Button {
                    requestCloseEditing()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 10, weight: .semibold))
                        Text("返回")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundStyle(NewTaskFormPalette.title.opacity(0.88))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        Capsule()
                            .fill(WidgetTheme.control.opacity(0.85))
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(WidgetTheme.border, lineWidth: 1)
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)

                Spacer()

                editSaveStatusView
            }
            .padding(.horizontal, 12)
        }
        .frame(maxWidth: .infinity)
        .frame(height: headerHeight)
    }

    @ViewBuilder
    private var editSaveStatusView: some View {
        switch viewModel.editSaveState {
        case .idle:
            EmptyView()
        case .dirty:
            HStack(spacing: 5) {
                Circle().fill(WidgetTheme.warning).frame(width: 5, height: 5)
                Text("待保存")
            }
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(NewTaskFormPalette.meta)
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background(Capsule().fill(WidgetTheme.control.opacity(0.75)))
        case .saving:
            HStack(spacing: 4) {
                ProgressView()
                    .controlSize(.mini)
                Text("保存中…")
            }
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(NewTaskFormPalette.meta)
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background(Capsule().fill(WidgetTheme.control.opacity(0.75)))
        case .saved:
            HStack(spacing: 5) {
                Circle().fill(WidgetTheme.accent).frame(width: 5, height: 5)
                Text("已保存")
            }
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(NewTaskFormPalette.meta)
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background(Capsule().fill(WidgetTheme.control.opacity(0.75)))
        case .failed:
            HStack(spacing: 5) {
                Circle().fill(WidgetTheme.danger).frame(width: 5, height: 5)
                Text("保存失败")
            }
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(WidgetTheme.danger)
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background(Capsule().fill(WidgetTheme.danger.opacity(0.14)))
        }
    }

    private func requestCloseEditing() {
        Task {
            let latest = richEditor.ready ? (try? await richEditor.markdown()) : nil
            await viewModel.closeEditingAndFlush(latestMarkdown: latest)
        }
    }

    private var editTaskScrollableContent: some View {
        VStack(alignment: .leading, spacing: NewTaskFormMetrics.verticalSpacing) {
            VStack(alignment: .leading, spacing: 6) {
                Text(languageStore.text(.taskLabel))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(NewTaskFormPalette.title)

                TextField(languageStore.text(.taskLabel), text: $viewModel.editingTitle)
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
                            .stroke(titleBorderColor(), lineWidth: viewModel.errorMessage == AppMessage(.taskTitleRequired) ? 1.5 : 1)
                    )
                    .focused($isTitleFocused)
                    .onAppear {
                        isTitleFocused = true
                    }

                if viewModel.errorMessage == AppMessage(.taskTitleRequired) {
                    Text(languageStore.text(.taskTitleRequired))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text("内容").font(.system(size: 13, weight: .medium))
                    Spacer()
                }
                if viewModel.isLoadingMarkdown {
                    ProgressView("读取正文…").controlSize(.small).frame(height: 100)
                } else {
                    RichMarkdownEditor(markdown: $viewModel.editingMarkdown,
                                       editable: viewModel.markdownError?.hasPrefix("正文读取失败") != true,
                                       bridge: richEditor,
                                       onEscape: { requestCloseEditing() })
                        .frame(height: 220)
                        .background(NewTaskFormPalette.fieldFill, in: RoundedRectangle(cornerRadius: 10))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(NewTaskFormPalette.fieldBorder))
                }
                if let error = viewModel.markdownError {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(error).font(.system(size: 11)).foregroundStyle(.red).textSelection(.enabled)
                        if case .failed = viewModel.editSaveState {
                            HStack(spacing: 8) {
                                Button("重试保存") {
                                    Task { await viewModel.performAutoSave() }
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)

                                Button("放弃更改并返回") {
                                    viewModel.cancelEditing()
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                    }
                }
            }

            if let choiceField = viewModel.choiceField {
                VStack(alignment: .leading, spacing: 6) {
                    Text(choiceField.name)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(NewTaskFormPalette.title)

                    HStack(spacing: 0) {
                        Group {
                            if let selectedTypeOption, !isTypeOptionsPresented {
                                Circle()
                                    .fill(TaskChoicePalette.dot(for: selectedTypeOption))
                                    .frame(width: 8, height: 8)
                            } else {
                                Image(systemName: "magnifyingglass")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(NewTaskFormPalette.meta)
                            }
                        }
                        .frame(width: 32)

                        TextField("搜索或选择类型", text: $typeSearchText)
                            .textFieldStyle(.plain)
                            .font(.system(size: 14, weight: .regular))
                            .foregroundStyle(NewTaskFormPalette.title)
                            .focused($isTypeSearchFocused)
                            .simultaneousGesture(TapGesture().onEnded {
                                presentTypeOptions()
                            })

                        Button {
                            toggleTypeOptions()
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

                    if isTypeOptionsPresented {
                        typeOptionsMenu
                    }
                }
            }
        }
        .padding(.horizontal, NewTaskFormMetrics.contentPadding.leading)
        .padding(.bottom, NewTaskFormMetrics.contentPadding.bottom)
    }

    private var typeOptionsMenu: some View {
        VStack(spacing: 2) {
            Button {
                clearEditingType()
            } label: {
                typeOptionRow(title: "未选择", option: nil)
            }
            .buttonStyle(.plain)

            if filteredTypeOptions.isEmpty {
                Text("没有匹配的类型")
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(NewTaskFormPalette.meta)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
            } else {
                VStack(spacing: 2) {
                    ForEach(filteredTypeOptions, id: \.name) { option in
                        Button {
                            selectEditingType(option)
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
            if viewModel.editingPriority == option?.name {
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
                .fill(viewModel.editingPriority == option?.name ? NewTaskFormPalette.focusBorder.opacity(0.10) : Color.clear)
        )
    }

    private func presentTypeOptions() {
        guard !isTypeOptionsPresented else { return }
        typeSearchText = ""
        isTypeOptionsPresented = true
    }

    private func toggleTypeOptions() {
        if isTypeOptionsPresented {
            dismissTypeOptions()
        } else {
            presentTypeOptions()
            isTypeSearchFocused = true
        }
    }

    private func dismissTypeOptions() {
        isTypeOptionsPresented = false
        isTypeSearchFocused = false
        typeSearchText = viewModel.editingPriority ?? ""
    }

    private func clearEditingType() {
        viewModel.editingPriority = nil
        typeSearchText = ""
        isTypeOptionsPresented = false
        isTypeSearchFocused = false
    }

    private func selectEditingType(_ option: NotionSelectOption) {
        viewModel.editingPriority = option.name
        typeSearchText = option.name
        isTypeOptionsPresented = false
        isTypeSearchFocused = false
    }

    private func typePickerBorderColor() -> Color {
        isTypeSearchFocused || isTypeOptionsPresented
            ? NewTaskFormPalette.focusBorder
            : NewTaskFormPalette.fieldBorder
    }

    private func titleBorderColor() -> Color {
        if viewModel.errorMessage == AppMessage(.taskTitleRequired) {
            return NewTaskFormPalette.validationBorder
        }
        if isTitleFocused {
            return NewTaskFormPalette.focusBorder
        }
        return NewTaskFormPalette.fieldBorder
    }
}

#Preview("内容 / 加载中") {
    ContentView(rootViewModel: makePreviewRootViewModel(state: .loading))
        .frame(width: 340, height: 460)
}

#Preview("内容 / 欢迎") {
    ContentView(rootViewModel: makePreviewRootViewModel(state: .welcome))
        .frame(width: 340, height: 460)
}

#Preview("内容 / 初始配置") {
    ContentView(rootViewModel: makePreviewRootViewModel(state: .onboarding))
        .frame(width: 340, height: 460)
}

#Preview("内容 / 主界面") {
    ContentView(rootViewModel: makePreviewRootViewModel(state: .widget))
        .frame(width: 340, height: 460)
}

#Preview("初始配置") {
    OnboardingView(viewModel: makePreviewOnboardingViewModel(), mode: .onboarding)
        .frame(width: 340, height: 460)
}

#Preview("设置") {
    OnboardingView(viewModel: makePreviewOnboardingViewModel(), mode: .settings, onBack: {})
        .frame(width: 340, height: 460)
}

#Preview("悬浮组件") {
    FloatingWidgetView(
        todoViewModel: makePreviewTodoListViewModel(),
        journalViewModel: makePreviewJournalViewModel(),
        motivationViewModel: MotivationViewModel(),
        refreshAction: {},
        bannerMessage: nil,
        bannerMessageKey: .workspaceSynced
    )
    .frame(width: 340, height: 460)
}

private enum PreviewRootState {
    case loading
    case welcome
    case onboarding
    case widget
}

@MainActor
private func makePreviewRootViewModel(state: PreviewRootState) -> RootViewModel {
    let rootViewModel = RootViewModel(repository: makePreviewRepository(), openURL: { _ in })

    switch state {
    case .loading:
        rootViewModel.screen = .loading
    case .welcome:
        rootViewModel.screen = .welcome
    case .onboarding:
        rootViewModel.screen = .onboarding
        rootViewModel.onboardingViewModel.token = "secret_preview_token"
        rootViewModel.onboardingViewModel.tasksDatabaseInput = "任务数据库 ID"
        rootViewModel.onboardingViewModel.journalDatabaseInput = "日记数据库 ID"
        rootViewModel.onboardingViewModel.statusMessageKey = .keychainTokenFound
    case .widget:
        rootViewModel.screen = .widget
        rootViewModel.bannerMessageKey = .workspaceSynced
        rootViewModel.todoListViewModel.tasks = previewTasks
        rootViewModel.journalViewModel.entry = previewJournalEntry
        rootViewModel.journalViewModel.editorText = previewJournalEntry.contentText
        rootViewModel.journalViewModel.statusMessage = .journalSavedToNotion
    }

    return rootViewModel
}

@MainActor
private func makePreviewOnboardingViewModel() -> OnboardingViewModel {
    let viewModel = OnboardingViewModel(repository: makePreviewRepository())
    viewModel.token = "secret_preview_token"
    viewModel.tasksDatabaseInput = "任务数据库 ID"
    viewModel.journalDatabaseInput = "日记数据库 ID"
    viewModel.statusMessage = AppMessage(.missingToken)
    return viewModel
}

@MainActor
private func makePreviewTodoListViewModel() -> TodoListViewModel {
    let viewModel = TodoListViewModel(repository: makePreviewRepository(), hasPriorityField: true, openURL: { _ in })
    viewModel.tasks = previewTasks
    return viewModel
}

@MainActor
private func makePreviewJournalViewModel() -> JournalViewModel {
    let viewModel = JournalViewModel(repository: makePreviewRepository(), openURL: { _ in })
    viewModel.entry = previewJournalEntry
    viewModel.editorText = previewJournalEntry.contentText
    viewModel.statusMessage = .journalAutosaveHint
    return viewModel
}

@MainActor
private func makePreviewRepository() -> NotionRepository {
    let previewRootURL = FileManager.default.temporaryDirectory
        .appendingPathComponent("WidgetToDoPreview", isDirectory: true)

    return NotionRepository(
        tokenStore: KeychainTokenStore(),
        settingsStore: try! SettingsStore(baseURL: previewRootURL),
        cache: try! SQLiteCache(baseURL: previewRootURL),
        notionClient: NotionClient()
    )
}

private let previewTasks: [TaskItem] = [
    TaskItem(
        id: "preview-task-1",
        title: "完成菜单栏悬浮组件预览",
        isDone: false,
        priority: "高",
        estimatedMinutes: 60,
        date: .now,
        url: URL(string: "https://www.notion.so"),
        syncStatus: .synced
    ),
    TaskItem(
        id: "preview-task-2",
        title: "重试失败的日记同步场景",
        isDone: false,
        priority: "中",
        estimatedMinutes: 30,
        date: .now.addingTimeInterval(1800),
        url: nil,
        syncStatus: .failed
    ),
    TaskItem(
        id: "preview-task-3",
        title: "归档过期实验项",
        isDone: true,
        priority: "低",
        estimatedMinutes: 120,
        date: .now.addingTimeInterval(3600),
        url: nil,
        syncStatus: .localPending
    )
]

private let previewJournalEntry = JournalEntry(
    id: "preview-journal-entry",
    title: "日记",
    date: .now,
    contentText: """
    已完成悬浮组件的 SwiftUI 预览。

    接下来：
    - 确认 Canvas 能渲染所有状态
    - 保持运行时逻辑不变
    """,
    url: URL(string: "https://www.notion.so"),
    syncStatus: .synced
)
