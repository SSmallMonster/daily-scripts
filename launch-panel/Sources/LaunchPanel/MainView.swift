import SwiftUI

struct MainView: View {
    @Environment(TaskStore.self) private var store
    @State private var draft: EditorDraft?
    @State private var logTask: TaskItem?
    @State private var deleting: TaskItem?

    var body: some View {
        Group {
            if store.tasks.isEmpty {
                ContentUnavailableView {
                    Label("还没有任务", systemImage: "bolt.slash")
                } description: {
                    Text("把常用的命令或应用加进来，之后在这里一键启动。")
                } actions: {
                    Button("新建任务") { draft = EditorDraft(task: TaskItem(), isNew: true) }
                }
            } else {
                List {
                    ForEach(store.tasks) { task in
                        TaskRow(
                            task: task,
                            onEdit: { draft = EditorDraft(task: task, isNew: false) },
                            onLog: { logTask = task },
                            onDelete: { deleting = task }
                        )
                    }
                    .onMove { store.move(from: $0, to: $1) }
                }
            }
        }
        .frame(minWidth: 640, minHeight: 360)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                Divider()
                HStack {
                    Toggle("登录时启动面板", isOn: Binding(
                        get: { store.panelStartsAtLogin },
                        set: { store.setPanelStartsAtLogin($0) }
                    ))
                    .help("登录后自动打开面板，只显示菜单栏图标")
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
            .background(.bar)
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    draft = EditorDraft(task: TaskItem(), isNew: true)
                } label: {
                    Label("新建任务", systemImage: "plus")
                }
                .help("新建任务")
            }
        }
        .sheet(item: $draft) { draft in
            TaskEditor(draft: draft) { saved in
                if draft.isNew { store.add(saved) } else { store.update(saved) }
            }
        }
        .sheet(item: $logTask) { task in
            LogView(task: task)
        }
        .confirmationDialog(
            "删除“\(deleting?.name ?? "")”？",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            presenting: deleting
        ) { task in
            Button("删除", role: .destructive) {
                Task { await store.remove(task.id) }
            }
            Button("取消", role: .cancel) {}
        } message: { task in
            Text(task.kind == .command
                ? "正在运行的进程会被停止，任务的配置和日志一并删除。"
                : "只从面板移除，不会退出或卸载这个应用。")
        }
        .alert(
            "操作失败",
            isPresented: Binding(get: { store.lastError != nil }, set: { if !$0 { store.lastError = nil } })
        ) {
            Button("好") {}
        } message: {
            Text(store.lastError ?? "")
        }
    }
}

struct TaskRow: View {
    @Environment(TaskStore.self) private var store
    let task: TaskItem
    let onEdit: () -> Void
    let onLog: () -> Void
    let onDelete: () -> Void

    private var state: RunState { store.state(task.id) }
    private var isBusy: Bool { store.busy.contains(task.id) }

    private var statusColor: Color {
        switch state {
        case .running: return .green
        case .failed: return .red
        case .finished, .stopped: return .secondary.opacity(0.5)
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(statusColor)
                .frame(width: 10, height: 10)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(task.name)
                        .font(.headline)
                    if store.needsRestart.contains(task.id) {
                        Text("重启后生效")
                            .font(.caption)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(.orange.opacity(0.2), in: Capsule())
                    }
                }
                Text(task.summary)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(state.text)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 12)

            Toggle("登录自启", isOn: Binding(
                get: { task.runAtLogin },
                set: { store.setRunAtLogin(task.id, $0) }
            ))
            .toggleStyle(.switch)
            .controlSize(.small)
            .fixedSize()
            .help("登录后自动启动这个任务")

            Group {
                if isBusy {
                    ProgressView()
                        .controlSize(.small)
                } else if state.isRunning {
                    Button {
                        Task { await store.stop(task.id) }
                    } label: {
                        Label("停止", systemImage: "stop.fill")
                    }
                    .help("停止")
                } else {
                    Button {
                        Task { await store.start(task.id) }
                    } label: {
                        Label("启动", systemImage: "play.fill")
                    }
                    .help("启动")
                }
            }
            .labelStyle(.iconOnly)
            .frame(width: 32)

            Menu {
                actions
            } label: {
                Label("更多", systemImage: "ellipsis.circle")
                    .labelStyle(.iconOnly)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("更多操作")
        }
        .padding(.vertical, 4)
        .contextMenu { actions }
    }

    @ViewBuilder
    private var actions: some View {
        if task.kind == .command {
            Button("重启") { Task { await store.restart(task.id) } }
                .disabled(isBusy)
            Button("查看日志") { onLog() }
        }
        Button("编辑…") { onEdit() }
        Divider()
        Button("删除…", role: .destructive) { onDelete() }
            .disabled(isBusy)
    }
}
