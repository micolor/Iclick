//
//  main.swift
//  IClick smoke tests
//
//  只测不依赖界面的纯逻辑：消息解码、配置写入语义、路径保护、模型编解码。
//  用 scripts/smoke-test.sh 编译运行；CI 里也会跑。
//

import AppKit
import Foundation
import Darwin

// 手动验证崩溃标记：`.build/smoke --crash-test` 会先写一行标记，再按默认方式崩溃。
// 仅用于本地排查，不参与普通 smoke test。
if CommandLine.arguments.contains("--crash-test") {
    DiagnosticLog.shared.installCrashHandlers()
    DiagnosticLog.shared.writeSync("crash test: raising SIGABRT")
    raise(SIGABRT)
}

var failures = 0

@MainActor
func check(_ condition: Bool, _ name: String) {
    if condition {
        print("PASS  \(name)")
    } else {
        print("FAIL  \(name)")
        failures += 1
    }
}

// MARK: - MessagePayload 解码

let fullJSON = #"{"action":"open","target":["/tmp/a","/tmp/b"],"rid":"abc","trigger":"ctx-items"}"#
do {
    let payload = try JSONDecoder().decode(MessagePayload.self, from: Data(fullJSON.utf8))
    check(payload.action == "open" && payload.target.count == 2 && payload.rid == "abc" && payload.trigger == "ctx-items",
          "MessagePayload 完整字段")
} catch {
    check(false, "MessagePayload 完整字段（解码抛错: \(error)）")
}

let partialJSON = #"{"action":"heartbeat"}"#
do {
    let payload = try JSONDecoder().decode(MessagePayload.self, from: Data(partialJSON.utf8))
    check(payload.action == "heartbeat" && payload.target.isEmpty && payload.rid.isEmpty && payload.trigger.isEmpty,
          "MessagePayload 缺字段时用默认值")
    check(payload.messageID.isEmpty, "MessagePayload 旧消息 messageID 为空")
} catch {
    check(false, "MessagePayload 缺字段时用默认值（解码抛错: \(error)）")
}

do {
    let json = #"{"action":"open","messageID":"m-1"}"#
    let payload = try JSONDecoder().decode(MessagePayload.self, from: Data(json.utf8))
    check(payload.messageID == "m-1", "MessagePayload 保留 messageID")
} catch {
    check(false, "MessagePayload 保留 messageID（解码抛错: \(error)）")
}

// MARK: - 可靠投递去重

do {
    var dedupe = MessageDeduplicator(capacity: 3)
    check(dedupe.accept("a"), "去重: 第一次接受 a")
    check(dedupe.accept("b"), "去重: 第一次接受 b")
    check(!dedupe.accept("a"), "去重: 重复的 a 被拒绝")
    check(dedupe.accept(""), "去重: 空 ID 放行")
    check(dedupe.accept("c"), "去重: 第一次接受 c")
    check(dedupe.accept("d"), "去重: 容量满后接受 d")
    check(dedupe.accept("a"), "去重: 被淘汰的 a 可以再次接受")
}

// MARK: - 配置写入语义

do {
    let base: [String: Any] = ["keep": "v1", "removeMe": 1, Key.configVersion: 3]
    let result = SharedSettings.applying(
        ["keep": "v2", "removeMe": nil, "new": 42],
        to: base,
        bumpVersion: true
    )
    check(result.dictionary["keep"] as? String == "v2", "配置写入: 覆盖已有键")
    check(result.dictionary["new"] as? Int == 42, "配置写入: 新增键")
    check(result.dictionary["removeMe"] == nil, "配置写入: nil 值删除键")
    check(result.dictionary[Key.configVersion] as? Int == 4, "配置写入: 版本号只 +1")
    check(result.version == 4, "配置写入: 返回递增后的版本号")
}

do {
    let base: [String: Any] = [Key.configVersion: 7, "keep": true]
    let result = SharedSettings.applying(["keep": false], to: base, bumpVersion: false)
    check(result.dictionary[Key.configVersion] as? Int == 7, "配置写入: 不递增时版本号不变")
    check(result.version == nil, "配置写入: 不递增时返回 nil")
}

do {
    let result = SharedSettings.applying([:], to: [:], bumpVersion: true)
    check(result.dictionary[Key.configVersion] as? Int == 1, "配置写入: 没有版本键时从 1 开始")
}

do {
    let removal = SharedSettings.removalValues(forKeys: ["x", "y"])
    check(removal.count == 2, "配置删除: 为每个键生成删除标记")
    let result = SharedSettings.applying(removal, to: ["x": 1, "y": 2, "z": 3], bumpVersion: false)
    check(result.dictionary["x"] == nil && result.dictionary["y"] == nil, "配置删除: 批量删除指定键")
    check(result.dictionary["z"] as? Int == 3, "配置删除: 保留其它键")
}

// MARK: - 受保护目录判断

check(Utils.isProtectedFolder("/System"), "受保护: /System")
check(Utils.isProtectedFolder("/system"), "受保护: 大小写不敏感")
check(Utils.isProtectedFolder("/System/../System"), "受保护: 规范化 ..")
check(Utils.isProtectedFolder(Utils.getRealHomeDir() + "/Desktop"), "受保护: ~/Desktop")
check(Utils.isProtectedFolder("~/Desktop"), "受保护: 字面 ~/Desktop")
check(Utils.isProtectedFolder(Utils.getRealHomeDir()), "受保护: 家目录本身")
check(Utils.isProtectedFolder("~/"), "受保护: 字面家目录")
check(Utils.isProtectedFolder(""), "空路径按危险处理")
check(!Utils.isProtectedFolder("/tmp"), "不受保护: /tmp")
check(!Utils.isProtectedFolder(Utils.getRealHomeDir() + "/Documents"), "不受保护: ~/Documents")

// MARK: - 移动到常用目录的路径判断

check(Utils.shouldSkipMove(sourcePath: "/tmp/a", destinationPath: "/tmp/a"), "移动: 相同路径跳过")
check(Utils.shouldSkipMove(sourcePath: "/tmp/a/file.txt", destinationPath: "/tmp/a"), "移动: 已在目标目录内跳过")
check(Utils.shouldSkipMove(sourcePath: "/tmp/a/../a/file.txt", destinationPath: "/tmp/a"), "移动: 规范化后仍在目标目录内跳过")
check(Utils.shouldSkipMove(sourcePath: "/tmp/a", destinationPath: "/tmp/a/sub"), "移动: 目标在源目录内跳过")
check(Utils.shouldSkipMove(sourcePath: "/tmp/a", destinationPath: "/tmp/a/../a/sub"), "移动: 规范化后目标在源目录内跳过")
check(!Utils.shouldSkipMove(sourcePath: "/tmp/a/file.txt", destinationPath: "/tmp/b"), "移动: 不同目录允许")
check(!Utils.shouldSkipMove(sourcePath: "/tmp/a/sub/file.txt", destinationPath: "/tmp/a/other"), "移动: 同级子目录之间允许")

check(Utils.isSystemFolder("/Applications"), "系统目录: /Applications")
check(Utils.isSystemFolder("/Library"), "系统目录: /Library")
check(!Utils.isSystemFolder(Utils.getRealHomeDir() + "/Desktop"), "桌面不是系统目录（允许整目录隐藏）")

// MARK: - 模型编解码往返

do {
    let app = OpenWithApp(id: "com.example.Test", appURL: URL(fileURLWithPath: "/Applications/Test.app"))
    let data = try PropertyListEncoder().encode([app])
    let decoded = try PropertyListDecoder().decode([OpenWithApp].self, from: data)
    check(decoded.count == 1
            && decoded[0].id == "com.example.Test"
            && decoded[0].url.path == "/Applications/Test.app",
          "OpenWithApp 编解码往返")
} catch {
    check(false, "OpenWithApp 编解码往返（抛错: \(error)）")
}

do {
    let data = try PropertyListEncoder().encode([RCAction.copyPath])
    let decoded = try PropertyListDecoder().decode([RCAction].self, from: data)
    check(decoded.count == 1 && decoded[0].id == "copy-path", "RCAction 编解码往返")
} catch {
    check(false, "RCAction 编解码往返（抛错: \(error)）")
}

do {
    let file = NewFile(ext: ".md", name: "Markdown", idx: 0, icon: "doc.text", id: "newfile.md")
    let data = try PropertyListEncoder().encode([file])
    let decoded = try PropertyListDecoder().decode([NewFile].self, from: data)
    check(decoded.count == 1 && decoded[0].id == "newfile.md" && decoded[0].ext == ".md",
          "NewFile 编解码往返")
} catch {
    check(false, "NewFile 编解码往返（抛错: \(error)）")
}

// 默认 App 的 id 固定（跨进程匹配依赖它）；环境里装没装这些 App 不影响断言。
check(OpenWithApp.defaultApps.allSatisfy { $0.id.contains(".") }, "默认 App 使用固定 bundle id")

// MARK: - 文件类型图标解析

func fileType(ext: String, icon: String) -> NewFile {
    NewFile(ext: ext, name: "T", idx: 0, icon: icon)
}
check(NewFile.resolvedSymbolName(for: fileType(ext: ".txt", icon: "star.fill")) == "star.fill",
      "图标解析: 自定义 SF Symbol 生效")
check(NewFile.resolvedSymbolName(for: fileType(ext: ".md", icon: "icon-file-md")) == NewFile.sfSymbolName(for: ".md"),
      "图标解析: Asset 名回退到扩展名默认")
check(NewFile.resolvedSymbolName(for: fileType(ext: ".txt", icon: "")) == "doc.text",
      "图标解析: 空图标回退")
check(NewFile.resolvedSymbolName(for: fileType(ext: ".txt", icon: "/tmp/icon.png")) == "doc.text",
      "图标解析: 图片路径回退")
check(NewFile.iconSource(for: fileType(ext: ".txt", icon: "/tmp/icon.png")) == .path("/tmp/icon.png"),
      "图标来源: 图片路径")
// 冒烟测试是独立 CLI，没有 App 的 Assets.car：asset 名在这里不可用，
// 此时应回退到扩展名默认符号；在真实 App 里则会走 .asset 分支。
if NSImage(named: "icon-file-md") != nil {
    check(NewFile.iconSource(for: fileType(ext: ".md", icon: "icon-file-md")) == .asset("icon-file-md"),
          "图标来源: Asset 名称")
} else {
    check(NewFile.iconSource(for: fileType(ext: ".md", icon: "icon-file-md"))
          == .symbol(NewFile.sfSymbolName(for: ".md")),
          "图标来源: Asset 不可用时回退（CLI 无 Assets.car）")
}
check(NewFile.iconSource(for: fileType(ext: ".txt", icon: "star.fill")) == .symbol("star.fill"),
      "图标来源: 自定义 SF Symbol")

// MARK: - 复制/移动同名冲突命名

func uniqueName(_ name: String, taken: Set<String>) -> String {
    Utils.uniqueFileName(for: name) { taken.contains($0) }
}

check(uniqueName("a.txt", taken: []) == "a.txt", "重名: 未冲突保留原名")
check(uniqueName("a.txt", taken: ["a.txt"]) == "a 1.txt", "重名: 普通扩展名加序号")
check(uniqueName("a.txt", taken: ["a.txt", "a 1.txt"]) == "a 2.txt", "重名: 连续冲突递增")
check(uniqueName("README", taken: ["README"]) == "README 1", "重名: 无扩展名不补点")
check(uniqueName("archive.tar.gz", taken: ["archive.tar.gz"]) == "archive.tar 1.gz",
      "重名: 多级扩展名序号在最后扩展名前")
check(uniqueName(".gitignore", taken: [".gitignore"]) == ".gitignore 1", "重名: 隐藏文件不补点")
check(uniqueName("a.txt", taken: ["a 1.txt"]) == "a.txt", "重名: 只判断原名，未占用直接返回")

// MARK: - 更新包安全校验

do {
    let tmp = FileManager.default.temporaryDirectory
        .appendingPathComponent("iclick-sha-\(UUID().uuidString).bin")
    try Data("abc".utf8).write(to: tmp)
    defer { try? FileManager.default.removeItem(at: tmp) }

    // "abc" 的标准 SHA-256，与 shasum -a 256 一致
    let expected = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
    check((try? UpdateVerifier.sha256Hex(ofFileAt: tmp)) == expected, "更新校验: SHA-256 计算正确")

    var accepted = true
    do { try UpdateVerifier.verifySHA256(fileURL: tmp, expectedHex: expected.uppercased()) }
    catch { accepted = false }
    check(accepted, "更新校验: SHA-256 匹配放行（大小写不敏感）")

    var rejected = false
    do { try UpdateVerifier.verifySHA256(fileURL: tmp, expectedHex: String(repeating: "0", count: 64)) }
    catch { rejected = true }
    check(rejected, "更新校验: SHA-256 不匹配拒绝")
} catch {
    check(false, "更新校验: 准备临时文件失败（\(error)）")
}

// 任何一个 bundle id 不同的应用都必须被拦住 —— 这是「换包」攻击的最小防线。
// CI runner 上没有安装本应用，因此用系统自带应用做样本（不同 macOS 版本路径不同，
// 逐个探测；全都没有才跳过）。
let foreignAppCandidates = [
    "/Applications/Safari.app",
    "/System/Applications/Safari.app",
    "/System/Applications/Utilities/Terminal.app",
    "/Applications/Utilities/Terminal.app",
]
let foreignApp = foreignAppCandidates
    .map { URL(fileURLWithPath: $0) }
    .first { FileManager.default.fileExists(atPath: $0.path) }
if let foreignApp = foreignApp {
    var idRejected = false
    do {
        try UpdateVerifier.verifyAppBundle(
            foreignApp,
            expectedBundleID: "cn.anwen.IClick",
            // bundle id 检查先失败，这里的 Team ID 不会参与判断。
            expectedTeamID: "IRRELEVANT"
        )
    } catch { idRejected = true }
    check(idRejected, "更新校验: bundle id 不一致拒绝")

    var emptyRejected = false
    do {
        try UpdateVerifier.verifyAppBundle(foreignApp, expectedBundleID: "", expectedTeamID: "IRRELEVANT")
    } catch { emptyRejected = true }
    check(emptyRejected, "更新校验: 读不到当前应用标识时拒绝")
} else {
    print("SKIP  更新校验: 找不到系统应用样本，跳过 bundle id 断言")
}

// 本地安装副本的正向断言：签名有效、Team ID 一致时放行；Team ID 不一致必须拒绝。
// CI runner 上没有安装本应用，这里跳过（不记为失败）。
let installedApp = URL(fileURLWithPath: "/Applications/Iclick.app")
if FileManager.default.fileExists(atPath: installedApp.path) {
    // Team ID 从已安装副本的签名里读，不在测试里写死 —— 否则改 xcconfig 后
    // 这个正向断言会无缘无故失败。
    if let installedTeam = UpdateVerifier.teamIdentifier(of: installedApp), !installedTeam.isEmpty {
        do {
            try UpdateVerifier.verifyAppBundle(
                installedApp,
                expectedBundleID: "cn.anwen.IClick",
                expectedTeamID: installedTeam
            )
            check(true, "更新校验: 合法更新包通过")
        } catch {
            check(false, "更新校验: 合法更新包通过（抛错: \(error.localizedDescription)）")
        }

        var teamRejected = false
        do {
            try UpdateVerifier.verifyAppBundle(
                installedApp,
                expectedBundleID: "cn.anwen.IClick",
                expectedTeamID: installedTeam + "X"
            )
        } catch { teamRejected = true }
        check(teamRejected, "更新校验: 签名主体不一致拒绝")
    } else {
        print("SKIP  更新校验: 读不到已安装副本的 Team ID，跳过签名断言")
    }
} else {
    print("SKIP  更新校验: /Applications/Iclick.app 不存在，跳过签名断言")
}

// MARK: - 更新包资产选择

check(UpdateAssetSelector.pickIndex(from: ["a.dmg", "b.app.zip"]) == 1, "更新包: 优先 .app.zip")
check(UpdateAssetSelector.pickIndex(from: ["a.dmg"]) == 0, "更新包: 只有 dmg 时选 dmg")
check(UpdateAssetSelector.pickIndex(from: ["A.DMG"]) == 0, "更新包: 后缀大小写不敏感")
check(UpdateAssetSelector.pickIndex(from: ["a.zip", "b.pkg"]) == nil, "更新包: 没有可安装包返回 nil")

print("")
if failures == 0 {
    print("全部通过")
    exit(0)
} else {
    print("\(failures) 项失败")
    exit(1)
}
