# Changelog

格式参考 [Keep a Changelog](https://keepachangelog.com/zh-CN/1.1.0/)；
版本号使用语义化版本（`MAJOR.MINOR.PATCH`）。

## Unreleased

### Added

- 纯文本诊断日志：主应用 `~/Library/Application Support/IClick/diagnostics.log`，
  扩展 `~/Library/Group Containers/group.33WRMMC62L.cn.anwen.IClick/diagnostics-extension.log`
  （统一日志默认脱敏，且本机曾出现日志库损坏，无法作为唯一排查手段）。
- App Group 配置快照：主应用每次落盘时同步写一份，扩展启动时立刻可读，
  不再依赖主应用正在运行或推送已经到达。
- `scripts/smoke-test.sh` 纯逻辑回归测试（消息解码、路径保护、模型编解码、消息去重）。
- `.github/workflows/ci.yml`：CI 构建 + smoke test。
- 动作消息可靠投递：`messageID` + 主应用 ack + 扩展重发 + 主应用去重。
- 扩展 → 主应用的动作通道改为 App Group 容器内的 Unix socket，主应用校验对端
  代码签名（bundle id + Team ID）；DNC 来的动作消息一律拒绝（DNC 不校验发送方）。
- 设置页把 Finder 扩展与完全磁盘访问合并为「权限与状态」，明确标出必需/可选，
  显示实时状态并支持重新检测；诊断采集包含主应用自报的 FDA 状态。
- 崩溃标记：信号/未捕获异常会先写入诊断日志，再交回系统生成崩溃报告。
- `scripts/collect-diagnostics.sh`：一键打包诊断信息到桌面。
- `ARCHITECTURE.md`、`CONTRIBUTING.md`、issue 模板。

### Added

- 「移动到常用路径」子菜单：选中文件后可直接把文件移到已配置的常用目录。
  同名文件自动加序号、绝不覆盖；已在目标目录内或目标位于所选文件夹内部时跳过；
  移动在后台执行，冲突/失败结果通过通知汇总。开关独立为 `showMoveToCommonDirs`
  （默认开启），配置入口在设置「常用路径」页、仅在该页存在路径时显示。

### Changed

- 设置窗口的绿灯不再显示为「+」：`.windowResizability(.contentSize)` 把窗口锁死在
  内容尺寸上，绿灯退化成受限的缩放按钮。设置窗口不需要全屏，现在显式声明
  `.fullScreenNone` 并禁用绿灯（变灰、不可点），避免悬停时出现误导性的「+」；
  窗口仍可手动拖动边缘调整大小，详情区同时去掉 800pt 最大宽度，拉宽后内容跟随铺满。
- 图标着色与系统文件/应用图标缓存加 LRU 上限（256 / 128 项），长时间运行不再无界增长。
- 删除 `Assets.xcassets` 里重复的 `template.xlsx`，模板只保留 `IClick/Resources/` 一份。
- `scripts/build-local.sh` 支持 `OPT_LEVEL`：默认仍为 `-Onone`，自用或发版可设 `-O`。
- `scripts/build-local.sh` 每次安装都从仓库的 `Localizable.xcstrings` 重新编译主应用与
  扩展的 `Localizable.strings`，新增文案不再因模板 bundle 陈旧而显示英文；安装结束时
  只清理旧副本的扩展进程，不再把当前副本一起杀掉（此前需要手动重启 Finder，右键
  菜单才会出现）。
- 冒烟测试新增文件类型图标解析与更新包资产选择的断言（资产挑选逻辑抽到
  `Shared/UpdateAsset.swift`，不依赖 SwiftUI）。
- 更新包安全校验（SHA-256、bundle id、代码签名、Team ID）从 `UpdateManager` 的私有
  方法抽成 `Services/UpdateVerifier.swift`，smoke test 直接覆盖两类关键拒绝路径：
  bundle id 不一致、签名主体不一致；另断言合法安装副本能通过。行为不变。
- 扩展的动作投递不再占用 Finder 主线程：阻塞式 socket 往返（最长 1 秒/次）移到
  后台队列，重试调度仍在主线程；存活判断改为按 bundle id 直接查询 `NSRunningApplication`。
- 主应用保存配置从「每个段一次读-改-写」（5 段 ≈ 10 次文件写）合并为一次原子写。
- 多选文件「打开方式」只解析应用并启动一次，用单个 `open` 进程传递全部路径，
  不再为每个文件做一次 LaunchServices 查询 / Info.plist 读取 / 进程启动。
- 粘贴的复制/移动循环移到后台队列，多选大文件时不再让主线程无响应；
  同一时间只允许一个粘贴。
- 「隐藏/取消隐藏该目录下全部内容」的枚举与逐项写入移到后台队列，
  大目录不再阻塞主线程。
- Xcode 工程与手构建脚本对齐：补上 `LocalIPC.swift` / `DiagnosticLog.swift` /
  `MessageDeduplicator.swift`，扩展 target 移除 `Updater` / `UpdaterView` /
  `Extension+`（此前 Xcode 构建缺文件，扩展也会多链接 SwiftUI/ServiceManagement/CryptoKit）。
- 设置页与 Finder 菜单的着色 SF Symbol、应用图标加入进程内缓存；图标选择器的
  分类去重排序改为预计算一次，不再在每次视图刷新 / 每次搜索输入时重算。
- FDA 检测不再在每次视图结构体重建时触发（`@State` 默认表达式的求值时机所致），
  只在进入页面与从系统设置返回时探测。
- 诊断日志的日期格式化器改为复用，不再每写一行都新建 `DateFormatter`。
- `AppState` 初始化时给子菜单顺序赋值不再触发落盘与版本号自增。
- 配置同步彻底改为快照版本号：主应用写配置时在同一原子写里递增
  `ICLICK_CONFIG_VERSION`，扩展在下一次建菜单时自行比较版本并重载快照；
  DistributedNotificationCenter 的心跳/配置推送/退出通知全部删除
  （不校验发送方，且每次启动都会重复请求）。
- 扩展启动时把群组容器快照转成内存配置，并按 mtime 缓存；主应用未运行时不再
  每读一个 key 都解析一遍 plist。
- `AppState.load()` 一次读取整份配置后分段解码，避免重复解析 5 次；
  `showApps` getter 也只读一次配置。
- 主应用读取 `SharedSettings.plist` 同样按 mtime 缓存，设置页一屏多次读取只解析一次；
  写入成功后直接更新缓存。
- 右键建菜单前的快照版本检查改用缓存字典，只有快照 mtime 变化时才重新解析。
- 扩展菜单缓存加了 LRU 上限（16 个目录），避免长时间运行后无限增长；
  菜单项 tag 改为按 `rid` 稳定映射，不再随菜单顺序变化。
- 扩展缩放后的图标按「路径 + mtime」缓存，重复右键同一批文件不再反复重绘。
- 扩展不再编译/链接主应用专用代码（更新器、登录项等）以及
  SwiftUI/ServiceManagement/CryptoKit；扩展二进制约 953KB，常驻内存明显下降。
- 扩展的编译单元彻底不再引用 SwiftUI：设置页专用的 `Color` 辅助函数移到主应用
  文件，`remove(atOffsets:)`（SwiftUI 扩展）换成标准库等价写法。扩展对象里只剩
  AppKit 自身自动链接的 `SwiftUICore`。
- 文件类型图标的来源判定统一为 `NewFile.iconSource(for:)`（图片路径 / Asset 名 /
  SF Symbol 三选一），设置列表、编辑弹窗和 Finder 菜单共用同一套优先级。
- `ActionSettingsTabView.swift` 766 行拆成 4 个文件（编辑弹窗、图标选择器、
  子菜单弹窗各自独立），只是移动代码，没有改动界面与交互。
- `AppDelegate` 从 `IClickApp.swift` 拆成 5 个扩展文件（打开 / 剪切粘贴 / 隐藏 /
  删除 / 新建与共享），`IClickApp.swift` 从 1390 行降到 457 行；仅把跨文件会用到的
  `logger`、`isProcessingDelete`、`isProcessingPaste` 放宽为 internal，逻辑零改动。

- 源码目录按 target 边界重组：`App/`（入口、AppDelegate、MenuBar）、`Services/`（仅主应用：
  更新器、登录项、`Extension+`、更新包选择）、`Shared/`（两个 target 共同编译：IPC、
  持久化、共享状态、日志）、`Model/`（`RCBase`）。扩展不再依赖手工维护的排除名单，
  `scripts/build-local.sh` 与 `scripts/smoke-test.sh` 同步按新路径取文件。
- `StringExtension.swift` 更名为 `SharedSettings.swift`（文件主体是持久化，不是字符串扩展）；
  `UpdateAsset.swift` 随更新器一起移入 `Services/`。
- `CLAUDE.md` 目录结构与文档引用同步到新布局，并删掉指向不存在文件（`QWEN.md`、
  `MenuItemClickable.swift`）的引用。

- 复制/移动的同名冲突命名抽成 `Utils.uniqueFileName(for:isTaken:)` 纯函数，smoke test
  覆盖普通扩展名、无扩展名、多级扩展名、隐藏文件与连续序号；`transfer` 行为不变。
- 配置变更的应用逻辑抽成纯函数 `SharedSettings.applying` / `removalValues(forKeys:)`；
  冒烟测试新增断言：覆盖/新增键、`nil` 删除标记、版本号只 +1、不递增时不变、
  没有版本键时从 1 开始、批量删除保留其它键。
- 配置写入进一步批量化：`resetMenuItems`（操作项/顺序/开关/自定义子菜单名称图标）
  合并为一次原子写；剪切列表与剪贴板序号、粘贴后的清理、子菜单名称与图标、
  首次运行默认值、旧版迁移各由多次写合并为一次。
- 版本号不再单独用 80ms 防抖补写：`SharedSettings.setMany(..., bumpVersion: true)`
  把配置数据与 `ICLICK_CONFIG_VERSION` 自增合并进同一次原子写，删除了
  `notifyConfigChanged()` / `flushPendingConfigChange()` / `incrementInteger()`。
- 自定义图标的读取改为「路径 + 修改时间」的 LRU 缓存（64 项）：设置列表重绘、
  拖拽排序和 Finder 重建菜单时不再逐次 `NSImage(contentsOfFile:)` 读盘解码。
  操作项、子菜单、App、新建文件四处共用同一个缓存。
- 诊断日志改用常驻 `FileHandle`：每行只 `seek` 取当前大小，不再 open/stat/close；
  每 64 行确认一次文件仍存在（被外部删除后自动重建），超过 2MB 仍按原规则轮转。

- 批量删除的「移入废纸篓」循环移到后台队列：多选大量文件时主线程只负责受保护
  路径判断、Finder AppleScript 回退（必须主线程）和结果提示，不再卡住设置窗口
  与菜单栏。后台只传回值类型结果，`NSAppleScript` 仍只在主线程执行。

### Removed

- 删除未使用的 Qwen / spec-kit 脚手架（`.qwen/`、`.specify/`）与过期规格目录 `specs/`；
  `CLAUDE.md` 重写为唯一的代理规范，`.gitignore` 补上 `.DS_Store`。

- 删除空的 SwiftData 残留文件 `Models.swift` / `ModelContainer.swift`：只剩注释，却仍被
  主应用和扩展两个 target 编译。
- 删除未使用的资源图集 `Folder`、`github`、`icon-file-json`、`icon-file-txt`（后两者
  的 `Contents.json` 还指向不存在的 PNG），以及 `MenuBar.imageset` 里的旧副本图片。
- 删除空目录 `.local-packages/swift-collections`（无文件、未被工程引用）。
- 删除过期的 `specs/002-swiftdata-transformation/`（SwiftData 图层早已移除）。

### Fixed

- 本地用默认 DerivedData 跑 `xcodebuild` 后，构建产物会被 Spotlight /
  LaunchServices 收录，本地搜索里出现第二个 `Iclick.app`，也可能让右键菜单重复。
  验证命令改用 `/tmp/iclick-dd`；`build-local.sh` 安装时注销并删除旧构建副本
  （只注销不够，Spotlight 仍会索引磁盘上的 .app）。
- CI 构建失败：`macos-15` runner 默认 Xcode 16.4（Swift 6.1），与工程的
  Swift 6.2 / `objectVersion = 90` 不匹配，`xcodebuild` 以 exit code 65 退出。
  CI 优先使用镜像自带的 Xcode 26.3（按 26.3 → 26.2 → 26.1 → 最新 26+/27+ 顺序探测，
  镜像移除某个版本时不会因为「找不到 Xcode」而红），失败时把关键错误回显成
  annotation；工程本身是显式 `PBXGroup`，格式同时降到 `objectVersion = 77`，
  Xcode 16.4 与 27 都能打开。
  `smoke-test.sh` 的 `swiftc` / SDK 也改为跟随 `xcode-select`，不再写死
  `/Applications/Xcode.app`（否则会拿 16.4 的编译器去配 26.x 的 SDK）。
- 扩展里判断是否输出 debug 日志改用 `OSLog.isEnabled(type:)`：`Logger.isEnabled`
  是 SDK 26.5 才有的接口，Xcode 26.3（SDK 26.2）下编译失败。
- 启动时的扩展检测把 `self` 留在 MainActor 的 `Task` 里，只有 `pluginkit` 静态检测
  放进 detached 任务；Swift 6.2 下不再报 `sending 'self' risks causing data races`。
- 更新包签名校验不再在 Team ID 缺失时放行：当前应用或新包任一边读不到 Team ID
  都拒绝安装（ad-hoc 签名包无法绕过）。
- 文件类型、常用 App、右键菜单三个「重置」都加了确认框；重置右键菜单同时清除
  自定义的子菜单名称/图标，并把 App 的菜单归属恢复默认，不再「只重置一半」。
- 登录项处于「需要批准」时，设置页开关显示为开；再次开启会直接打开系统设置的
  登录项页面。开启失败时尽量把原来的登录项注册回来。
- 受保护目录的删除/隐藏拦截现在也写入诊断日志，排障时不再只能看统一日志。
- 常用 App 编辑弹窗重新打开时显示已保存的自定义图标；操作与子菜单编辑弹窗的
  「取消」不再触发保存写盘、递增配置版本。
- 家目录本身加入受保护目录：右键家目录「删除」会被拦截。此前只保护 `~/Desktop`、
  `~/Applications` 与系统目录，家目录会直接走到 trash / Finder 删除路径。
  子目录不受影响（判断只做精确匹配），冒烟测试补了两条断言。
- 剪切之后又用 Finder/其它 App 复制了别的内容，「粘贴」不再移动之前的旧文件：
  剪切时记录剪贴板序号，粘贴时序号变了就把剪切列表判为过期、改用系统剪贴板。
  移动部分失败时只把失败项留在剪切列表里，可直接再粘贴重试（此前不论成败都清空）。
- 文件类型的自定义图标（SF Symbol）真正生效：设置列表、编辑弹窗与 Finder「新建文件」
  子菜单统一按存储的 `icon` 渲染，只有图标为空或不是有效符号时才回退到按扩展名推导的
  默认符号。此前三处都忽略存储值，「选择图标」保存后不显示，「重置图标」也看起来无效。
- 「新建文件」的 DOCX/PPTX 不再生成 0 字节文件：`IClick/Resources/` 新增最小合法
  `template.docx` / `template.pptx` 并加入两个 target，手构建脚本同步复制仓库模板。
  TXT/MD/JSON 仍为空文件（文本格式本身合法）。
- 更新器仓库地址：`anwen/IClick` 恒 404，改为 README 里的 `micolor/IClick`
  （「打开发布页」链接与 README 徽章同步修正）。
- 「下载并安装」不再只认 `.app.zip`：仓库实际只发布 `.dmg`，现在优先用
  `.app.zip`，没有则挂载 `.dmg`、复制其中的 `.app`、卸载映像后再走原有校验与安装。
- 「常用 App」打开目标项只发一次 open 事件（`NSWorkspace.open(_:withApplicationAt:)`）。
  原来是先 `openApplication` 启动应用、0.5 秒后再单独把路径交给它：Terminal 这类
  「启动就开一个窗口」的应用在自身没有窗口时，第一步的 reopen 先开一个空白窗口，
  第二步再开一个目标目录窗口——用户看到的就是「点一次，打开两次」。启动/交付失败时
  仍回退 `/usr/bin/open`。
- 扩展的「主应用存活」标志改为双向校正：扩展启动时主应用没在运行，标志会永久停在
  false，之后即使主应用被拉起，所有点击也会在重试耗尽后静默失败，直到 Finder 重启扩展。
- 子菜单顺序随配置快照一起刷新：调整顺序 / 「重置」后，扩展不需要重启进程就能生效。
- 「重置右键菜单」同时恢复「常用 App」子菜单开关，并去掉一次重复的整份配置保存。
- 设置页「仅选中文件」开关现在能持久化：原来 `load()` 每次都用默认值覆盖。
- 用户双击/重开应用时打开设置窗口；扩展或登录项拉起时不弹窗。
- 设置里的「在菜单栏显示」改用 App Group，修复开关不生效。
- 主应用找不到菜单 rid 时重读磁盘配置再匹配。
- 登录项自动重指到当前 `/Applications` bundle；开发副本不参与。
- 「常用 App」子菜单开关、子菜单开关回弹、文件类型后缀被改坏、重置图标无效、
  自定义图标同名覆盖等设置问题。
- 配置段解码失败后不再被 `save()` 覆盖。
- 打开应用/创建文件/登录项注册失败时发通知，不再静默。
- IPC 服务端的 accept 循环与客户端处理共用串行队列，导致连接被接受却永远不处理；
  已拆分为独立队列。
- 隐藏/取消隐藏、删除、粘贴、打开目录等失败写入诊断日志（含错误码），
  便于区分 TCC/权限问题与逻辑问题。
- 更新器错误不可见、错误状态残留、Release 可空字段导致解码失败等问题。

## 1.0.8 — 2026-07-04

- 当前安装版本。更早的变更未在仓库内维护。
