import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct EditorDraft: Identifiable {
    let task: TaskItem
    let isNew: Bool
    var id: String { task.id }
}

struct TaskEditor: View {
    @Environment(\.dismiss) private var dismiss
    let isNew: Bool
    let onSave: (TaskItem) -> Void
    @State private var task: TaskItem
    @State private var environmentText: String

    init(draft: EditorDraft, onSave: @escaping (TaskItem) -> Void) {
        isNew = draft.isNew
        self.onSave = onSave
        _task = State(initialValue: draft.task)
        _environmentText = State(initialValue: Self.text(from: draft.task.environment))
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    TextField("名称", text: $task.name, prompt: Text("必填，例如“本地代理”"))
                    Picker("类型", selection: $task.kind) {
                        ForEach(TaskKind.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    // 类型决定任务由谁托管，建好之后不再改。
                    .disabled(!isNew)
                }

                if task.kind == .command {
                    Section {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("命令")
                            TextEditor(text: $task.command)
                                .font(.system(.body, design: .monospaced))
                                .multilineTextAlignment(.leading)
                                .frame(height: 64)
                                .overlay(RoundedRectangle(cornerRadius: 4).stroke(.quaternary))
                        }
                        LabeledContent("工作目录") {
                            HStack {
                                TextField("工作目录", text: $task.workingDirectory, prompt: Text("可选"))
                                    .labelsHidden()
                                Button("选择…") { chooseDirectory() }
                            }
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            Text("环境变量")
                            TextEditor(text: $environmentText)
                                .font(.system(.body, design: .monospaced))
                                .multilineTextAlignment(.leading)
                                .frame(height: 48)
                                .overlay(RoundedRectangle(cornerRadius: 4).stroke(.quaternary))
                        }
                    } footer: {
                        Text("命令要在前台运行，不要自己转后台（如 nohup … &）。由登录 shell（zsh -lc）执行，会读取 ~/.zprofile。环境变量每行一个 KEY=VALUE。")
                    }
                } else {
                    Section {
                        LabeledContent("应用") {
                            HStack {
                                Text(task.appPath.isEmpty ? "未选择" : task.appPath)
                                    .foregroundStyle(task.appPath.isEmpty ? .secondary : .primary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Button("选择…") { chooseApp() }
                            }
                        }
                    }
                }

                Section {
                    Toggle("登录时自动启动", isOn: $task.runAtLogin)
                    if task.kind == .command {
                        Toggle("退出后自动重启", isOn: $task.keepAlive)
                    }
                } footer: {
                    if task.kind == .command {
                        Text("“退出后自动重启”适合常驻服务；只跑一次的脚本不要打开。")
                    }
                }
            }
            .formStyle(.grouped)

            Divider()
            HStack {
                // 按钮不可点时说明还缺什么。
                if let missing = task.missingField {
                    Label(missing, systemImage: "exclamationmark.circle")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("取消", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(isNew ? "添加" : "保存") {
                    var saved = task
                    saved.name = saved.name.trimmingCharacters(in: .whitespaces)
                    saved.command = saved.command.trimmingCharacters(in: .whitespacesAndNewlines)
                    saved.workingDirectory = saved.workingDirectory.trimmingCharacters(in: .whitespaces)
                    saved.environment = Self.environment(from: environmentText)
                    if saved.kind == .app { saved.keepAlive = false }
                    onSave(saved)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!task.isValid)
            }
            .padding(12)
        }
        .frame(width: 520)
        // 按内容定高，避免表单在弹窗里被压矮后需要滚动才能看全。
        .fixedSize(horizontal: false, vertical: true)
    }

    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        task.appPath = url.path
        if task.name.isEmpty {
            task.name = FileManager.default.displayName(atPath: url.path)
                .replacingOccurrences(of: ".app", with: "")
        }
    }

    private func chooseDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        task.workingDirectory = url.path
    }

    static func text(from environment: [String: String]) -> String {
        environment.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "\n")
    }

    static func environment(from text: String) -> [String: String] {
        var result: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            guard let separator = line.firstIndex(of: "=") else { continue }
            let key = line[..<separator].trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty else { continue }
            result[key] = String(line[line.index(after: separator)...])
        }
        return result
    }
}

struct LogView: View {
    @Environment(\.dismiss) private var dismiss
    let task: TaskItem
    @State private var stream = Stream.stdout
    @State private var text = ""

    enum Stream: String, CaseIterable, Identifiable {
        case stdout = "标准输出"
        case stderr = "标准错误"
        var id: String { rawValue }
    }

    private var url: URL { stream == .stdout ? Paths.stdoutLog(task) : Paths.stderrLog(task) }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(task.name)
                    .font(.headline)
                Spacer()
                Picker("输出", selection: $stream) {
                    ForEach(Stream.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            .padding(12)
            Divider()

            ScrollView {
                Text(text.isEmpty ? "（暂无输出）" : text)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(text.isEmpty ? .secondary : .primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            .defaultScrollAnchor(.bottom)
            .background(.background)

            Divider()
            HStack {
                Button("在访达中显示") {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                }
                .disabled(!FileManager.default.fileExists(atPath: url.path))
                Button("清空") {
                    try? Data().write(to: url)
                    text = ""
                }
                Spacer()
                Button("关闭") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(12)
        }
        .frame(width: 680, height: 440)
        // 打开期间每秒重读一次，切换输出流时重新开始。
        .task(id: stream) {
            while !Task.isCancelled {
                let latest = Self.tail(of: url)
                if latest != text { text = latest }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    /// 只读文件末尾，避免大日志拖慢界面。
    static func tail(of url: URL, limit: UInt64 = 64 * 1024) -> String {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return "" }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        let offset = size > limit ? size - limit : 0
        try? handle.seek(toOffset: offset)
        let data = (try? handle.readToEnd()) ?? Data()
        var text = String(decoding: data, as: UTF8.self)
        // 截断处可能落在一行中间，丢掉这半行。
        if offset > 0, let newline = text.firstIndex(of: "\n") {
            text = String(text[text.index(after: newline)...])
        }
        return text
    }
}
