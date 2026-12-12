# 测试记录

环境：macOS 13+（验证机 macOS 27.2 / arm64）、Swift 6.4.2（Command Line Tools，无完整 Xcode）。
构建：`swift build -c release --disable-sandbox` + 手工组装 `.app` bundle + ad-hoc 签名，`codesign --verify` 通过（仅 2 条 Command Line Tools 链接器搜索路径 warning）。

## 一、自动化验证

| # | 项目 | 方法 | 结果 |
|---|---|---|---|
| 1 | 编译 / 打包 / 签名 | `scripts/build_app.sh` | ✅ 0 error，`valid on disk`、`satisfies its Designated Requirement` |
| 2 | 启动与菜单栏 | 日志 | ✅ `activationPolicy=accessory`、状态栏按钮创建成功 |
| 3 | 全局快捷键注册 | 日志 | ✅ ⌃⇧2 / ⌃⇧4 / ⌃⇧3，0 冲突 |
| 4 | 自检套件 | `--selftest` | ✅ 40/40 PASS（PNG 编解码、剪贴板往返、文件命名与冲突处理、四工具渲染、空标注保原图、copy 不写文件 / save 写一个文件、默认工具、P/A/R/T 映射、撤销/重做/清空、手势状态机） |
| 5 | 真实全屏截图 | `--capture full` | ✅ 输出真实桌面内容 |
| 6 | 四工具合成渲染 | `--demo-tools` + 目视 | ✅ 桌面正立；红框、箭头、波浪画笔线、文字均出现且位置正确，文字不镜像 |
| 7 | 画布离屏渲染 | `--demo-canvas` + 目视 | ✅ 底图正立，四形状位置正常，文字清晰带白描边 |
| 8 | 截图 → 直接弹标注窗口 | `--demo-session` + 日志 | ✅ `capture ok` 后紧跟 `annotation open`，无中间 HUD 步骤 |
| 9 | 进入标注态不输出 | 剪贴板前后比对 | ✅ 剪贴板 PNG/TIFF 完全不变，保存目录 0 个 PNG |
| 10 | 窗口外观 | `--demo-window` + 抓屏 | ✅ 毛玻璃圆角面板、截图卡片、两行工具栏无重叠截断 |
| 11 | 出口：完成 | `--demo-session --auto-copy` | ✅ 空标注即原图 → `action=copy` → 剪贴板更新，未写文件 |
| 12 | 出口：取消 | `--demo-session --auto-cancel` | ✅ 日志 `session ended: cancelled, no clipboard/file output`，剪贴板前后一致 |
| 13 | 出口：保存 | `--demo-session --auto-save` | ✅ 写出一个 PNG，`copy=false`，窗口保持打开 |

## 二、标注交互修复验证

### 根因

`AnnotationWindowController.buildWindow` 中 `isMovableByWindowBackground = true`。无边框窗口 + `fullSizeContentView` 下，AppKit 把落在截图卡片上的按下拖拽识别为「拖动窗口背景」并进入窗口拖拽跟踪循环，`mouseDragged` 从未派发给 `AnnotationCanvas`。画布只收到 `mouseDown` 与 `mouseUp`，拖拽状态始终为空：

- 箭头：起终点重合 → 走「单击」分支，生成固定长度箭头指向点击处；
- 框选：尺寸小于提交阈值，不产生矩形；
- 涂鸦：只有起点一个点，笔画被丢弃。

此外工具切换未清理在途手势状态，全窗口 border 视图会吞掉空白区域的 hit-test。

### 改动

| 文件 | 内容 |
|---|---|
| `Annotation/AnnotationGesture.swift` | 纯手势状态机 `idle / drawing(tool,start,current,points)`；工具在 `down` 时锁定，`setTool` / `cancel` 丢弃在途笔画；`preview` 实时形状；`up` 提交唯一形状 |
| `Annotation/AnnotationCanvas.swift` | 事件统一走 `handleGesture(_:)`；切工具先提交文字再重置手势；坐标 clamp 到画布；move/up 仅在 `isDrawing` 时生效；Esc 分层 |
| `Annotation/AnnotationWindowController.swift` | `isMovableByWindowBackground = false`；`DragGlassView` 仅允许 ⌥拖空白毛玻璃移动窗口；边框改画在 glass 图层；`finish` / `cancel` 清理手势 |
| `Core/SelfTest.swift` / `Core/CLI.swift` | 新增 17 项手势检查、`--demo-gestures`、`--gesture-window` |

### 修复后的验证

| # | 项目 | 方法 | 结果 |
|---|---|---|---|
| 1 | 手势状态机 | `--selftest` | ✅ 40/40 PASS：stray move/up 忽略、text 不进入拖拽、箭头拖拽 / 单击 / 方向长度 / 实时预览 / 松开结束、矩形拖拽 / 反向拖拽 / 实时调整 / 微小拖拽忽略、涂鸦轨迹 / 多笔画 / 单击忽略、切换工具丢弃在途笔画且只激活新工具、跨工具连续累加标注 |
| 2 | 手势产物离屏渲染 | `--demo-gestures` + 目视 | ✅ 2 红框（含反向拖拽）、2 箭头（方向长度各异）、1 条正弦涂鸦，底图正立无镜像 |
| 3 | 真实窗口内回放 | `--gesture-window` + 抓屏 | ✅ 23 步 down/move/up 回放得到 5 个标注，工具栏选中态、提示文案、毛玻璃正常；切换工具未产生额外形状 |
| 4 | 背景拖动禁用 | 自检断言 | ✅ `backgroundDragEnabled = false` |

## 三、权限说明

屏幕录制授权需在本机「系统设置 › 隐私与安全性 › 屏幕录制」中完成。TCC 把权限归给 responsible process，从终端启动的二进制继承调用者授权，由 LaunchServices 启动的菜单栏应用归到自身，因此 `--check-permission` 的结果不能代表 GUI 应用的授权状态。

ad-hoc 签名每次重新编译后 cdhash 会变化，TCC 可能要求重新勾选一次。诊断步骤与判据见 `README.md`。`--diagnose-permission` 可输出归因快照（pid / ppid / launch 路径 / cdhash / preflight）。

## 四、未覆盖

- 系统级真实鼠标事件注入未做（需辅助功能权限）；窗口内手势链路通过 `--gesture-window` 经画布自身事件入口回放验证。
- 未做多显示器、全屏应用上层标注测试。
- 系统 `screencapture` 选区遮罩与标注窗口仍是两个窗口，未自绘选区引擎。
