# QuickShot 标注版 (v1.1.1)

轻量级原生 macOS 菜单栏截图与标注工具。Swift + SwiftUI/AppKit 编写，零第三方依赖，面向 Apple Silicon，截图调用系统自带的 `/usr/sbin/screencapture`。

核心交互是**截图即标注**：选区结束后直接进入同一个标注窗口，预览就是本次截图，下方工具栏立即可用。没有「先保存原图、再选最近截图去标注」的中间步骤，也不会在截图后默认写文件。

## 功能概览

- **三种截图模式**：区域 `⌃⇧2`、窗口 `⌃⇧4`、全屏 `⌃⇧3`（默认，可在设置中修改）；全局 Carbon 热键，菜单栏常驻，菜单里的快捷键显示始终跟随当前设置。
- **菜单与设置窗口不挡截图**：菜单打开时按快捷键照样触发（菜单项 key equivalent + 本地事件监听）；设置窗口仅在录制框监听新组合时才暂停热键，窗口开着也能截图。
- **剪贴板多表示**：同时写入 PNG、真实文件引用（`public.file-url`）与压缩 TIFF，复制后回读校验；若图像被远程控制 / 剪贴板同步工具覆盖成空文件占位，会提示改用保存 PNG。
- **四种标注工具**：画笔、箭头、矩形框选、文字；选中态高亮，单键 `P` / `A` / `R` / `T` 切换。
- **可靠的手势状态机**：按下定起点、拖拽实时预览方向与尺寸、松开完成绘制；工具在 `mouseDown` 时锁定，拖拽中切换工具只丢弃在途笔画，不会误提交或触发其他工具；可连续添加多个标注。
- **毛玻璃编辑器**：`NSVisualEffectView` 圆角面板 + 截图卡片 + 两行胶囊工具栏，自适应深浅色。
- **单一输出决策**：完成 `↩` / `⌘C` 写剪贴板并关闭；保存 PNG `⌘S` 写文件且窗口保持；`Esc` 取消整次会话，不写剪贴板、不写文件。进入标注态时不产生任何输出。
- **编辑历史**：撤销 `⌘Z`、重做 `⌘⇧Z`、清空。
- **权限诊断**：屏幕录制授权归因快照（`--diagnose-permission`）、日志轮转、`--selftest` 自检套件。

## 运行环境

| 项 | 要求 |
|---|---|
| 系统 | macOS 13.0 及以上 |
| 架构 | Apple Silicon (arm64) |
| 编译 | Swift 5.9+（Command Line Tools 即可，无需完整 Xcode） |
| 依赖 | 无第三方库；仅用 AppKit / SwiftUI / Carbon / CoreGraphics / ImageIO / CoreText |
| 截图引擎 | 系统 `/usr/sbin/screencapture` |

## 构建与安装

```bash
git clone <本仓库地址>
cd <仓库目录>
./scripts/build_app.sh
```

脚本依次执行 SwiftPM release 编译（`--disable-sandbox`）、组装 `.app` bundle、ad-hoc 签名：

```
==> Compiling (release)
==> Assembling bundle
==> Signing (ad-hoc)
==> Done: build/QuickShot 标注版.app
```

把 `build/QuickShot 标注版.app` 拖入「应用程序」文件夹即可。应用图标是带红色方框的取景器，Bundle ID 为 `com.fubing.quickshot.annotated.v2`。

应用为 ad-hoc 签名，未做公证。首次打开若被 Gatekeeper 拦截，在「系统设置 › 隐私与安全性」中允许即可。

## 首次使用：屏幕录制授权

在「系统设置 › 隐私与安全性 › 屏幕录制」中勾选 **QuickShot 标注版**，然后重新打开应用。ad-hoc 签名每次重新编译后 cdhash 会变，TCC 可能要求重新勾选一次，这是 macOS 的限制。

如果开关已开但仍提示未授权：TCC 把权限归给 responsible process，不只看 bundle id。从终端启动的二进制继承调用者授权，由 LaunchServices 启动的菜单栏应用归到自身，所以 `--check-permission` 返回 granted 不能证明 GUI 应用已授权。处理顺序：

1. 菜单「退出 QuickShot 标注版」，确认后台无残留进程。
2. 系统设置里把「QuickShot 标注版」**关 → 开**，强制写入新记录。
3. 从 Finder 重启应用。
4. 仍失败，在本机终端执行 `tccutil reset ScreenCapture com.fubing.quickshot.annotated.v2` 后重启。
5. 判据：日志 `~/Library/Application Support/QuickShot-Annotated/quickshot.log` 出现 `screenRecording=granted` 且 `launch=launchd (GUI) ... preflight=granted`。

## 交互与快捷键

| 场景 | 操作 |
|---|---|
| 截图 | `⌃⇧2` 区域 / `⌃⇧4` 窗口 / `⌃⇧3` 全屏 |
| 切换标注工具 | `P` 画笔 / `A` 箭头 / `R` 框选 / `T` 文字（或点工具栏） |
| 画笔 | 按住左键沿轨迹连续绘制，松开结束当前笔画 |
| 箭头 | 按下定起点、拖拽调方向和长度、松开完成 |
| 框选 | 按下定起点、拖拽实时调整红框（支持反向拖拽）、松开完成 |
| 文字 | 点击放置内联输入框，`↩` 提交；`Esc` 先退出输入框 |
| 撤销 / 重做 / 清空 | `⌘Z` / `⌘⇧Z` / 工具栏「清空」 |
| 完成（复制到剪贴板并关闭） | `↩` 或 `⌘C` |
| 保存 PNG（窗口保持） | `⌘S` |
| 放弃本次会话 | `Esc`（不在文字输入框内时） |
| 移动窗口 | `⌥` + 拖空白毛玻璃区域（标注期间禁用普通拖拽，避免与绘制冲突） |

标注形状均为带白色描边的红色，在浅色与深色截图上都可辨。编辑期间暂停全局截图快捷键，退出后自动恢复。

## 诊断命令（非日常使用）

```bash
BIN="build/QuickShot 标注版.app/Contents/MacOS/QuickShot"
$BIN --selftest                                   # 55 项自检（含手势状态机、菜单快捷键、剪贴板）
$BIN --diagnose-permission                        # 归因快照
$BIN --check-permission                           # 仅代表 CLI 归因，勿用于判断 GUI 权限
$BIN --capture full                               # CLI 身份真实截图
$BIN --demo-session                               # 真实截图 → 标注窗口（会话链路）
$BIN --demo-session --auto-copy / --auto-save / --auto-cancel
$BIN --demo-tools --out /tmp/tools.png            # 四工具离屏合成
$BIN --demo-canvas --out /tmp/canvas.png          # 画布离屏渲染
$BIN --demo-gestures --out /tmp/gestures.png      # 三种拖拽手势产物离屏渲染
$BIN --gesture-window                             # 真实窗口内回放 down/move/up 手势
$BIN --demo-window                                # 直接打开窗口核对外观
$BIN --demo-menu                                  # 弹出菜单栏菜单，核对快捷键显示
$BIN --demo-settings                              # 打开设置窗口，日志查看热键是否仍注册
```

`--demo-session` 走的是与菜单栏应用相同的 `AnnotationSession` 路径，用于无辅助功能权限时验证绘制与三个出口。详细测试记录见 `TESTING.md`。

## 隐私说明

- 截图、标注、剪贴板写入与 PNG 保存全部在本机完成，应用不含任何联网、上传或遥测代码。
- 运行数据仅位于 `~/Library/Application Support/QuickShot-Annotated/`，保存的 PNG 位于 `~/Pictures/QuickShot-Annotated/`。
- 本仓库不含任何密钥、账号、Cookie、个人绝对路径或本机截图样张；`preview/`、构建产物与本地日志均由 `.gitignore` 排除。

## 版本信息

当前版本 **v1.1.1**（`CFBundleShortVersionString` 1.1.1，`CFBundleVersion` 111）。版本演进与修复记录见 `CHANGELOG.md`。

## 已知边界

- 系统 `screencapture` 的选区遮罩与标注窗口是两个窗口，只能做到「选区结束无中间步骤立即弹出」，做不到在同一遮罩上直接绘制；要真正同遮罩需自绘选区引擎 + ScreenCaptureKit，属重构。
- 菜单打开、设置窗口打开时的快捷键已用 CGEvent 注入实测；真实鼠标点按绘制仍需人工验收。
- 第三方剪贴板同步 / 远程控制软件可能在复制后改写剪贴板。QuickShot 会检测并提示，但无法阻止对方行为；遇到这种情况用「保存 PNG」发送文件，或暂时关闭对方的剪贴板同步。
- 未做多显示器、全屏应用上层标注测试。
