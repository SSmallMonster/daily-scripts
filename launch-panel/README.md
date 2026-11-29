# 启动面板（LaunchPanel）

把常用的命令和应用收进一个面板：点按钮启动或停止，按任务决定是否登录自启。
任务由 launchd 托管，面板关掉之后进程照常运行，全程不需要管理员授权。

## 构建

需要 macOS 14 及以上。只需要 Command Line Tools，不需要完整 Xcode，也不依赖 SwiftPM（脚本直接调用 `swiftc`）。

```bash
scripts/build.sh --run
```

- 产物在 `dist/LaunchPanel.app`；加 `--install` 会复制到 `/Applications`，并保留“登录时启动面板”的设置。
- 界面改动可以离屏渲染成图片检查，不需要屏幕录制权限：
  `dist/LaunchPanel.app/Contents/MacOS/LaunchPanel snapshot <输出目录>`。
- 默认用钥匙串里第一个 Apple Development 证书签名，可用 `CODESIGN_IDENTITY` 指定；
  没有证书时用 ad-hoc 签名，能正常使用，但每次重编后系统的隐私授权会失效。
- Command Line Tools 残留旧版 `module.modulemap`（表现为 `import Foundation` 报
  “this SDK is not supported by the compiler”）时，脚本会自动绕过，不改系统文件。

## 使用

- **主窗口**：新建、编辑、删除任务，启动、停止、重启，查看命令的输出日志，拖动排序。
- **菜单栏图标**：面板是纯菜单栏应用，不在程序坞和应用切换器里出现。菜单里勾选表示正在运行，
  点一下切换启停；选“打开主窗口”或再次打开应用可以调出主窗口，退出也在这个菜单里。
- **登录时启动面板**：主窗口底部和菜单栏菜单里各有一个开关。开启后面板随登录启动，只显示菜单栏图标；
  也可以在“系统设置 → 通用 → 登录项”里关掉。手动以同样方式启动：`open -a LaunchPanel --args --background`。
  任务的“登录自启”不依赖这个开关，面板没开时任务照样由系统拉起。
- **命令任务**：由 `zsh -lc` 执行，会读 `~/.zprofile`（Homebrew 的 PATH 可用），不读 `~/.zshrc`。
  停止时先发 SIGTERM，10 秒未退出则强杀。
- **应用任务**：启动等同于打开应用，停止等同于退出应用。

命令行和界面共用同一套逻辑：

```bash
dist/LaunchPanel.app/Contents/MacOS/LaunchPanel cli list
```

`cli` 不带参数会打印全部子命令。

## 文件位置

| 内容 | 路径 |
|---|---|
| 任务清单（唯一配置来源） | `~/Library/Application Support/LaunchPanel/tasks.json` |
| 面板启动任务用的 plist | `~/Library/Application Support/LaunchPanel/agents/` |
| 登录自启的 plist（只有打开自启的任务才有） | `~/Library/LaunchAgents/local.launchpanel.task.<id>.plist` |
| 命令的输出日志 | `~/Library/Logs/LaunchPanel/<id>.out.log`、`<id>.err.log` |

## 已知限制

- 命令必须在前台运行。自己转后台再退出的写法（`nohup … &`、`make start-daemon`、`xxx -d` 这类）
  不行：主进程一退出，launchd 会把它留下的子进程一并清掉，面板显示“已结束”。
  要用对应的前台命令，由面板负责让它在后台常驻。
- 不支持需要 root 的命令。
- 打开“登录自启”时，系统会提示添加了后台项目；如果在“系统设置 → 通用 → 登录项”里把它关掉，
  该任务登录时不会启动。
- 命令是 `a && b` 这类复合写法时，停止信号先到 shell，子进程随后被 launchd 清理；
  需要子进程自己处理 SIGTERM 的话，把命令写成 `exec 你的程序 …`。
