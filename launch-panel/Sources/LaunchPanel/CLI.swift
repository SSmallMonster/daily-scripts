import Foundation

/// `LaunchPanel cli ...`：和界面共用同一套逻辑，方便脚本调用。
@MainActor
enum CLI {
    static let usage = """
    用法：LaunchPanel cli <命令>

      list                              列出任务和运行状态
      add --name 名称 --command 命令     新增命令任务
          [--cwd 目录] [--login] [--keep-alive]
      add --name 名称 --app 应用路径     新增应用任务
          [--login]
      start   <id 或名称>               启动
      stop    <id 或名称>               停止
      restart <id 或名称>               重启
      remove  <id 或名称>               删除（命令任务会先停止）
      login-item [on|off]               查看或设置面板自身是否随登录启动
    """

    static func main(_ arguments: [String]) -> Never {
        Task { @MainActor in
            exit(await run(arguments))
        }
        dispatchMain()
    }

    private static func run(_ arguments: [String]) async -> Int32 {
        let store = TaskStore(polling: false)
        guard let command = arguments.first else {
            print(usage)
            return 2
        }
        let rest = Array(arguments.dropFirst())

        switch command {
        case "list":
            await store.refresh()
            for task in store.tasks {
                let flags = [task.runAtLogin ? "登录自启" : nil, task.keepAlive ? "自动重启" : nil]
                    .compactMap { $0 }.joined(separator: ",")
                print([task.id, store.state(task.id).text, flags.isEmpty ? "-" : flags, task.name, task.summary]
                    .joined(separator: "\t"))
            }
        case "add":
            guard let task = parseAdd(rest) else {
                print(usage)
                return 2
            }
            store.add(task)
            if store.lastError == nil { print(task.id) }
        case "start", "stop", "restart", "remove":
            guard let key = rest.first,
                  let task = store.tasks.first(where: { $0.id == key }) ?? store.tasks.first(where: { $0.name == key })
            else {
                print("找不到任务：\(rest.first ?? "")")
                return 1
            }
            switch command {
            case "start": await store.start(task.id)
            case "stop": await store.stop(task.id)
            case "restart": await store.restart(task.id)
            default: await store.remove(task.id)
            }
            if store.lastError == nil, command != "remove" {
                print("\(task.name)：\(store.state(task.id).text)")
            }
        case "login-item":
            switch rest.first {
            case "on": store.setPanelStartsAtLogin(true)
            case "off": store.setPanelStartsAtLogin(false)
            case nil: break
            default:
                print(usage)
                return 2
            }
            if store.lastError == nil { print("登录时启动面板：\(LoginItem.statusText)") }
        default:
            print(usage)
            return 2
        }

        if let error = store.lastError {
            FileHandle.standardError.write(Data((error + "\n").utf8))
            return 1
        }
        return 0
    }

    private static func parseAdd(_ arguments: [String]) -> TaskItem? {
        var task = TaskItem()
        var index = 0
        func value() -> String? {
            index += 1
            return index < arguments.count ? arguments[index] : nil
        }
        while index < arguments.count {
            switch arguments[index] {
            case "--name":
                guard let v = value() else { return nil }
                task.name = v
            case "--command":
                guard let v = value() else { return nil }
                task.kind = .command
                task.command = v
            case "--app":
                guard let v = value() else { return nil }
                task.kind = .app
                task.appPath = v
            case "--cwd":
                guard let v = value() else { return nil }
                task.workingDirectory = v
            case "--login":
                task.runAtLogin = true
            case "--keep-alive":
                task.keepAlive = true
            default:
                return nil
            }
            index += 1
        }
        if task.kind == .app { task.keepAlive = false }
        return task.isValid ? task : nil
    }
}
