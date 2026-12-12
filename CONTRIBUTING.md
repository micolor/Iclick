# Contributing

## 先读

- [`ARCHITECTURE.md`](ARCHITECTURE.md)：两个进程、数据流、不变量和故障模型。
- [`CLAUDE.md`](CLAUDE.md)：开发约定（Swift 6、SwiftUI、数据持久化规则）。

## 构建

需要 macOS 15+ 与 Xcode 16+：

```bash
xcodebuild -project IClick.xcodeproj -scheme IClick -destination 'platform=macOS' build
```

本机没有同意 Xcode 许可、`xcodebuild` 被门禁挡住时，用：

```bash
./scripts/build-local.sh
```

该脚本会手工编译、签名、安装到 `/Applications`。它**必须**链接
`/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk`，否则应用会退化成旧版不透明外观。

## 本地配置

Team ID 与 App Group 不在工程文件里，唯一来源是
[`Config/Shared.xcconfig`](Config/Shared.xcconfig)。改成自己的签名身份：

```bash
cp Config/Local.xcconfig.example Config/Local.xcconfig
# 编辑 Config/Local.xcconfig，把 DEVELOPMENT_TEAM 换成自己的 Team ID
```

`Local.xcconfig` 已在 `.gitignore` 中。App Group 默认派生为
`group.$(DEVELOPMENT_TEAM).cn.anwen.IClick`；账号里用了别的名字时，在
`Local.xcconfig` 里显式设置 `APP_GROUP_IDENTIFIER`。

entitlements 通过 `$(APP_GROUP_IDENTIFIER)` 引用，两个 Info.plist 注入
`AppGroupIdentifier` / `TeamIdentifier`，Swift 代码从 Info.plist 读取，所以改 xcconfig
就够了，不用动源码。

> fork 后还必须改 bundle identifier（`cn.anwen.IClick` 已被占用），否则 Xcode
> 无法在你账号下注册 App ID。

## 测试

```bash
./scripts/smoke-test.sh
```

只覆盖不依赖界面的纯逻辑。CI 会同时运行它和 `xcodebuild build`。

## 发布

发布由 tag 触发，不需要本地打包：

```bash
# 1. 更新 project.pbxproj 的 MARKETING_VERSION 与 CHANGELOG.md
# 2. 提交后打 tag 并推送
git tag v1.0.9
git push origin v1.0.9
```

`.github/workflows/release.yml` 会依次跑 smoke test、archive、Developer ID 签名、
公证（app 与 dmg）和 staple，然后把 `IClick-<版本>.app.zip` 与 `.dmg` 上传到
GitHub Release。更新器优先选 `.app.zip`，两个资产都要保留。

tag 必须与 `MARKETING_VERSION` 一致，否则 workflow 在预检阶段就失败。

首次使用需要在仓库 Secrets 里配置：

| Secret | 内容 |
|--------|------|
| `DEVELOPER_ID_P12` | Developer ID Application 证书 `.p12` 的 base64 |
| `DEVELOPER_ID_P12_PASSWORD` | `.p12` 导出密码 |
| `KEYCHAIN_PASSWORD` | 临时 keychain 密码（任意随机串） |
| `ASC_KEY_ID` | App Store Connect API Key ID |
| `ASC_ISSUER_ID` | App Store Connect Issuer ID |
| `ASC_PRIVATE_KEY` | `AuthKey_<KEY_ID>.p8` 的 base64 |

另外，开发者账号里必须已注册 xcconfig 里那个 App Group（默认
`group.33WRMMC62L.cn.anwen.IClick`）；Xcode 能自动创建 profile，但不会替你创建 App Group。

仓库变量 `DEVELOPMENT_TEAM` 可以覆盖 xcconfig 里的 Team ID，App Group 会跟着一起变。

## 改动原则

- **不改变现有 UI 风格**：不要新增 Section、弹窗、开关或改动词条，除非先讨论。
- 数据持久化只有一个写者：主应用。扩展是只读消费者（见 `ARCHITECTURE.md`）。
- 破坏性文件操作必须可恢复（废纸篓），并经过 `Utils.isProtectedFolder` 检查。
- 修改配置读写、窗口入口、IPC 时，先看 `ARCHITECTURE.md` 里的不变量，并补一条 smoke test。
- 提交信息用中文，说明“为什么”而不是只写“改了什么”。

## 报问题

请用 issue 模板，并附上 `diagnostics.log`（路径见模板）。里面会包含你操作过的文件路径；
如果介意，请先自行脱敏。
