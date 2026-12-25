import SwiftUI
import Combine
import AppKit
import UserNotifications
import ServiceManagement

@MainActor
final class LifeOSModel: ObservableObject {
    let service: LifeOSService
    @Published var tasks: [LifeRow] = []
    @Published var projects: [LifeRow] = []
    @Published private(set) var projectActions: [String: [LifeRow]] = [:]
    @Published private(set) var loadingProjects: Set<String> = []
    @Published private(set) var projectOperations: Set<String> = []
    @Published var projectError: String?
    @Published private(set) var uncertainActionCreates: Set<String> = []
    @Published private(set) var uncertainProjectCreate = false
    private var projectFetchedAt: [String: Date] = [:]
    private var projectLoads: [String: Task<[LifeRow], Error>] = [:]
    private var projectVersions: [String: Int] = [:]
    private var projectsVersion = 0
    private let actionsCacheURL: URL
    var onProjectTaskScheduled: ((LifeRow) async -> Void)?
    struct ActionCache: Codable {
        var rows: [String: [LifeRow]]
        var fetchedAt: [String: Date]
        var uncertainActions: Set<String>? = nil
        var uncertainProject: Bool? = nil
    }
    @Published var weights: [LifeRow] = []
    @Published var message = "请配置 Notion 连接。"
    @Published var busy = false
    @Published var connected = false
    @Published var hour = UserDefaults.standard.object(forKey:"weightHour") as? Int ?? 8
    @Published var minute = UserDefaults.standard.object(forKey:"weightMinute") as? Int ?? 0
    @Published var reminderEnabled = UserDefaults.standard.object(forKey:"weightReminder") as? Bool ?? true
    @Published var loginEnabled = SMAppService.mainApp.status == .enabled
    @Published var syncError: String?
    @Published var weightError: String?
    @Published var weightSavedAt: Date?
    @Published var isSavingWeight = false
    @Published var lastSync: Date?
    private var timer: Task<Void, Never>?
    @Published private(set) var reminderVisible = false
    @Published var notificationAllowed = false
    private var lastReminderDay = UserDefaults.standard.string(forKey:"weightLastReminder") ?? ""
    private let cacheURL: URL
    var onRefresh: (() async -> Void)?
    init(service: LifeOSService? = nil, baseURL: URL? = nil, startBackground: Bool = true) {
        self.service = service ?? LifeOSService()
        let dir = baseURL ?? FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("WidgetToDo-LifeOS")
        try? FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        cacheURL = dir.appendingPathComponent("snapshot.json")
        actionsCacheURL = dir.appendingPathComponent("project-actions.json")
        if let data = try? Data(contentsOf: actionsCacheURL), let cached = try? JSONDecoder().decode(ActionCache.self, from: data) {
            projectActions = cached.rows; projectFetchedAt = cached.fetchedAt
            uncertainActionCreates = cached.uncertainActions ?? []; uncertainProjectCreate = cached.uncertainProject ?? false
        }
        if let data = try? Data(contentsOf:cacheURL), let cache = try? JSONDecoder().decode([[LifeRow]].self,from:data), cache.count == 3 {
            tasks=cache[0]; projects=cache[1]; weights=cache[2]; message="显示本地缓存，等待同步。"
        }
        do { connected = try self.service.tokens.loadToken() != nil }
        catch { message = "钥匙串访问失败：\(error.localizedDescription)，请在设置中重新保存 Token。" }
        guard startBackground else { return }
        Task { notificationAllowed = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .authorized }
        timer = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(for:.seconds(60))
            }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName:NSWorkspace.didWakeNotification,object:nil,queue:.main) { [weak self] _ in Task { @MainActor in await self?.refresh() } }
    }
    func connect(_ token: String) async {
        guard !busy else { return }
        do {
            try service.tokens.save(token:token.trimmingCharacters(in:.whitespacesAndNewlines))
            service.invalidateProjectSchema()
            try await service.validate()
            connected=true
            await configureReminder()
            await refresh()
        } catch { message=error.localizedDescription; syncError=error.localizedDescription }
    }
    func refresh(notifyTasks: Bool = true) async {
        guard connected, !busy else { return }
        busy=true; defer { busy=false }
        var errors: [String] = []
        var refreshed = 0
        var weightsFresh = false
        // Today's task list already has its own cache/sync. Do not scan all Tasks here.
        let version = projectsVersion
        async let projectResult = readProjects()
        async let weightResult = readWeights()
        switch await projectResult {
        case .success(let rows): if projectsVersion == version { projects = rows }; refreshed += 1
        case .failure(let error): errors.append("Projects：\(error.localizedDescription)")
        }
        switch await weightResult {
        case .success(let rows): weights = rows; refreshed += 1; weightsFresh = true
        case .failure(let error): errors.append("体重：\(error.localizedDescription)")
        }
        if refreshed > 0 {
            lastSync = Date()
            if let data=try? JSONEncoder().encode([tasks,projects,weights]) { try? data.write(to:cacheURL,options:[.atomic,.completeFileProtection]) }
        }
        syncError = errors.isEmpty ? nil : errors.joined(separator:"；")
        message = errors.isEmpty ? "已同步至 Notion" : "保留未更新的数据；" + errors.joined(separator:"；")
        if weightsFresh { await checkReminder() }
        if notifyTasks { await onRefresh?() }
    }
    private func readProjects() async -> Result<[LifeRow], Error> {
        do { return .success(try await service.loadProjects()) } catch { return .failure(error) }
    }
    private func readWeights() async -> Result<[LifeRow], Error> {
        do { return .success(try await service.loadWeights()) } catch { return .failure(error) }
    }
    private func persistProjects() {
        if let data = try? JSONEncoder().encode([tasks, projects, weights]) { try? data.write(to: cacheURL, options: .atomic) }
        if let data = try? JSONEncoder().encode(ActionCache(rows: projectActions, fetchedAt: projectFetchedAt, uncertainActions: uncertainActionCreates, uncertainProject: uncertainProjectCreate)) { try? data.write(to: actionsCacheURL, options: .atomic) }
    }
    /// Only an explicit user acknowledgement permits retrying an ambiguous create.
    func acknowledgeUnconfirmedCreates() {
        uncertainActionCreates.removeAll(); uncertainProjectCreate = false; projectError = nil
        persistProjects()
    }
    private func createWasAmbiguous(_ error: Error) -> Bool {
        if case let NotionClientError.httpError(code, _) = error { return code == 408 || code >= 500 }
        return true
    }
    func projectNames(for relatedIDs: [String]) -> [String] {
        let ids = Set(relatedIDs.map { $0.replacingOccurrences(of: "-", with: "").lowercased() })
        return projects.filter { ids.contains($0.id.replacingOccurrences(of: "-", with: "").lowercased()) }.map(\.title)
    }
    func loadProjectActions(_ id: String, force: Bool = false) async {
        if projectOperations.contains("create-" + id) || projectActions[id]?.contains(where: { projectOperations.contains($0.id) }) == true { return }
        if !force, projectActions[id] != nil, let date = projectFetchedAt[id], Date().timeIntervalSince(date) < 60 { return }
        if let existing = projectLoads[id] { _ = try? await existing.value; return }
        let version = projectVersions[id, default: 0]
        let task = Task { try await service.projectTasks(id) }
        projectLoads[id] = task; loadingProjects.insert(id)
        defer { projectLoads[id] = nil; loadingProjects.remove(id) }
        do {
            let rows = try await task.value
            guard projectVersions[id, default: 0] == version else { return }
            projectActions[id] = rows; projectFetchedAt[id] = Date(); persistProjects()
        } catch { projectError = error.localizedDescription }
    }
    @discardableResult
    func createAction(title: String, projectID: String) async -> Bool {
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, title.count <= 2000 else { projectError = "请输入 1–2000 字的行动名称。"; return false }
        let key = "create-" + projectID
        guard !projectOperations.contains(key), !uncertainActionCreates.contains(projectID) else { return false }
        projectOperations.insert(key); projectError = nil
        projectVersions[projectID, default: 0] += 1
        defer { projectOperations.remove(key) }
        do {
            let row = try await service.createProjectAction(title: title, projectID: projectID)
            projectVersions[projectID, default: 0] += 1
            var rows = projectActions[projectID] ?? []
            rows.removeAll { $0.id == row.id }; rows.append(row)
            projectActions[projectID] = rows
            // A partial list must still be fetched when first expanded.
            persistProjects()
            return true
        } catch {
            if createWasAmbiguous(error) { uncertainActionCreates.insert(projectID) }
            persistProjects()
            projectError = (uncertainActionCreates.contains(projectID) ? "创建未确认，请刷新或在 Notion 核对后再继续，避免重复创建。" : "") + error.localizedDescription
            return false
        }
    }
    func scheduleToday(_ row: LifeRow, projectID: String) async {
        guard !projectOperations.contains(row.id) else { return }
        projectOperations.insert(row.id); projectError = nil
        projectVersions[projectID, default: 0] += 1
        defer { projectOperations.remove(row.id) }
        // Immediate feedback, with rollback on failure; the pending indicator remains until confirmed.
        updateActionDate(row.id, in: projectID, date: LifeOSService.day())
        do {
            var updated = try await service.addProjectActionToToday(id: row.id)
            if updated.relatedPageIDs?.isEmpty != false { updated.relatedPageIDs = row.relatedPageIDs ?? [projectID] }
            projectVersions[projectID, default: 0] += 1
            if let index = projectActions[projectID]?.firstIndex(where: { $0.id == row.id }) { projectActions[projectID]?[index] = updated }
            persistProjects()
            await onProjectTaskScheduled?(updated)
        } catch {
            updateActionDate(row.id, in: projectID, date: row.date)
            projectError = error.localizedDescription
        }
    }
    private func updateActionDate(_ id: String, in projectID: String, date: String) {
        if let index = projectActions[projectID]?.firstIndex(where: { $0.id == id }) { projectActions[projectID]?[index].date = date }
    }
    @discardableResult
    func saveProject(original: LifeRow?, title: String, date: String?, end: String?, writeDate: Bool) async -> Bool {
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, title.count <= 2000 else { projectError = "请输入 1–2000 字的项目名称。"; return false }
        if writeDate, let date, let end, end < date { projectError = "截止日期不能早于项目开始日期。"; return false }
        let key = original?.id ?? "new-project"
        guard !projectOperations.contains(key), original != nil || !uncertainProjectCreate else { return false }
        projectOperations.insert(key); projectError = nil; projectsVersion += 1
        defer { projectOperations.remove(key) }
        do {
            var row = try await service.saveProject(id: original?.id, title: title, date: date, end: end, writeDate: writeDate)
            if !writeDate, let original { row.date = original.date; row.end = original.end }
            if row.value == nil { row.value = original?.value }
            projectsVersion += 1
            projects.removeAll { $0.id == row.id }; projects.append(row)
            persistProjects(); return true
        } catch {
            if original == nil, createWasAmbiguous(error) { uncertainProjectCreate = true }
            persistProjects()
            projectError = (original == nil && uncertainProjectCreate ? "创建未确认，请先在 Notion 核对，避免重复创建。" : "") + error.localizedDescription
            return false
        }
    }
    func mutate(_ action: () async throws -> Void) async {
        guard !busy else { return }; busy=true
        do { try await action(); message="已保存" } catch { message=error.localizedDescription; busy=false; return }
        busy=false; await refresh()
    }
    var today: LifeRow? { weights.first { String($0.date.prefix(10)) == LifeOSService.day() && $0.value != nil } }
    var yesterday: LifeRow? {
        let day=LifeOSService.day(Calendar.current.date(byAdding:.day,value:-1,to:Date())!)
        return weights.first { String($0.date.prefix(10)) == day && $0.value != nil }
    }
    @discardableResult
    func saveWeight(_ text: String) async -> Bool {
        guard !busy, !isSavingWeight else { return false }
        guard let value=Double(text.trimmingCharacters(in:.whitespacesAndNewlines).replacingOccurrences(of:",",with:".")),
              value.isFinite, value > 0, value <= 500 else {
            weightError="请输入有效的体重数值"; return false
        }
        weightError=nil; isSavingWeight=true; busy=true
        do {
            try await service.saveWeight(value,day:LifeOSService.day())
            weightSavedAt=Date(); message="已保存"
            reminderVisible = false
            isSavingWeight=false; busy=false
            await refresh()
            return true
        } catch {
            weightError=error.localizedDescription
            isSavingWeight=false; busy=false
            return false
        }
    }
    func saveReminderPreferences() {
        UserDefaults.standard.set(hour,forKey:"weightHour")
        UserDefaults.standard.set(minute,forKey:"weightMinute")
        UserDefaults.standard.set(reminderEnabled,forKey:"weightReminder")
        if !reminderEnabled { reminderVisible = false }
    }
    func configureReminder() async {
        saveReminderPreferences()
        if reminderEnabled {
            do {
                let allowed=try await UNUserNotificationCenter.current().requestAuthorization(options:[.alert,.sound])
                notificationAllowed=allowed
                if !allowed { message="系统通知未获授权，将使用主窗口内提醒。" }
            } catch { message="系统通知不可用，将使用主窗口内提醒。" }
        }
    }
    func checkReminder() async {
        let day = LifeOSService.day()
        if today != nil || !reminderEnabled {
            reminderVisible = false
            return
        }
        guard WeightReminderPolicy.shouldRemind(now:Date(),hour:hour,minute:minute,
                                               enabled:reminderEnabled,authorized:true,
                                               hasRecordToday:today != nil,lastReminderDay:lastReminderDay) else { return }
        // A successful sync immediately precedes this check.
        let content = UNMutableNotificationContent()
        content.title = "记录今日体重"
        content.body = "在 Luma 的体重页录入今天的记录。"
        content.sound = .default
        reminderVisible = true
        if notificationAllowed {
            do {
                let request = UNNotificationRequest(identifier: "weight-\(day)", content: content, trigger: nil)
                try await UNUserNotificationCenter.current().add(request)
            } catch {
                NSSound(named: NSSound.Name("Glass"))?.play()
            }
        } else {
            NSSound(named: NSSound.Name("Glass"))?.play()
        }
        lastReminderDay = day
        UserDefaults.standard.set(day, forKey: "weightLastReminder")
    }
}

@MainActor
final class LifeOSNotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        if response.actionIdentifier == UNNotificationDefaultActionIdentifier,
           response.notification.request.identifier.hasPrefix("weight-") {
            Task { @MainActor in AppCoordinator.current?.showWeight() }
        }
        completionHandler()
    }
}
