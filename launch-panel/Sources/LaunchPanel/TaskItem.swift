import Foundation

enum TaskKind: String, Codable, CaseIterable, Identifiable {
    case command
    case app

    var id: String { rawValue }
    var title: String { self == .command ? "命令" : "应用" }
}

/// 面板里的一个任务。`tasks.json` 是唯一的配置来源，launchd 的 plist 都由它生成。
struct TaskItem: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var kind: TaskKind
    /// kind == .command 时的 shell 命令行，交给 `zsh -lc` 执行。
    var command: String
    /// kind == .app 时的 .app 路径。
    var appPath: String
    var workingDirectory: String
    var environment: [String: String]
    var runAtLogin: Bool
    /// 进程退出后由 launchd 重新拉起，只对命令有效。
    var keepAlive: Bool

    init(
        id: String = TaskItem.newID(),
        name: String = "",
        kind: TaskKind = .command,
        command: String = "",
        appPath: String = "",
        workingDirectory: String = "",
        environment: [String: String] = [:],
        runAtLogin: Bool = false,
        keepAlive: Bool = false
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.command = command
        self.appPath = appPath
        self.workingDirectory = workingDirectory
        self.environment = environment
        self.runAtLogin = runAtLogin
        self.keepAlive = keepAlive
    }

    // 手工编辑 tasks.json 时允许省略可选字段。
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        kind = try c.decodeIfPresent(TaskKind.self, forKey: .kind) ?? .command
        command = try c.decodeIfPresent(String.self, forKey: .command) ?? ""
        appPath = try c.decodeIfPresent(String.self, forKey: .appPath) ?? ""
        workingDirectory = try c.decodeIfPresent(String.self, forKey: .workingDirectory) ?? ""
        environment = try c.decodeIfPresent([String: String].self, forKey: .environment) ?? [:]
        runAtLogin = try c.decodeIfPresent(Bool.self, forKey: .runAtLogin) ?? false
        keepAlive = try c.decodeIfPresent(Bool.self, forKey: .keepAlive) ?? false
    }

    static func newID() -> String {
        String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8)).lowercased()
    }

    var label: String { Paths.labelPrefix + id }
    var summary: String { kind == .command ? command : appPath }

    /// 还缺什么才能保存；齐了返回 nil。
    var missingField: String? {
        if name.trimmingCharacters(in: .whitespaces).isEmpty { return "请填写名称" }
        switch kind {
        case .command:
            return command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "请填写命令" : nil
        case .app:
            return appPath.isEmpty ? "请选择应用" : nil
        }
    }

    var isValid: Bool { missingField == nil }
}

enum RunState: Equatable {
    case running(pid: Int?)
    /// 已被 launchd 加载但当前没有进程，且上次正常结束。
    case finished
    case failed(code: Int)
    case stopped

    var isRunning: Bool {
        if case .running = self { return true }
        return false
    }

    var text: String {
        switch self {
        case .running(let pid): return pid.map { "运行中 · PID \($0)" } ?? "运行中"
        case .finished: return "已结束"
        case .failed(let code): return code < 0 ? "被信号 \(-code) 终止" : "异常退出 · 退出码 \(code)"
        case .stopped: return "未运行"
        }
    }
}

enum Paths {
    static let bundleID = "local.launchpanel"
    static let labelPrefix = "local.launchpanel.task."

    static var home: URL { FileManager.default.homeDirectoryForCurrentUser }
    static var supportDir: URL { home.appending(path: "Library/Application Support/LaunchPanel") }
    static var tasksFile: URL { supportDir.appending(path: "tasks.json") }
    /// 面板启动任务时使用的 plist，不放进 LaunchAgents，所以不会被登录流程加载。
    static var runtimeAgentsDir: URL { supportDir.appending(path: "agents") }
    /// 只有打开“登录自启”的任务才在这里有一份 plist。
    static var loginAgentsDir: URL { home.appending(path: "Library/LaunchAgents") }
    static var logsDir: URL { home.appending(path: "Library/Logs/LaunchPanel") }

    static func runtimePlist(_ task: TaskItem) -> URL { runtimeAgentsDir.appending(path: task.label + ".plist") }
    static func loginPlist(_ task: TaskItem) -> URL { loginAgentsDir.appending(path: task.label + ".plist") }
    static func stdoutLog(_ task: TaskItem) -> URL { logsDir.appending(path: task.id + ".out.log") }
    static func stderrLog(_ task: TaskItem) -> URL { logsDir.appending(path: task.id + ".err.log") }
}
