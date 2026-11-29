import AppKit
import SwiftUI

/// 开发用：把界面离屏渲染成 PNG，用来在不能截屏的环境里检查布局。
/// 用法：LaunchPanel snapshot <输出目录>
@MainActor
enum Snapshot {
    static func main(_ arguments: [String]) -> Never {
        guard let directory = arguments.first else {
            print("用法：LaunchPanel snapshot <输出目录>")
            exit(2)
        }
        let output = URL(fileURLWithPath: directory)
        try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        NSApplication.shared.setActivationPolicy(.prohibited)

        let store = TaskStore(polling: false)
        let noop: (TaskItem) -> Void = { _ in }
        let commandOnly = TaskItem(command: "python3 -m http.server 8000")
        let filled = TaskItem(name: "本地文件服务", command: "python3 -m http.server 8000")
        let appTask = TaskItem(name: "计算器", kind: .app, appPath: "/System/Applications/Calculator.app")

        render(TaskEditor(draft: EditorDraft(task: TaskItem(), isNew: true), onSave: noop),
               size: nil, to: output.appending(path: "editor-empty.png"))
        render(TaskEditor(draft: EditorDraft(task: commandOnly, isNew: true), onSave: noop),
               size: nil, to: output.appending(path: "editor-command-only.png"))
        render(TaskEditor(draft: EditorDraft(task: filled, isNew: true), onSave: noop),
               size: nil, to: output.appending(path: "editor-filled.png"))
        render(TaskEditor(draft: EditorDraft(task: appTask, isNew: false), onSave: noop),
               size: nil, to: output.appending(path: "editor-app.png"))
        render(MainView().environment(store),
               size: CGSize(width: 760, height: 480), to: output.appending(path: "main.png"))
        exit(0)
    }

    private static func render<V: View>(_ view: V, size: CGSize?, to url: URL) {
        let host = NSHostingView(rootView: view)
        let fitting = host.fittingSize
        let target = size ?? fitting
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: target),
            styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        host.frame = NSRect(origin: .zero, size: target)
        host.layoutSubtreeIfNeeded()
        // 给 SwiftUI 留出完成异步布局的时间。
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        print("\(url.lastPathComponent)\tfitting=\(Int(fitting.width))x\(Int(fitting.height))\trendered=\(Int(target.width))x\(Int(target.height))")
    }
}
