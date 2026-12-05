import SwiftUI
import Combine
import AppKit
import UserNotifications
import ServiceManagement

@MainActor
final class LifeOSModel: ObservableObject {
    let service = LifeOSService()
    @Published var tasks: [LifeRow] = []
    @Published var projects: [LifeRow] = []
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
    init() {
        let dir = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("WidgetToDo-LifeOS")
        try? FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        cacheURL = dir.appendingPathComponent("snapshot.json")
        if let data = try? Data(contentsOf:cacheURL), let cache = try? JSONDecoder().decode([[LifeRow]].self,from:data), cache.count == 3 {
            tasks=cache[0]; projects=cache[1]; weights=cache[2]; message="显示本地缓存，等待同步。"
        }
        do { connected = try service.tokens.loadToken() != nil }
        catch { message = "钥匙串访问失败：\(error.localizedDescription)，请在设置中重新保存 Token。" }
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
            try await service.validate()
            connected=true
            await configureReminder()
            await refresh()
        } catch { message=error.localizedDescription; syncError=error.localizedDescription }
    }
    func refresh() async {
        guard connected, !busy else { return }
        busy=true; defer { busy=false }
        var errors: [String] = []
        var refreshed = 0
        var weightsFresh = false
        do { tasks = try await service.loadTasks(); refreshed += 1 }
        catch { errors.append("Tasks：\(error.localizedDescription)") }
        do { projects = try await service.loadProjects(); refreshed += 1 }
        catch { errors.append("Projects：\(error.localizedDescription)") }
        do { weights = try await service.loadWeights(); refreshed += 1; weightsFresh = true }
        catch { errors.append("体重：\(error.localizedDescription)") }
        if refreshed > 0 {
            lastSync = Date()
            if let data=try? JSONEncoder().encode([tasks,projects,weights]) { try? data.write(to:cacheURL,options:[.atomic,.completeFileProtection]) }
        }
        syncError = errors.isEmpty ? nil : errors.joined(separator:"；")
        message = errors.isEmpty ? "已同步至 Notion" : "保留未更新的数据；" + errors.joined(separator:"；")
        if weightsFresh { await checkReminder() }
        await onRefresh?()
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
