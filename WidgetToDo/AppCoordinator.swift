import AppKit
import Network
import SwiftUI
import UserNotifications

@MainActor
final class AppCoordinator {
    static var current: AppCoordinator?
    let lifeOSModel = LifeOSModel()
    private let notificationDelegate: LifeOSNotificationDelegate
    private let settingsStore: SettingsStore
    private let rootViewModel: RootViewModel
    private let floatingWindowManager: FloatingWindowManager
    private let statusBarController: StatusBarController
    private let repository: NotionRepository
    private let mutationSyncScheduler: MutationSyncScheduler
    private let networkPathMonitor = NWPathMonitor()

    init() throws {
        let tokenStore = KeychainTokenStore()
        let settingsStore = try SettingsStore()
        self.settingsStore = settingsStore
        let cache = try SQLiteCache()
        let client = NotionClient()
        let repository = NotionRepository(
            tokenStore: tokenStore,
            settingsStore: settingsStore,
            cache: cache,
            notionClient: client
        )
        self.repository = repository

        rootViewModel = RootViewModel(repository: repository, lifeOSModel:lifeOSModel) { url in
            Self.openInNotion(url)
        }
        floatingWindowManager = FloatingWindowManager(rootView: ContentView(rootViewModel: rootViewModel), closeOtherWindows:false)
        rootViewModel.windowManager = floatingWindowManager
        floatingWindowManager.onFrameChanged = { [weak rootViewModel] _ in
            Task { @MainActor [weak rootViewModel] in
                await rootViewModel?.persistMiniModeState()
            }
        }
        statusBarController = StatusBarController(
            onToggle: { [weak floatingWindowManager] in
                guard let floatingWindowManager else { return }
                if floatingWindowManager.isVisible && NSApp.isActive {
                    floatingWindowManager.hide()
                } else {
                    NSApp.activate(ignoringOtherApps: true)
                    floatingWindowManager.show()
                }
            },
            onSettings: { [weak rootViewModel, weak floatingWindowManager] in
                rootViewModel?.openSettings()
                NSApp.activate(ignoringOtherApps: true)
                floatingWindowManager?.show()
            },
            onQuit: {
                NSApp.terminate(nil)
            },
            languageStore: rootViewModel.languageStore
        )

        // 待定变更自动重试：启动与网络恢复时触发；成功后刷新列表与日记同步状态。
        let viewModel = rootViewModel
        mutationSyncScheduler = MutationSyncScheduler {
            let result = await repository.drainPendingMutations()
            guard result.replayed > 0 else { return }
            // 只刷新任务列表与日记同步状态，不做整页 reload，避免打断正在输入的日记。
            Task { @MainActor in
                await viewModel.todoListViewModel.load()
                await viewModel.journalViewModel.refreshSyncStatus()
            }
        }
        notificationDelegate = LifeOSNotificationDelegate()
        Self.current=self
        UNUserNotificationCenter.current().delegate=notificationDelegate
        lifeOSModel.onProjectTaskScheduled = { [weak rootViewModel] row in
            await rootViewModel?.todoListViewModel.acceptScheduledProjectTask(row)
        }
        lifeOSModel.onRefresh = { [weak rootViewModel] in
            guard let rootViewModel, rootViewModel.screen == .widget,
                  !rootViewModel.todoListViewModel.isSavingTaskEdit else { return }
            await rootViewModel.todoListViewModel.load()
        }
    }

    func show() {
        NSApp.activate(ignoringOtherApps: true)
        floatingWindowManager.show()
    }

    func showSettings() {
        rootViewModel.openSettings()
        show()
    }

    func showWeight() {
        rootViewModel.openWeight()
        show()
    }


    func start() {
        Task {
            // Map existing Life OS fields locally; never alter a Notion schema or create a Journal.
            do {
                let existing = try await settingsStore.load()
                let mapping = TaskDatabaseFieldMapping(title:"Name",date:"Date",done:"Done",priority:"Priority",
                    priorityOptions:[.init(name:"High",color:.red),.init(name:"Medium",color:.blue),.init(name:"Low",color:.green)])
                let configuration = AppSettings(tasksDatabaseID:LifeOSService.tasksDatabase,
                    journalDatabaseID:existing?.journalDatabaseID ?? "",
                    tasksPageURL:URL(string:"https://www.notion.so/" + LifeOSService.tasksDatabase.replacingOccurrences(of: "-", with: "")),
                    lastValidatedAt:Date(),hasPriorityField:true,tasksFieldMapping:mapping,
                    miniModeState:existing?.miniModeState ?? .default)
                try await settingsStore.save(configuration)
            } catch { lifeOSModel.message="本地配置保存失败：\(error.localizedDescription)" }
            let miniState = (try? await repository.loadMiniModeState()) ?? .default
            await rootViewModel.bootstrap()
            let hasValidConfiguration = rootViewModel.screen == .widget
            let effectiveState = MiniModeState(
                isMiniMode: hasValidConfiguration && miniState.isMiniMode,
                activeTab: miniState.activeTab,
                normalFrame: miniState.normalFrame
            )
            await MainActor.run {
                rootViewModel.applyMiniModeState(effectiveState)
                floatingWindowManager.show()
                statusBarController.install()
            }
            // 启动时重放上次会话遗留的待定变更；失败（离线等）等网络恢复再触发。
            await mutationSyncScheduler.requestDrain()
        }

        // 网络恢复时自动重试待定变更。
        networkPathMonitor.pathUpdateHandler = { [weak self] path in
            guard path.status == .satisfied else { return }
            Task { await self?.mutationSyncScheduler.requestDrain() }
        }
        networkPathMonitor.start(queue: DispatchQueue(label: "com.notionfloat.network-path-monitor", qos: .utility))
    }

    private static func openInNotion(_ url: URL) {
        let workspace = NSWorkspace.shared
        if url.host?.contains("notion.so") == true, var components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            components.scheme = "notion"
            if let appURL = components.url, workspace.urlForApplication(toOpen: appURL) != nil {
                workspace.open(appURL)
                return
            }
        }
        workspace.open(url)
    }
}
