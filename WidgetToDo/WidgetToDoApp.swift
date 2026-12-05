import SwiftUI

@main
struct WidgetToDoApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @ObservedObject private var languageStore = LanguageStore.shared

    var body: some Scene {
        Settings {
            Text("请从菜单栏或主窗口右上角打开设置。")
                .padding(24).tint(WidgetTheme.accent)
        }
        .commands {
            CommandGroup(replacing:.appSettings) {
                Button("设置…") { AppCoordinator.current?.showSettings() }.keyboardShortcut(",")
            }
            CommandMenu("Life OS") {
                Button("打开主面板") { AppCoordinator.current?.show() }.keyboardShortcut("1")
                Button("打开体重") { AppCoordinator.current?.showWeight() }.keyboardShortcut("2")
                Button("打开设置") { AppCoordinator.current?.showSettings() }.keyboardShortcut("3")
            }
        }
    }
}
