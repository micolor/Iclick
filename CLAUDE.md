# CLAUDE.md

本文件是 Claude Code 在本仓库工作的唯一规范：命令、架构不变量、改动流程与验证方式以此为准。
更细的故障模型见 [ARCHITECTURE.md](ARCHITECTURE.md)。

## 项目速览

- macOS 15+ 菜单栏应用 + FinderSync 扩展。界面用 SwiftUI；AppKit 只用于平台必须的场景
  （Finder 菜单 `NSMenu`、弹窗 `NSAlert`、`NSOpenPanel`、`NSWorkspace`、剪贴板、状态栏）。
- 两个 target：`Iclick`（`cn.anwen.IClick`，非沙盒，常驻）与 `FinderSyncExt`
  （`cn.anwen.IClick.FinderSyncExt`，沙盒）。Team ID 与 App Group 的唯一来源是
  `Config/Shared.xcconfig`（默认 Team `33WRMMC62L`，App Group 派生为
  `group.$(DEVELOPMENT_TEAM).cn.anwen.IClick`）；本地覆盖用 `Config/Local.xcconfig`
  （已 gitignore）。entitlements 与 Info.plist 只引用变量，Swift 从 Info.plist 读。
- Swift 6 语言模式（`SWIFT_VERSION = 6.0`），部署目标 macOS 15.0。工程是显式 `PBXGroup`
  （`objectVersion = 77`），**不是**文件夹同步组：新增/移动文件要同步改 `project.pbxproj`。
- 没有 SwiftData、没有 XCTest target。纯逻辑回归用 `scripts/smoke-test.sh`。
- 没有推送/通知通道：扩展与主应用通过 App Group 内的 Unix socket + 配置快照协作。

## 常用命令

```bash
# 构建（本机签名）
# 必须用 /tmp 下的派生目录：默认 DerivedData 里的 Iclick.app 会被 Spotlight /
# LaunchServices 收录，本地搜索和 Finder 菜单里会多出一个副本。
xcodebuild -project IClick.xcodeproj -scheme IClick \
  -destination 'platform=macOS' -derivedDataPath /tmp/iclick-dd build

# 无签名构建（与 CI 一致）
xcodebuild -project IClick.xcodeproj -scheme IClick \
  -destination 'platform=macOS' -derivedDataPath /tmp/iclick-dd \
  CODE_SIGNING_ALLOWED=NO build

# 纯逻辑回归测试（不需要跑 App；CI 也跑这一份）
./scripts/smoke-test.sh

# 无 Xcode 许可时的手工构建：编译 + 签名 + 安装到 /Applications
./scripts/build-local.sh          # 可选 OPT_LEVEL=-O

# 一键收集诊断日志、配置、扩展注册状态等到桌面
./scripts/collect-diagnostics.sh
```

CI：`.github/workflows/ci.yml`，在 `push main` 和所有 PR 上跑 `smoke-test.sh` + 无签名构建。

## 架构

```
Finder.app
 └─ FinderSyncExt.appex（沙盒）
      │  只读：App Group 快照（SharedSettings-snapshot.plist）
      │  动作：Unix socket（ipc.sock）→ 签名校验 → Iclick.app
      ▼
Iclick.app（非沙盒、常驻）
      │  唯一写者
      ├─ ~/Library/Application Support/IClick/SharedSettings.plist   ← 真源
      └─ App Group 容器/SharedSettings-snapshot.plist + configVersion ← 给扩展

```

### 配置（App → Extension）

- `SharedSettings`（`IClick/Shared/SharedSettings.swift`）是唯一持久化入口；真源是
  `~/Library/Application Support/IClick/SharedSettings.plist`。
- 主应用每次落盘会同步写一份群组容器快照，扩展启动时 `adoptSnapshotIfNeeded()` 读入内存。
- 扩展是**只读消费者**：`isExtension == true` 时 `set` / `setMany` / `save` 全部 no-op，
  绝不写这个文件。`synchronize()` 是空实现，不要依赖它。
- 扩展在每次 `menu(for:)` 前调用 `syncFromSnapshotIfNewer()`：快照里的
  `ICLICK_CONFIG_VERSION` 更高才重新解析并刷新菜单。
- **写配置必须带版本号**：用 `SharedSettings.setMany([...], bumpVersion: true)` 或
  `AppState.save()` / `sync()`。单独的 `set` 不会递增版本，菜单会一直显示旧数据。
- 配置数据与版本号在同一次原子写里落盘，没有通知通道、也没有防抖任务；不要重新引入
  DistributedNotificationCenter 或延迟补写。

### IPC（Extension → App）

- 通道：App Group 容器里的 `ipc.sock`（`LocalIPC`），帧格式为 4 字节大端长度 + JSON。
- 主应用只接受签名主体为 `cn.anwen.IClick.FinderSyncExt`、且 Team ID 与本进程
  `Constants.teamIdentifier` 一致的对端；
  用 `LOCAL_PEERPID` + `SecCodeCopyGuestWithAttributes` 校验，**不信任消息里的自述**。
- 动作字符串：`open`、`actioning`、`Create File`、`common-dirs`、`move-to`、
  `authorize-dir`、`ping`；`ack` 只用于确认收到。
  `move-to` 的目标路径编码在 `rid` 的 `move-to:` 前缀里，源路径在 `target`。
- 消息带 `messageID`：主应用先回 ack，再用 `MessageDeduplicator` 去重。删除/移动等
  非幂等动作因此不会被重发执行两次。
- 主应用不在运行时，扩展用 `NSWorkspace` 拉起应用（参数 `--launched-by-extension`），
  并重试投递；存活判断是本地 `NSRunningApplication` 查询，没有心跳。

### 生命周期与入口

- 默认 `.accessory`（无 Dock 图标），菜单栏图标和 Dock 图标都可在设置里关闭。
- 设置窗口 `.defaultLaunchBehavior(.suppressed)`：扩展/登录项拉起时不弹窗；用户双击应用、
  点 Dock 图标或 Cmd+, 时必须能打开（`applicationShouldHandleReopen` 路径不能破坏）。
- 主应用必须常驻：`disableAutomaticTermination` + `applicationShouldTerminateAfterLastWindowClosed == false`。
  主应用退出会让扩展每次右键都冷启动它。
- 登录项按注册时的 bundle 路径记录；只在 `/Applications` 副本上自动重指到当前路径。

## 目录与 target 边界

```
Config/                    # 签名身份 / App Group（Shared.xcconfig；Local.xcconfig 不入库）
IClick/
├── App/                    # 仅主应用：入口、AppDelegate 扩展、MenuBarView
├── Shared/                 # 两个 target 都编译
│   ├── AppState.swift      # 共享状态；扩展里只读
│   ├── SharedSettings.swift
│   ├── LocalIPC.swift / Messager.swift / MessageDeduplicator.swift
│   └── Constants.swift / Utils.swift / AppLogger.swift / DiagnosticLog.swift
├── Services/               # 仅主应用：Updater / UpdaterView / LaunchAtLogin /
│                           #   Extension+ / UpdateAsset / UpdateVerifier
├── Model/                  # 两个 target：RCBase.swift（唯一模型文件）
├── Settings/               # 仅主应用：设置界面
├── Resources/              # 新建文件模板（docx / pptx / xlsx）
├── Assets.xcassets / Localizable.xcstrings / Info.plist / entitlements
├── Preview Content/
FinderSyncExt/
├── FinderSyncExt.swift     # 扩展唯一源文件
├── Info.plist / FinderSyncExt.entitlements
Tests/main.swift            # smoke test 入口（由脚本编译）
scripts/                    # build-local / smoke-test / collect-diagnostics
.github/workflows/ci.yml
```

**目录即 target 边界**：`Shared/` 与 `Model/` 会被编进沙盒扩展，必须保持不 import
`SwiftUI`、`ServiceManagement`、`CryptoKit` 等仅主应用需要的框架；只给主应用用的代码放
`Services/`、`App/` 或 `Settings/`。AppKit 在 `Shared/` 里是允许的（`Utils` 依赖它）。

新增文件时：

1. 放到正确目录后，在 `IClick.xcodeproj/project.pbxproj` 对应 target 的 `Sources` 阶段加上；
2. `scripts/build-local.sh` 按目录通配（`App/`、`Shared/`、`Services/`、`Settings/`、`Model/`），
   新增目录要改脚本；
3. `scripts/smoke-test.sh` 是**显式文件列表**；把纯逻辑文件加进 smoke test 时同步改脚本。
   本工程没有使用文件夹同步组（`PBXFileSystemSynchronizedRootGroup`），不要假设放入目录即自动入 target。

## 常见改动

### 新增右键操作项

1. 在 `IClick/Model/RCBase.swift` 定义/修改 `RCAction`，并加入 `RCAction.defaultActions`；
2. 在 `IClick/App/IClickApp.swift` 的 `actionHandler(rid:target:trigger:)` 加分支；
3. 扩展不需要为它写菜单代码——菜单来自配置里的 `actions`，扩展只负责发 `actioning`；
4. 需要选中文件才显示时设 `requireSelection`。

### 新增文件模板

1. 在 `RCBase.swift` 的 `NewFile` 里加类型（扩展名、默认名、图标来源）；
2. 把模板放进 `IClick/Resources/`（`template.<ext>`）；
3. 创建逻辑在 `IClickApp.swift` 的 `doCreateFile(in:rcitem:ext:)`；
4. 文件名必须清洗 `/`、`:`、`..`，并校验最终路径仍在目标目录内。

### 新增 IPC 消息

1. `MessagePayload`（`Messager.swift`）已手写解码：缺字段只影响该字段，新增字段保持可选；
2. 扩展侧用 `sendMessageToHost` 发送；主应用侧在 `handleActionPayload` 加分支；
3. 新动作必须能安全重复投递，或依赖 `messageID` + 去重；
4. 同步更新本文件与 `ARCHITECTURE.md` 的 IPC 说明。

### 新增配置键 / 配置段

1. 简单标量用 `SharedSettings.setMany([...], bumpVersion: true)`；
2. 列表/模型段加入 `AppState` 的 `load()` 与 `save()`，并遵守下面的失败保护；
3. 扩展需要的键必须随快照传递；改完必须递增版本号。

## 硬性约束

### 数据安全

- 删除只能进废纸篓（`FileManager.trashItem`），失败回退 Finder；**禁止 `removeItem`**。
- 删除/分享前检查 `Utils.isProtectedFolder`；批量隐藏目录内容用更窄的 `Utils.isSystemFolder`
  （前者包含 `~/Desktop`，后者不包含，别混用）。
- `AppState.load()` 每段独立解码。解码失败时保留内存原值、记入 `failedKeys`，
  `save()` 必须跳过该段；**不能用默认值覆盖读不出来的用户数据**。
- 迁移只补缺失键，绝不覆盖已有值；哨兵用 `object(forKey:)` 读取（`string(forKey:)` 对 Bool
  返回 nil）。
- 用户可编辑的模板名/扩展名要清洗，最终路径必须仍在目标目录内。

### 进程与线程

- Finder 扩展内存/CPU 预算紧张，且运行在 Finder 进程上下文里：
  - `menu(for:)`、`requestBadgeIdentifier`、`beginObservingDirectory` 里不做网络 I/O，
    也不做逐项/重复的磁盘 I/O（快照读取已按 mtime 缓存，右键只 stat 一次）；
  - 阻塞式 IPC（socket 往返）必须离开主线程；重试调度仍在主线程；
  - 文件枚举/批量写入放到后台队列（隐藏、粘贴、删除已如此），主线程只做提示与汇总。
- `NSAppleScript` 不是线程安全的：只在主线程使用（当前仅删除失败的 Finder 回退）。
- 扩展 → 主应用动作在 main actor 上处理；`AppDelegate`、`AppState` 是 `@MainActor`。
- 新增后台工作只传值类型回主线程（参考 `HiddenOutcome`、`TrashOutcome`）。

### 工程规则

- 只用 Swift 6 语法；UI 只用 SwiftUI（Finder 菜单/系统弹窗等平台强制场景除外）。
- 不在源码、entitlements、pbxproj 里硬编码 Team ID / App Group；一律从
  `Config/Shared.xcconfig` 经 Info.plist 或 `$(APP_GROUP_IDENTIFIER)` 取。
- 不引入 SwiftData；不恢复 DistributedNotificationCenter；不使用 security-scoped bookmarks
  （主应用非沙盒）。
- `@AppLog` 用于结构化日志；重要动作/失败同时写 `DiagnosticLog`（纯文本、2MB 轮转）。
- 配置写入要批量化，不要在一次用户操作里多次 `set`；版本号与数据合并进同一次写。

## 性能敏感路径（改动前先看）

- Finder 菜单：`cachedMenus` LRU 16、tag 按 `rid` 稳定复用、快照按 mtime 缓存。
  不要在菜单构建里加逐项日志、读盘或重新渲染图标。
- 图标：`Utils.tintedSymbol`（256）、`Utils.fileIcon`（128）、`Utils.customIcon`（64，按
  `路径 + mtime`）以及扩展内按 mtime 的缩放缓存。新增图标路径必须走缓存并设上限。
- 配置：`SharedSettings.setMany` 一次读-改-写；`AppState.save()` 一次写 5 个段。
  避免「一个开关多次整文件写」。
- 批量文件操作：隐藏、粘贴、移入废纸篓都在后台队列；不要把它们挪回主线程。
- 诊断日志：常驻 `FileHandle`，每行只 `seek` 取大小；不要改回每行 open/stat/close。

## 验证

任何改动提交前至少跑：

```bash
xcodebuild -project IClick.xcodeproj -scheme IClick \
  -destination 'platform=macOS' -derivedDataPath /tmp/iclick-dd \
  CODE_SIGNING_ALLOWED=NO build
./scripts/smoke-test.sh
```

- 没有 XCTest target。纯逻辑测试写在 `Tests/main.swift`，并把它依赖的源文件加入
  `scripts/smoke-test.sh` 的编译列表。
- 涉及信号/崩溃路径时：先 `BUILD_DIR=.build ./scripts/smoke-test.sh` 编出 `.build/smoke`，
  再手动运行 `.build/smoke --crash-test`（`smoke-test.sh` 本身不接受这个参数）。
- 改 UI/菜单/配置后建议手动走一遍：右键菜单、设置页开关、扩展冷启动、双击应用开设置窗口。

## 排障入口

```bash
# 主应用诊断日志
~/Library/Application Support/IClick/diagnostics.log
# 扩展诊断日志（App Group 容器）
~/Library/Group Containers/group.33WRMMC62L.cn.anwen.IClick/diagnostics-extension.log

# 扩展是否注册/启用（+ 表示启用）
pluginkit -m -v -p com.apple.FinderSync | grep -i iclick

# 是否注册了多个应用副本（菜单重复的根因）
lsregister -dump | grep -E "^path:.*Iclick.app"

# 登录项实际指向
sfltool dumpbtm | grep -B7 -A2 "Bundle Identifier: cn.anwen.IClick"

# 共享配置
plutil -p ~/Library/Application\ Support/IClick/SharedSettings.plist
```

- **扩展不加载**：系统设置里启用；`directoryURLs == ["/"]`；快照存在且版本合理；
  `ipc.sock` 存在；主应用日志里能看到对端 bundle/team。
- **菜单出现两次**：LaunchServices 里有旧副本（旧 `build/`、xcarchive、旧 DerivedData）。
  用 `lsregister -u <path>` 注销旧副本，再 `lsregister -f -R -trusted /Applications/Iclick.app`。
- **配置不更新**：写配置时没带 `bumpVersion`，或扩展读的是旧快照；确认
  `SharedSettings.setMany(..., bumpVersion: true)` / `AppState.sync()`。

## 文档

- 架构与故障模型（权威）：[ARCHITECTURE.md](ARCHITECTURE.md)
- 贡献与不变量：[CONTRIBUTING.md](CONTRIBUTING.md)
- 用户可见变更：[CHANGELOG.md](CHANGELOG.md)
- 使用说明：[README.md](README.md)
