import AppKit
import Observation
import SwiftUI

struct PanelError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// 任务清单、运行状态和所有启停操作。界面和命令行都只通过它工作。
@MainActor
@Observable
final class TaskStore {
    private(set) var tasks: [TaskItem] = []
    private(set) var states: [String: RunState] = [:]
    /// 正在执行启动或停止的任务。
    private(set) var busy: Set<String> = []
    /// 运行期间改过配置、要重启才生效的任务。
    private(set) var needsRestart: Set<String> = []
    var lastError: String?
    /// 面板自身是否随登录启动。
    private(set) var panelStartsAtLogin = LoginItem.isEnabled

    func setPanelStartsAtLogin(_ enabled: Bool) {
        do {
            try LoginItem.set(enabled)
        } catch {
            lastError = "设置登录时启动面板失败：\(error.localizedDescription)"
        }
        panelStartsAtLogin = LoginItem.isEnabled
        if enabled, !panelStartsAtLogin, lastError == nil {
            lastError = "登录项状态：\(LoginItem.statusText)"
        }
    }

    @ObservationIgnored private var loadedModification: Date?
    @ObservationIgnored private var poller: Task<Void, Never>?

    init(polling: Bool) {
        load()
        guard polling else { return }
        poller = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    // MARK: 查询

    func task(_ id: String) -> TaskItem? { tasks.first { $0.id == id } }
    func state(_ id: String) -> RunState { states[id] ?? .stopped }

    // MARK: 持久化

    private func modification(of url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    private func load() {
        let url = Paths.tasksFile
        loadedModification = modification(of: url)
        guard let data = try? Data(contentsOf: url) else {
            tasks = []
            return
        }
        do {
            tasks = try JSONDecoder().decode([TaskItem].self, from: data)
        } catch {
            // 留一份原件，避免之后保存时把读不懂的内容覆盖掉。
            let backup = url.appendingPathExtension("bad")
            try? FileManager.default.removeItem(at: backup)
            try? FileManager.default.copyItem(at: url, to: backup)
            lastError = "读取 tasks.json 失败，原文件已另存为 tasks.json.bad：\(error.localizedDescription)"
        }
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: Paths.supportDir, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            try encoder.encode(tasks).write(to: Paths.tasksFile, options: .atomic)
            loadedModification = modification(of: Paths.tasksFile)
        } catch {
            lastError = "保存 tasks.json 失败：\(error.localizedDescription)"
        }
    }

    private func syncPlist(_ task: TaskItem) {
        do {
            try AgentPlist.sync(task)
        } catch {
            lastError = "\(task.name)：写入 launchd 配置失败：\(error.localizedDescription)"
        }
    }

    // MARK: 状态

    /// 某个应用当前在运行的实例。每次都向系统重新查询，不依赖需要事件循环才更新的缓存，
    /// 这样命令行模式下结果也是新的。
    private func runningInstances(of appPath: String) -> [NSRunningApplication] {
        let path = URL(fileURLWithPath: appPath).standardizedFileURL.path
        if let bundleID = Bundle(path: path)?.bundleIdentifier {
            return NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        }
        return NSWorkspace.shared.runningApplications.filter {
            $0.bundleURL?.standardizedFileURL.path == path
        }
    }

    func refresh() async {
        // 命令行或手工改过 tasks.json 时跟上。
        if modification(of: Paths.tasksFile) != loadedModification { load() }
        // 用户可能在系统设置里开关过登录项。
        let loginItem = LoginItem.isEnabled
        if loginItem != panelStartsAtLogin { panelStartsAtLogin = loginItem }

        let services = await Launchd.loadedServices()
        var next: [String: RunState] = [:]
        for task in tasks {
            switch task.kind {
            case .app:
                next[task.id] = runningInstances(of: task.appPath).isEmpty ? .stopped : .running(pid: nil)
            case .command:
                guard let service = services[task.label] else {
                    next[task.id] = .stopped
                    continue
                }
                if let pid = service.pid {
                    next[task.id] = .running(pid: pid)
                } else {
                    next[task.id] = service.lastExit == 0 ? .finished : .failed(code: service.lastExit)
                }
            }
        }
        if next != states { states = next }
    }

    // MARK: 启停

    func start(_ id: String) async {
        guard let task = task(id), !busy.contains(id) else { return }
        busy.insert(id)
        defer { busy.remove(id) }
        do {
            try AgentPlist.sync(task)
            switch task.kind {
            case .app:
                let url = URL(fileURLWithPath: task.appPath)
                guard FileManager.default.fileExists(atPath: url.path) else {
                    throw PanelError("找不到应用 \(task.appPath)")
                }
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                    NSWorkspace.shared.openApplication(
                        at: url, configuration: NSWorkspace.OpenConfiguration()
                    ) { _, error in
                        if let error {
                            continuation.resume(throwing: error)
                        } else {
                            continuation.resume()
                        }
                    }
                }
            case .command:
                if let service = await Launchd.loadedServices()[task.label] {
                    if service.pid != nil {
                        await refresh()
                        return
                    }
                    // 已加载但没在跑（比如上次跑完了）：卸掉再按最新配置加载。
                    try await unload(task)
                }
                let result = await Launchd.bootstrap(Paths.runtimePlist(task))
                guard result.code == 0 else { throw PanelError("启动失败：\(result.message)") }
            }
            needsRestart.remove(id)
        } catch {
            lastError = "\(task.name)：\(error.localizedDescription)"
        }
        await refresh()
    }

    func stop(_ id: String) async {
        guard let task = task(id), !busy.contains(id) else { return }
        busy.insert(id)
        defer { busy.remove(id) }
        do {
            switch task.kind {
            case .app:
                runningInstances(of: task.appPath).forEach { $0.terminate() }
                // 应用可能弹“是否保存”，最多等 5 秒，之后交给轮询更新状态。
                for _ in 0..<20 {
                    if runningInstances(of: task.appPath).isEmpty { break }
                    try? await Task.sleep(for: .milliseconds(250))
                }
            case .command:
                try await unload(task)
            }
            needsRestart.remove(id)
        } catch {
            lastError = "\(task.name)：\(error.localizedDescription)"
        }
        await refresh()
    }

    func restart(_ id: String) async {
        await stop(id)
        await start(id)
    }

    /// 把命令任务从 launchd 卸载；launchd 会先发 SIGTERM，超时后强杀。
    private func unload(_ task: TaskItem) async throws {
        guard await Launchd.loadedServices()[task.label] != nil else { return }
        let result = await Launchd.bootout(task.label)
        let gone = await Launchd.waitUntilUnloaded(
            task.label, timeout: TimeInterval(AgentPlist.exitTimeout + 5))
        if !gone { throw PanelError("停止失败：\(result.message)") }
    }

    // MARK: 增删改

    func add(_ task: TaskItem) {
        tasks.append(task)
        save()
        syncPlist(task)
    }

    func update(_ task: TaskItem) {
        guard let index = tasks.firstIndex(where: { $0.id == task.id }) else { return }
        let old = tasks[index]
        tasks[index] = task
        save()
        syncPlist(task)
        if task.kind == .command, state(task.id).isRunning, affectsProcess(old, task) {
            needsRestart.insert(task.id)
        }
    }

    /// 名称和登录自启不影响已经在跑的进程，其余改动都要重启才生效。
    private func affectsProcess(_ old: TaskItem, _ new: TaskItem) -> Bool {
        var a = old, b = new
        a.name = ""; b.name = ""
        a.runAtLogin = false; b.runAtLogin = false
        return a != b
    }

    func setRunAtLogin(_ id: String, _ on: Bool) {
        guard var task = task(id), task.runAtLogin != on else { return }
        task.runAtLogin = on
        update(task)
    }

    /// 删除任务。命令任务会先被停止；应用任务只删条目，不退出应用。
    func remove(_ id: String) async {
        guard let task = task(id), !busy.contains(id) else { return }
        busy.insert(id)
        defer { busy.remove(id) }
        if task.kind == .command {
            do {
                try await unload(task)
            } catch {
                lastError = "\(task.name)：\(error.localizedDescription)，任务未删除"
                return
            }
        }
        tasks.removeAll { $0.id == id }
        save()
        AgentPlist.removeAll(task)
        states[id] = nil
        needsRestart.remove(id)
    }

    func move(from source: IndexSet, to destination: Int) {
        tasks.move(fromOffsets: source, toOffset: destination)
        save()
    }
}
