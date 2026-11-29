import Foundation

struct ShellResult {
    let code: Int32
    let out: String
    let err: String

    var message: String {
        let text = (err.isEmpty ? out : err).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? "退出码 \(code)" : text
    }
}

enum Shell {
    static func run(_ executable: String, _ arguments: [String]) async -> ShellResult {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executable)
                process.arguments = arguments
                let outPipe = Pipe()
                let errPipe = Pipe()
                process.standardOutput = outPipe
                process.standardError = errPipe
                do {
                    try process.run()
                } catch {
                    continuation.resume(returning: ShellResult(code: -1, out: "", err: error.localizedDescription))
                    return
                }
                let out = outPipe.fileHandleForReading.readDataToEndOfFile()
                let err = errPipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                continuation.resume(returning: ShellResult(
                    code: process.terminationStatus,
                    out: String(decoding: out, as: UTF8.self),
                    err: String(decoding: err, as: UTF8.self)
                ))
            }
        }
    }
}

struct ServiceInfo {
    var pid: Int?
    var lastExit: Int
}

/// 对 `launchctl` 的最小封装，只操作当前用户的 gui 域。
enum Launchd {
    private static let launchctl = "/bin/launchctl"
    private static var domain: String { "gui/\(getuid())" }

    /// 一次 `launchctl list` 取回本面板所有已加载的服务。
    static func loadedServices() async -> [String: ServiceInfo] {
        let result = await Shell.run(launchctl, ["list"])
        var services: [String: ServiceInfo] = [:]
        for line in result.out.split(separator: "\n") {
            let columns = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard columns.count == 3 else { continue }
            let label = String(columns[2])
            guard label.hasPrefix(Paths.labelPrefix) else { continue }
            services[label] = ServiceInfo(pid: Int(columns[0]), lastExit: Int(columns[1]) ?? 0)
        }
        return services
    }

    static func bootstrap(_ plist: URL) async -> ShellResult {
        await Shell.run(launchctl, ["bootstrap", domain, plist.path])
    }

    static func bootout(_ label: String) async -> ShellResult {
        await Shell.run(launchctl, ["bootout", "\(domain)/\(label)"])
    }

    /// 等服务从 launchd 里消失；bootout 在进程还没退出时会先返回。
    static func waitUntilUnloaded(_ label: String, timeout: TimeInterval) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if await loadedServices()[label] == nil { return true }
            try? await Task.sleep(for: .milliseconds(250))
        }
        return await loadedServices()[label] == nil
    }
}

enum AgentPlist {
    /// 进程收到 SIGTERM 后多久仍未退出就被强杀（秒）。
    static let exitTimeout = 10

    static func dictionary(for task: TaskItem) -> [String: Any] {
        var plist: [String: Any] = [
            "Label": task.label,
            // 文件只在“需要运行”时才存在或被加载，所以加载即运行。
            "RunAtLoad": true,
            "AssociatedBundleIdentifiers": [Paths.bundleID],
        ]
        switch task.kind {
        case .command:
            // 登录 shell 会读 ~/.zprofile，Homebrew 等工具的 PATH 才可用。
            plist["ProgramArguments"] = ["/bin/zsh", "-lc", task.command]
            plist["StandardOutPath"] = Paths.stdoutLog(task).path
            plist["StandardErrorPath"] = Paths.stderrLog(task).path
            plist["ExitTimeOut"] = exitTimeout
            if task.keepAlive { plist["KeepAlive"] = true }
            if !task.workingDirectory.isEmpty {
                plist["WorkingDirectory"] = (task.workingDirectory as NSString).expandingTildeInPath
            }
            if !task.environment.isEmpty { plist["EnvironmentVariables"] = task.environment }
        case .app:
            plist["ProgramArguments"] = ["/usr/bin/open", "-a", task.appPath]
        }
        return plist
    }

    static func write(_ task: TaskItem, to url: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try PropertyListSerialization.data(
            fromPropertyList: dictionary(for: task), format: .xml, options: 0)
        try data.write(to: url, options: .atomic)
    }

    /// 让磁盘上的 plist 与任务配置一致。
    static func sync(_ task: TaskItem) throws {
        let fm = FileManager.default
        if task.kind == .command {
            try fm.createDirectory(at: Paths.logsDir, withIntermediateDirectories: true)
            try write(task, to: Paths.runtimePlist(task))
        } else {
            try? fm.removeItem(at: Paths.runtimePlist(task))
        }
        if task.runAtLogin {
            try write(task, to: Paths.loginPlist(task))
        } else {
            try? fm.removeItem(at: Paths.loginPlist(task))
        }
    }

    static func removeAll(_ task: TaskItem) {
        let fm = FileManager.default
        for url in [Paths.runtimePlist(task), Paths.loginPlist(task), Paths.stdoutLog(task), Paths.stderrLog(task)] {
            try? fm.removeItem(at: url)
        }
    }
}
