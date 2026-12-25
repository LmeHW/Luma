import Foundation
import Combine
import AppKit

enum PomodoroPrompt: Equatable, Sendable {
    case pause
    case abandon
    case manualCompletion(minutesToAdd: Int)
    case naturalEnd(minutesToAdd: Int)
    case durationWriteFailed
    case success(completedTask: Bool, minutesToAdd: Int)
}

struct FinishedPomodoroContext: Equatable {
    let taskID: String
    let taskTitle: String
    let minutesToAdd: Int
    let baseEstimatedMinutes: Int?
    var durationWriteSucceeded: Bool
}

enum TaskEditSaveState: Equatable {
    case idle
    case dirty
    case saving
    case saved
    case failed(String)
}

@MainActor
final class TodoListViewModel: ObservableObject {
    @Published private(set) var rolloverOrigins: [String: Date] = [:]
    private var rolloverMonitor: Task<Void, Never>?
    private var observedDay = Calendar.current.startOfDay(for: Date())
    @Published private(set) var completionCelebration: Date?
    @Published private(set) var completionIsMilestone = false
    @Published private(set) var allTasksCompletedMessage: String?
    @Published private(set) var newlyCreatedTaskID: String?
    @Published private(set) var dateNavigationForward = true
    @Published private(set) var heatmapDays: [TaskHeatmapDay] = []
    @Published var tasks: [TaskItem] = []
    @Published var miniFocusID: String?
    @Published private(set) var completingTaskIDs: Set<String> = []
    private var completionIntents: [String: Bool] = [:]
    @Published private(set) var selectedDate: Date
    @Published var isLoading = false
    @Published var errorMessage: AppMessage?
    @Published var pendingTask: PendingTaskItem?
    @Published var showFailureHighlight = false
    @Published var toast: ToastItem?
    @Published private(set) var tasksDatabaseURL: URL?
    @Published private(set) var lastSyncedAt: Date?
    @Published var editingTask: TaskItem?
    @Published var editingMarkdown = ""
    @Published var markdownError: String?
    @Published var isLoadingMarkdown = false
    private var originalMarkdown: String?
    private var lastLocalMarkdown: String?
    private var markdownLoadID = UUID()
    @Published var editingTitle = ""
    @Published var editingPriority: String?
    @Published var choiceField: TaskChoiceField?
    @Published var isSavingTaskEdit = false
    @Published private(set) var editSaveState: TaskEditSaveState = .idle
    @Published var deletingTaskID: String?
    private var autoSaveTask: Task<Void, Never>?
    private var prefetchMarkdownsTask: Task<Void, Never>?

    // MARK: - Frequent Task Names
    /// 高频任务名（时间衰减评分 Top 5，含最近使用的类型），供「快速添加」与表单「常用」标签行展示。
    @Published private(set) var frequentTaskNames: [FrequentTaskName] = []
    private let frequencyStore: TaskNameFrequencyStore

    // MARK: - Pomodoro State
    @Published private(set) var pomodoroSession: PomodoroSession?
    @Published var pomodoroStartTask: TaskItem?
    @Published var pomodoroSelectedMinutes = 25
    @Published var pomodoroCustomMinutesText = ""
    @Published var pomodoroDurationError: AppMessage?
    @Published var pomodoroPrompt: PomodoroPrompt?
    @Published var pomodoroDurationWriteError: AppMessage?
    @Published var pomodoroCompleteTaskToggle = false

    private var pomodoroEngine = PomodoroSessionEngine()
    private var pomodoroTickTask: Task<Void, Never>?
    private var finishedPomodoro: FinishedPomodoroContext?

    private let repository: NotionRepository
    private let openURL: @MainActor (URL) -> Void
    let newTaskViewModel: NewTaskViewModel
    private let calendar = Calendar(identifier: .gregorian)
    private var loadRequest = UUID()

    init(
        repository: NotionRepository,
        hasPriorityField: Bool,
        openURL: @escaping @MainActor (URL) -> Void,
        frequencyStore: TaskNameFrequencyStore = TaskNameFrequencyStore()
    ) {
        self.repository = repository
        self.openURL = openURL
        self.selectedDate = Date()
        self.frequencyStore = frequencyStore
        self.newTaskViewModel = NewTaskViewModel(repository: repository, hasPriorityField: hasPriorityField)

        newTaskViewModel.onSubmit = { [weak self] pendingItem in
            self?.pendingTask = pendingItem
        }

        newTaskViewModel.onCreateSuccess = { [weak self] task in
            guard let self else { return }
            pendingTask = nil
            if calendar.isDate(task.date, inSameDayAs: selectedDate) {
                tasks = TaskSorting.sort([task] + tasks.filter { $0.id != task.id })
                newlyCreatedTaskID = task.id
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(1.3))
                    if self?.newlyCreatedTaskID == task.id { self?.newlyCreatedTaskID = nil }
                }
            }
            allTasksCompletedMessage = nil
            showToast(.success, message: AppMessage(.taskCreated))
            recordFrequentTaskName(task.title, priority: task.priority)
        }

        newTaskViewModel.onCreateFailure = { [weak self] pendingItem, errorMessage in
            self?.handleCreationFailure(pendingItem, errorMessage: errorMessage)
        }

        Task { @MainActor [weak self] in
            await self?.refreshFrequentTaskNames()
        }
        rolloverMonitor = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
                guard let self else { return }
                let today = Calendar.current.startOfDay(for: Date())
                let wasToday = Calendar.current.isDate(self.selectedDate, inSameDayAs: self.observedDay)
                self.observedDay = today
                await self.load(for: wasToday ? today : self.selectedDate, forceRefresh: true)
            }
        }
    }

    deinit {
        rolloverMonitor?.cancel()
        pomodoroTickTask?.cancel()
    }

    func load() async {
        await load(for: selectedDate, forceRefresh: true)
    }

    func acceptScheduledProjectTask(_ row: LifeRow) async {
        let format = DateFormatter(); format.dateFormat = "yyyy-MM-dd"; format.locale = Locale(identifier: "en_US_POSIX")
        guard let date = format.date(from: String(row.date.prefix(10))) else { return }
        do {
            let task = try await repository.cacheScheduledProjectTask(id: row.id, title: row.title, date: date, relatedPageIDs: row.relatedPageIDs ?? [], priority: row.priority)
            loadRequest = UUID() // A response started before scheduling cannot move the task back.
            isLoading = false
            tasks.removeAll { $0.id == row.id }
            if Calendar.current.isDate(selectedDate, inSameDayAs: date) { tasks.append(task) }
            tasks = TaskSorting.sort(tasks)
        } catch { errorMessage = AppMessage(.taskSyncFailed, arguments: [error.localizedDescription]) }
    }

    func refreshHeatmap() async {
        heatmapDays = await repository.loadTaskHeatmap(days: 210)
    }

    func load(for date: Date, forceRefresh: Bool = false) async {
        let day = normalizedDay(for: date)
        let request = UUID()
        loadRequest = request
        let cached = try? await repository.cachedTaskDay(for: day)
        guard loadRequest == request else { return }
        let changingDay = !calendar.isDate(day, inSameDayAs: selectedDate)
        let pending = Dictionary(uniqueKeysWithValues: tasks.filter { completingTaskIDs.contains($0.id) }.map { ($0.id, $0) })
        dateNavigationForward = day >= selectedDate
        if changingDay { miniFocusID = nil }
        selectedDate = day
        if let cached {
            tasks = cached.tasks.map { pending[$0.id] ?? $0 }
            errorMessage = nil
        } else if changingDay {
            tasks = []
            errorMessage = nil
        }
        isLoading = cached == nil && tasks.isEmpty
        defer { if loadRequest == request { isLoading = false } }
        if !forceRefresh, cached?.isFresh() == true {
            scheduleMarkdownPrefetch(for: tasks)
            return
        }

        do {
            var rolloverFailure: Error?
            do { try await repository.carryOverdueTasksForward() } catch { rolloverFailure = error }
            rolloverOrigins = (try? await repository.rolloverOriginalDates()) ?? rolloverOrigins
            let pageURL = try await repository.tasksDatabasePageURL()
            let updatedTasks = try await repository.loadTasks(for: day)
            guard loadRequest == request else { return }
            tasksDatabaseURL = pageURL
            let localPending = Dictionary(uniqueKeysWithValues: tasks.filter { completingTaskIDs.contains($0.id) }.map { ($0.id, $0) })
            tasks = updatedTasks.map { localPending[$0.id] ?? $0 }
            lastSyncedAt = Date()
            scheduleMarkdownPrefetch(for: tasks)
            errorMessage = rolloverFailure.map { AppMessage(.taskSyncFailed, arguments: ["自动顺延失败，将重试：\($0.localizedDescription)"]) }
        } catch {
            guard loadRequest == request else { return }
            errorMessage = AppMessage(.taskSyncFailed, arguments: [error.localizedDescription])
        }
    }

    func overdueDays(for task: TaskItem, now: Date = Date()) -> Int {
        guard !task.isDone, let original = rolloverOrigins[task.id] else { return 0 }
        let calendar = Calendar.current
        return max(0, calendar.dateComponents([.day], from: calendar.startOfDay(for: original), to: calendar.startOfDay(for: now)).day ?? 0)
    }

    func toggleTask(_ task: TaskItem) async {
        // Read the latest row state, not the value captured before list animations/reordering.
        guard let current = tasks.first(where: { $0.id == task.id }) else { return }
        let desired = !current.isDone
        completionIntents[task.id] = desired
        if !desired { completionCelebration = nil; allTasksCompletedMessage = nil }
        tasks = TaskSorting.sort(tasks.map {
            guard $0.id == task.id else { return $0 }
            var pending = $0
            pending.isDone = desired
            pending.syncStatus = .syncing
            return pending
        })
        // A second click replaces the queued intent while the current write completes.
        guard !completingTaskIDs.contains(task.id) else { return }
        completingTaskIDs.insert(task.id)
        defer { completingTaskIDs.remove(task.id) }
        while let desired = completionIntents.removeValue(forKey: task.id) {
            do {
                let updated = try await repository.toggleTask(id: task.id, isDone: desired)
                guard completionIntents[task.id] == nil else { continue }
                tasks = TaskSorting.sort(tasks.map { $0.id == updated.id ? updated : $0 })
                errorMessage = nil
            if desired && updated.isDone && updated.syncStatus == .synced {
                let started = Date()
                completionIsMilestone = !tasks.isEmpty && tasks.allSatisfy { $0.isDone && $0.syncStatus == .synced }
                allTasksCompletedMessage = completionIsMilestone ? (isShowingToday ? "今天的任务都完成了，好好享受这一刻。" : "这一天的任务都完成了。") : nil
                completionCelebration = started
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(2.8))
                    if self?.completionCelebration == started {
                        self?.completionCelebration = nil
                        self?.allTasksCompletedMessage = nil
                    }
                }
            }
            } catch {
                guard completionIntents[task.id] == nil else { continue }
                tasks = TaskSorting.sort(tasks.map {
                    guard $0.id == task.id else { return $0 }
                    var failed = $0
                    failed.isDone = desired
                    failed.syncStatus = .failed
                    return failed
                })
                errorMessage = AppMessage(.taskUpdateFailed, arguments: [error.localizedDescription])
            }
        }
    }

    func retry(_ task: TaskItem) async {
        do {
            let updated = try await repository.retryTask(id: task.id)
            tasks = TaskSorting.sort(tasks.map { $0.id == updated.id ? updated : $0 })
            errorMessage = nil
        } catch {
            errorMessage = AppMessage(.taskRetryFailed, arguments: [error.localizedDescription])
        }
    }

    func openInNotion(_ url: URL) {
        openURL(url)
    }

    func openTasksDatabaseInNotion() {
        guard let tasksDatabaseURL else { return }
        openURL(tasksDatabaseURL)
    }

    func openNewTaskForm() {
        newTaskViewModel.openForm(defaultDate: selectedDate)
    }

    /// 一键快速添加：跳过表单，以默认值（当前查看日期、该任务名最近使用的类型）创建任务。
    func quickAddTask(_ entry: FrequentTaskName) {
        newTaskViewModel.quickAdd(title: entry.name, priority: entry.priority, date: selectedDate)
    }

    private func recordFrequentTaskName(_ rawName: String, priority: String?) {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.frequencyStore.record(name: name, priority: priority, now: Date())
            await self.refreshFrequentTaskNames()
        }
    }

    private func refreshFrequentTaskNames() async {
        frequentTaskNames = await frequencyStore.topEntries(limit: 5, now: Date())
    }

    func showPreviousDay() async {
        guard let previous = calendar.date(byAdding: .day, value: -1, to: selectedDate) else { return }
        await load(for: previous)
    }

    func showNextDay() async {
        guard let next = calendar.date(byAdding: .day, value: 1, to: selectedDate) else { return }
        await load(for: next)
    }

    func jumpToToday() async {
        await load(for: Date())
    }

    /// 月历印记：指定日期的本地缓存里是否有任务（只读，不发网络请求）。
    func hasCachedTasks(on date: Date) async -> Bool {
        guard let cached = try? await repository.cachedTasks(for: date) else { return false }
        return !cached.isEmpty
    }

    /// 月历印记（远端刷新）：拉取 monthAnchor 所在月「有任务」的日期（day -> true），
    /// 并把本地缓存缺失的任务补进缓存。网络失败返回空表（保持缓存印记不变）。
    func refreshMonthTaskDays(containing monthAnchor: Date) async -> [Int: Bool] {
        (try? await repository.refreshTaskMarks(containing: monthAnchor)) ?? [:]
    }

    var isShowingToday: Bool {
        calendar.isDate(selectedDate, inSameDayAs: Date())
    }

    private func scheduleMarkdownPrefetch(for taskList: [TaskItem]) {
        prefetchMarkdownsTask?.cancel()
        let ids = Array(taskList.prefix(12).map(\.id))
        guard !ids.isEmpty else { return }
        prefetchMarkdownsTask = Task { [repository] in
            await repository.prefetchTaskMarkdowns(ids: ids)
        }
    }

    func beginEditing(_ task: TaskItem) {
        autoSaveTask?.cancel()
        autoSaveTask = nil
        markdownLoadID = UUID()
        let requestID = markdownLoadID
        editingTask = task
        editingTitle = task.title
        editingPriority = task.priority
        editingMarkdown = ""
        originalMarkdown = nil
        lastLocalMarkdown = nil
        markdownError = nil
        editSaveState = .idle
        isLoadingMarkdown = true

        Task {
            if let cached = await repository.cachedTaskMarkdown(id: task.id) {
                guard markdownLoadID == requestID else { return }
                editingMarkdown = cached.localMarkdown
                originalMarkdown = cached.remoteMarkdown
                lastLocalMarkdown = cached.localMarkdown
                isLoadingMarkdown = false
                if cached.syncStatus == .failed {
                    markdownError = "备注已保存在本机，尚未同步到 Notion。请检查云端内容后重试。"
                } else if cached.syncStatus != .synced {
                    editSaveState = .saved
                }
                // Quietly refresh from Notion in background if cached copy is stale and has no pending local edits.
                if cached.syncStatus == .synced && !cached.isFresh() {
                    if let remote = try? await repository.fetchTaskMarkdown(id: task.id),
                       markdownLoadID == requestID,
                       lastLocalMarkdown == cached.localMarkdown, !hasUnsavedEdits,
                       remote != cached.remoteMarkdown {
                        editingMarkdown = remote
                        originalMarkdown = remote
                        lastLocalMarkdown = remote
                    }
                }
                return
            }

            do {
                let text = try await repository.fetchTaskMarkdown(id: task.id)
                guard markdownLoadID == requestID else { return }
                editingMarkdown = text
                originalMarkdown = text
                lastLocalMarkdown = text
                isLoadingMarkdown = false
            } catch {
                guard markdownLoadID == requestID else { return }
                markdownError = "正文读取失败：\(error.localizedDescription)"
                isLoadingMarkdown = false
            }
        }
    }

    func cancelEditing() {
        autoSaveTask?.cancel()
        autoSaveTask = nil
        markdownLoadID = UUID()
        originalMarkdown = nil
        lastLocalMarkdown = nil
        editingMarkdown = ""
        markdownError = nil
        isLoadingMarkdown = false
        editingTask = nil
        editingTitle = ""
        editingPriority = nil
        isSavingTaskEdit = false
        editSaveState = .idle
        errorMessage = nil
    }

    var hasUnsavedEdits: Bool {
        guard let task = editingTask else { return false }
        let titleChanged = editingTitle.trimmingCharacters(in: .whitespacesAndNewlines) != task.title
        let priorityChanged = editingPriority != task.priority
        let markdownChanged = originalMarkdown != nil && editingMarkdown != lastLocalMarkdown
        return titleChanged || priorityChanged || markdownChanged
    }

    func scheduleAutoSave(immediate: Bool = false) {
        autoSaveTask?.cancel()
        autoSaveTask = nil
        guard editingTask != nil, !isLoadingMarkdown else { return }
        guard hasUnsavedEdits else {
            if case .dirty = editSaveState {
                editSaveState = .idle
            }
            return
        }
        editSaveState = .dirty
        autoSaveTask = Task { [weak self] in
            if !immediate {
                try? await Task.sleep(for: .milliseconds(350))
            }
            guard !Task.isCancelled else { return }
            _ = await self?.performAutoSave()
        }
    }

    @discardableResult
    func performAutoSave() async -> Bool {
        guard let task = editingTask, !isLoadingMarkdown else { return true }

        let trimmedTitle = editingTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else {
            errorMessage = AppMessage(.taskTitleRequired)
            editSaveState = .failed("任务名称不能为空")
            return false
        }

        guard hasUnsavedEdits else {
            editSaveState = .saved
            return true
        }

        let session = markdownLoadID
        let targetTaskID = task.id
        let titleToSave = trimmedTitle
        let priorityToSave = editingPriority
        let markdownToSave = editingMarkdown
        let titleOrPriorityChanged = (titleToSave != task.title || priorityToSave != task.priority)
        let markdownChanged = (originalMarkdown != nil && markdownToSave != lastLocalMarkdown)

        do {
            if markdownChanged {
                try await repository.saveTaskMarkdownLocally(id: targetTaskID, markdown: markdownToSave)
                if session == markdownLoadID { lastLocalMarkdown = markdownToSave }
            }
            if titleOrPriorityChanged {
                let updated = try await repository.saveTaskTitleLocally(
                    id: targetTaskID,
                    title: titleToSave,
                    priority: priorityToSave,
                    estimatedMinutes: task.estimatedMinutes
                )
                tasks = TaskSorting.sort(tasks.map { $0.id == updated.id ? updated : $0 })
                if session == markdownLoadID { editingTask = updated }
            }
            guard session == markdownLoadID else {
                triggerBackgroundSync(for: targetTaskID)
                return false
            }
            errorMessage = nil
            markdownError = nil
            editSaveState = .saved
            triggerBackgroundSync(for: targetTaskID)
            return true
        } catch {
            guard session == markdownLoadID else { return false }
            markdownError = "保存未完成：\(error.localizedDescription)"
            errorMessage = AppMessage(.taskUpdateFailed, arguments: [error.localizedDescription])
            editSaveState = .failed(error.localizedDescription)
            return false
        }
    }

    private func triggerBackgroundSync(for taskID: String) {
        // Repository serializes drains. Cancelling a PATCH can lose its acknowledgement.
        let session = markdownLoadID
        Task { [weak self] in
            guard let self else { return }
            let result = await self.repository.drainPendingMutations()
            if result.stopReason == .unauthorized {
                self.showToast(.taskCreateFailed, message: AppMessage(.taskUpdateFailed, arguments: ["Notion 授权无效或已过期"]))
                return
            }
            if let refreshed = try? await self.repository.cachedTasks(for: self.selectedDate) {
                let localPending = Dictionary(uniqueKeysWithValues: self.tasks.filter { self.completingTaskIDs.contains($0.id) }.map { ($0.id, $0) })
                self.tasks = TaskSorting.sort(refreshed.map { localPending[$0.id] ?? $0 })
            }
            if result.stopReason == nil {
                self.lastSyncedAt = Date()
            }
            if let snapshot = await self.repository.cachedTaskMarkdown(id: taskID),
               self.markdownLoadID == session, self.editingTask?.id == taskID,
               snapshot.localMarkdown == self.editingMarkdown {
                if snapshot.syncStatus == .failed {
                    self.markdownError = "备注已保存在本机，尚未同步到 Notion。请检查云端内容后重试。"
                } else if snapshot.syncStatus == .synced {
                    self.originalMarkdown = snapshot.remoteMarkdown
                    self.markdownError = nil
                }
            }
        }
    }

    func closeEditingAndFlush(latestMarkdown: String? = nil) async {
        autoSaveTask?.cancel()
        autoSaveTask = nil
        if let latestMarkdown {
            editingMarkdown = latestMarkdown
        }
        if isLoadingMarkdown {
            cancelEditing()
            return
        }
        guard editingTask != nil else {
            cancelEditing()
            return
        }
        let ok = await performAutoSave()
        if ok {
            cancelEditing()
        }
    }

    func saveTaskEdit() async {
        let ok = await performAutoSave()
        if ok && !hasUnsavedEdits {
            cancelEditing()
            showToast(.success, message: AppMessage(.taskUpdated))
        }
    }

    func configure(choiceField: TaskChoiceField?) {
        self.choiceField = choiceField
        newTaskViewModel.choiceField = choiceField
        newTaskViewModel.hasPriorityField = choiceField != nil
    }

    func deleteTask(_ task: TaskItem) async {
        deletingTaskID = task.id
        defer { deletingTaskID = nil }

        do {
            try await repository.deleteTask(id: task.id)
            tasks.removeAll { $0.id == task.id }
            errorMessage = nil
            if editingTask?.id == task.id {
                cancelEditing()
            }
            showToast(.success, message: AppMessage(.taskDeleted))
        } catch {
            errorMessage = AppMessage(.taskDeleteFailed, arguments: [error.localizedDescription])
        }
    }

    private func handleCreationFailure(_ pendingItem: PendingTaskItem, errorMessage: String) {
        showFailureHighlight = true
        showToast(.taskCreateFailed, message: AppMessage(.taskCreateFailed, arguments: [errorMessage]))

        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            self?.showFailureHighlight = false
            self?.pendingTask = nil
        }
    }

    private func showToast(_ kind: ToastKind, message: AppMessage) {
        let item = ToastItem(kind: kind, message: message)
        toast = item
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(kind == .success ? 1.2 : 3.5))
            if self?.toast?.id == item.id { self?.toast = nil }
        }
    }

    private func normalizedDay(for date: Date) -> Date {
        calendar.startOfDay(for: date)
    }

    // MARK: - Pomodoro Actions

    func presentPomodoroStart(for task: TaskItem) {
        guard pomodoroSession == nil, pomodoroStartTask == nil else { return }
        pomodoroStartTask = task
        pomodoroSelectedMinutes = 25
        pomodoroCustomMinutesText = ""
        pomodoroDurationError = nil
    }

    func cancelPomodoroStart() {
        pomodoroStartTask = nil
        pomodoroCustomMinutesText = ""
        pomodoroDurationError = nil
    }

    func selectPomodoroPreset(_ minutes: Int) {
        pomodoroSelectedMinutes = minutes
        pomodoroCustomMinutesText = ""
        pomodoroDurationError = nil
    }

    func validatePomodoroCustomMinutes() -> Int? {
        let trimmed = pomodoroCustomMinutesText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let parsed = Int(trimmed),
              PomodoroSession.isValidDuration(parsed) else {
            return nil
        }
        return parsed
    }

    func beginPomodoro() {
        guard pomodoroSession == nil, let task = pomodoroStartTask else { return }

        let durationMinutes: Int
        if pomodoroSelectedMinutes == 25 || pomodoroSelectedMinutes == 45 {
            durationMinutes = pomodoroSelectedMinutes
        } else {
            guard let custom = validatePomodoroCustomMinutes() else {
                pomodoroDurationError = AppMessage(.pomodoroDurationError)
                return
            }
            durationMinutes = custom
        }

        pomodoroEngine.start(task: task, durationMinutes: durationMinutes, at: Date())
        pomodoroSession = pomodoroEngine.session
        pomodoroStartTask = nil
        pomodoroCustomMinutesText = ""
        pomodoroDurationError = nil
        startPomodoroTick()
    }

    func pausePomodoro() {
        guard pomodoroSession?.phase == .running else { return }
        pomodoroEngine.pause(at: Date())
        pomodoroSession = pomodoroEngine.session
        cancelPomodoroTick()
        pomodoroPrompt = .pause
    }

    func resumePomodoro() {
        if pomodoroSession?.phase == .paused {
            pomodoroEngine.resume(at: Date())
            pomodoroSession = pomodoroEngine.session
            startPomodoroTick()
        }
        pomodoroPrompt = nil
    }

    func requestPomodoroAbandon() {
        pomodoroPrompt = .abandon
    }

    func confirmPomodoroAbandon() {
        pomodoroEngine.abandon()
        pomodoroSession = nil
        pomodoroPrompt = nil
        pomodoroCompleteTaskToggle = false
        finishedPomodoro = nil
        pomodoroDurationWriteError = nil
        cancelPomodoroTick()
    }

    func requestPomodoroManualCompletion() {
        guard pomodoroSession?.phase == .running else { return }
        pomodoroEngine.pause(at: Date())
        pomodoroSession = pomodoroEngine.session
        cancelPomodoroTick()
        let minutesToAdd = pomodoroEngine.completedMinutes(at: Date())
        pomodoroCompleteTaskToggle = false
        pomodoroPrompt = .manualCompletion(minutesToAdd: minutesToAdd)
    }

    func confirmPomodoroManualCompletion() async {
        guard let prompt = pomodoroPrompt,
              case .manualCompletion(let minutesToAdd) = prompt else { return }
        guard let session = pomodoroSession else { return }

        let context = FinishedPomodoroContext(
            taskID: session.taskID,
            taskTitle: session.taskTitle,
            minutesToAdd: minutesToAdd,
            baseEstimatedMinutes: tasks.first(where: { $0.id == session.taskID })?.estimatedMinutes,
            durationWriteSucceeded: false
        )
        finishedPomodoro = context
        pomodoroSession = nil
        pomodoroPrompt = nil

        let durationSuccess = await recordPomodoroDuration(for: context)
        guard finishedPomodoro?.taskID == context.taskID else { return }

        if !durationSuccess {
            pomodoroPrompt = .durationWriteFailed
            return
        }

        finishedPomodoro?.durationWriteSucceeded = true

        if pomodoroCompleteTaskToggle {
            do {
                let updated = try await repository.toggleTask(id: context.taskID, isDone: true)
                guard finishedPomodoro?.taskID == context.taskID else { return }
                tasks = TaskSorting.sort(tasks.map { $0.id == updated.id ? updated : $0 })
                pomodoroPrompt = .success(completedTask: true, minutesToAdd: context.minutesToAdd)
            } catch {
                errorMessage = AppMessage(.taskUpdateFailed, arguments: [error.localizedDescription])
                pomodoroPrompt = .success(completedTask: false, minutesToAdd: context.minutesToAdd)
            }
        } else {
            pomodoroPrompt = .success(completedTask: false, minutesToAdd: context.minutesToAdd)
        }

        finishedPomodoro = nil
        pomodoroCompleteTaskToggle = false
    }

    func confirmPomodoroNaturalEnd() async {
        guard let context = finishedPomodoro, context.durationWriteSucceeded else { return }
        pomodoroPrompt = nil

        if pomodoroCompleteTaskToggle {
            do {
                let updated = try await repository.toggleTask(id: context.taskID, isDone: true)
                guard finishedPomodoro?.taskID == context.taskID else { return }
                tasks = TaskSorting.sort(tasks.map { $0.id == updated.id ? updated : $0 })
                pomodoroPrompt = .success(completedTask: true, minutesToAdd: context.minutesToAdd)
            } catch {
                errorMessage = AppMessage(.taskUpdateFailed, arguments: [error.localizedDescription])
                pomodoroPrompt = .success(completedTask: false, minutesToAdd: context.minutesToAdd)
            }
        } else {
            pomodoroPrompt = .success(completedTask: false, minutesToAdd: context.minutesToAdd)
        }

        finishedPomodoro = nil
        pomodoroCompleteTaskToggle = false
    }

    func retryPomodoroDurationWrite() async {
        guard let context = finishedPomodoro, !context.durationWriteSucceeded else { return }
        pomodoroPrompt = nil

        let success = await recordPomodoroDuration(for: context)
        guard finishedPomodoro?.taskID == context.taskID else { return }

        if success {
            finishedPomodoro?.durationWriteSucceeded = true
            pomodoroCompleteTaskToggle = false
            pomodoroPrompt = .naturalEnd(minutesToAdd: context.minutesToAdd)
        } else {
            pomodoroPrompt = .durationWriteFailed
        }
    }

    func dismissPomodoroLater() {
        pomodoroPrompt = nil
        pomodoroDurationWriteError = nil
        pomodoroCompleteTaskToggle = false
        finishedPomodoro = nil
    }

    func dismissPomodoroSuccess() {
        pomodoroPrompt = nil
        pomodoroCompleteTaskToggle = false
        finishedPomodoro = nil
    }

    // MARK: - Pomodoro Private Helpers

    private func startPomodoroTick() {
        cancelPomodoroTick()
        pomodoroTickTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let self, !Task.isCancelled else { return }
                let event = self.pomodoroEngine.advance(to: Date())
                self.pomodoroSession = self.pomodoroEngine.session
                if event == .finished {
                    self.finishPomodoroRound()
                    return
                }
            }
        }
    }

    private func cancelPomodoroTick() {
        pomodoroTickTask?.cancel()
        pomodoroTickTask = nil
    }

    private func finishPomodoroRound() {
        cancelPomodoroTick()
        guard let session = pomodoroSession else { return }

        let context = FinishedPomodoroContext(
            taskID: session.taskID,
            taskTitle: session.taskTitle,
            minutesToAdd: session.durationMinutes,
            baseEstimatedMinutes: tasks.first(where: { $0.id == session.taskID })?.estimatedMinutes,
            durationWriteSucceeded: false
        )
        finishedPomodoro = context

        playPomodoroCompletionChime()
        pomodoroSession = nil

        Task { @MainActor [weak self] in
            guard let self else { return }
            let success = await self.recordPomodoroDuration(for: context)
            guard self.finishedPomodoro?.taskID == context.taskID else { return }

            if success {
                self.finishedPomodoro?.durationWriteSucceeded = true
                self.pomodoroCompleteTaskToggle = false
                self.pomodoroPrompt = .naturalEnd(minutesToAdd: context.minutesToAdd)
            } else {
                self.pomodoroPrompt = .durationWriteFailed
            }
        }
    }

    /// 闹钟式完成提示音：播放 freesound 下载的真实闹钟音效（约 4.5s）。
    /// 音频文件随 PBXFileSystemSynchronizedRootGroup 自动同步进 app bundle，无需改 .xcodeproj。
    /// 加载失败回退到系统 beep。
    private func playPomodoroCompletionChime() {
        if let url = Bundle.main.url(forResource: "freesound_community-house_alarm-clock_loud-92419", withExtension: "mp3"),
           let sound = NSSound(contentsOf: url, byReference: true) {
            sound.play()
        } else {
            NSSound.beep()
        }
    }

    private func recordPomodoroDuration(for context: FinishedPomodoroContext) async -> Bool {
        let currentTask = tasks.first(where: { $0.id == context.taskID })
        let baseMinutes = currentTask?.estimatedMinutes ?? context.baseEstimatedMinutes
        let newTotal = (baseMinutes ?? 0) + context.minutesToAdd
        let title = currentTask?.title ?? context.taskTitle

        do {
            let updated = try await repository.updateTaskTitle(
                id: context.taskID,
                title: title,
                estimatedMinutes: newTotal
            )
            tasks = TaskSorting.sort(tasks.map { $0.id == updated.id ? updated : $0 })
            pomodoroDurationWriteError = nil
            return true
        } catch {
            pomodoroDurationWriteError = AppMessage(.pomodoroDurationWriteFailed)
            return false
        }
    }
}
