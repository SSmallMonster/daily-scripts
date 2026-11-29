import AppKit
import ServiceManagement
import SwiftUI

@main
enum Entry {
    @MainActor
    static func main() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        if arguments.first == "cli" {
            CLI.main(Array(arguments.dropFirst()))
        } else if arguments.first == "snapshot" {
            Snapshot.main(Array(arguments.dropFirst()))
        } else {
            LaunchPanelApp.main()
        }
    }
}

struct LaunchPanelApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var store = TaskStore(polling: true)

    var body: some Scene {
        Window("启动面板", id: "main") {
            MainView()
                .environment(store)
        }
        .defaultSize(width: 760, height: 480)

        MenuBarExtra {
            MenuBarContent()
                .environment(store)
        } label: {
            Image(nsImage: Self.menuBarIcon)
        }
    }

    /// 菜单栏图标。系统默认给 SF Symbol 的是 16pt，这里放大到 21pt（菜单栏高 24pt）。
    private static let menuBarIcon: NSImage = {
        let configuration = NSImage.SymbolConfiguration(pointSize: 17, weight: .medium)
        let image = NSImage(systemSymbolName: "bolt.circle", accessibilityDescription: "启动面板")?
            .withSymbolConfiguration(configuration) ?? NSImage()
        // 模板图像会跟随菜单栏的深浅色自动变色。
        image.isTemplate = true
        return image
    }()
}

/// 面板自身的登录项：由系统在登录后打开本应用。
enum LoginItem {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    static func set(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }

    static var statusText: String {
        switch SMAppService.mainApp.status {
        case .enabled: return "已开启"
        case .notRegistered, .notFound: return "未开启"
        case .requiresApproval: return "已注册，但在“系统设置 → 通用 → 登录项”里被关闭"
        @unknown default: return "未知"
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// 随登录自启，或带 `--background` 启动时，只留菜单栏图标，不弹主窗口。
    func applicationDidFinishLaunching(_ notification: Notification) {
        scheduleDebugClose()
        if Self.launchedAsLoginItem || CommandLine.arguments.contains("--background") {
            closeMainWindowOnceShown(attemptsLeft: 60)
        } else {
            // 没有程序坞图标的应用启动后不会自动成为前台，手动打开时把主窗口带到前面。
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// 面板已在运行时再次打开应用：让系统重新显示主窗口，并带到前面。
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        return true
    }

    /// 开发用：设了 LAUNCHPANEL_DEBUG_CLOSE_AFTER=秒数 时，到点像用户点关闭按钮一样关掉主窗口，
    /// 用来在不能操作界面的环境里验证关窗后的行为。
    private func scheduleDebugClose() {
        guard let value = ProcessInfo.processInfo.environment["LAUNCHPANEL_DEBUG_CLOSE_AFTER"],
              let delay = TimeInterval(value) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            for window in NSApp.windows where window.styleMask.contains(.titled) && window.isVisible {
                window.performClose(nil)
            }
        }
    }

    /// SwiftUI 在启动完成之后才把主窗口显示出来，所以要等它出现再关（最多等 3 秒）。
    private func closeMainWindowOnceShown(attemptsLeft: Int) {
        let shown = NSApp.windows.filter { $0.styleMask.contains(.titled) && $0.isVisible }
        if !shown.isEmpty {
            shown.forEach { $0.close() }
            return
        }
        guard attemptsLeft > 0 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            self?.closeMainWindowOnceShown(attemptsLeft: attemptsLeft - 1)
        }
    }

    private static var launchedAsLoginItem: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventID == AEEventID(kAEOpenApplication)
        else { return false }
        return event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue
            == OSType(keyAELaunchedAsLogInItem)
    }
}

struct MenuBarContent: View {
    @Environment(TaskStore.self) private var store
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if store.tasks.isEmpty {
            Text("还没有任务")
        }
        // 勾选表示正在运行，点一下在启动和停止之间切换。
        ForEach(store.tasks) { task in
            Toggle(task.name, isOn: Binding(
                get: { store.state(task.id).isRunning },
                set: { on in
                    Task { on ? await store.start(task.id) : await store.stop(task.id) }
                }
            ))
            .disabled(store.busy.contains(task.id))
        }
        Divider()
        Button("打开主窗口") {
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
        }
        Toggle("登录时启动面板", isOn: Binding(
            get: { store.panelStartsAtLogin },
            set: { store.setPanelStartsAtLogin($0) }
        ))
        Divider()
        Button("退出启动面板") {
            NSApp.terminate(nil)
        }
        .keyboardShortcut("q")
    }
}
