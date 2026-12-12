import AppKit
import Foundation
import UniformTypeIdentifiers
import os.log

public class Utils {
    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Utils", category: "utils")

    /// 判断路径本身是否是受保护目录（含用户目录，只看自身，不匹配其子项）。
    /// 用于删除等破坏性操作 —— 落在 ~/Desktop 上同样危险。
    public static func isProtectedFolder(_ path: String) -> Bool {
        isFolder(path, in: Constants.protectedDirs)
    }

    /// 判断路径本身是否落在**系统目录**上（只看自身，不匹配其子项）。
    ///
    /// 比 isProtectedFolder 窄：**不含用户目录**（~/Desktop、~/Applications）。
    /// 用于「隐藏该目录下的全部子项」这类批量操作 —— 那在用户自己的目录里是正当需求
    /// （就想要个干净桌面），只有在系统目录上才只可能是误操作。
    /// bd1f356 曾在这里误用 isProtectedFolder，导致桌面上右键「隐藏」变成静默无操作。
    public static func isSystemFolder(_ path: String) -> Bool {
        isFolder(path, in: Constants.systemDirs)
    }

    /// 两个判断共用的规范化 + 比对，避免两处各写一份日后漂移
    private static func isFolder(_ path: String, in list: [String]) -> Bool {
        // 先规范化：展开 ~、折叠 . 与 .. 与重复斜杠，避免 "/System/../System" 这类写法绕过
        let expanded = (path as NSString).expandingTildeInPath
        var normalized = (expanded as NSString).standardizingPath
        while normalized.count > 1 && normalized.hasSuffix("/") { normalized.removeLast() }
        // 空路径无从判断，按危险处理
        if normalized.isEmpty { return true }

        return list.contains { protectedDir in
            var dir = protectedDir
            while dir.count > 1 && dir.hasSuffix("/") { dir.removeLast() }
            // 大小写不敏感：APFS 默认大小写不敏感，/system 与 /System 是同一个目录
            return normalized.compare(dir, options: .caseInsensitive) == .orderedSame
        }
    }

    public static func getRealHomeDir() -> String {
        let fullPath = NSHomeDirectory()
        let components = fullPath.components(separatedBy: "/")
        let limitedComponents = Array(components.prefix(3))
        return limitedComponents.joined(separator: "/")
    }

    /// 「移动到常用目录」前的安全检查：返回 true 表示这次移动应跳过。
    ///
    /// 覆盖三种无效/危险情况：
    /// 1. 源就是目标本身；
    /// 2. 源已经位于目标目录内部（包括父目录等于目标目录）；
    /// 3. 目标位于源目录内部 —— 把文件夹移进自己的子目录。
    /// 路径先 standardized，避免 `/a/../a` 这类写法绕过判断。
    public static func shouldSkipMove(sourcePath: String, destinationPath: String) -> Bool {
        let source = URL(fileURLWithPath: sourcePath).standardizedFileURL.path
        let destination = URL(fileURLWithPath: destinationPath).standardizedFileURL.path
        if source == destination { return true }
        let sourcePrefix = source.hasSuffix("/") ? source : source + "/"
        let destPrefix = destination.hasSuffix("/") ? destination : destination + "/"
        return source.hasPrefix(destPrefix) || destination.hasPrefix(sourcePrefix)
    }

    /// 为复制/移动生成不冲突的目标文件名（纯逻辑，便于回归测试）。
    ///
    /// - `a.txt` 冲突 → `a 1.txt`
    /// - 无扩展名 `README` → `README 1`（不能产生 `README 1.`）
    /// - 多级扩展名 `a.tar.gz` → `a.tar 1.gz`（序号插在最后一个扩展名前）
    /// - 隐藏文件 `.gitignore` 按无扩展名处理 → `.gitignore 1`
    ///
    /// - Parameters:
    ///   - fileName: 原始文件名（含扩展名）
    ///   - isTaken: 判断目标目录中该名字是否已被占用
    /// - Returns: 未占用时返回原名，否则返回第一个可用的 `base N.ext`
    public static func uniqueFileName(for fileName: String, isTaken: (String) -> Bool) -> String {
        guard isTaken(fileName) else { return fileName }
        let ext = (fileName as NSString).pathExtension
        let base: String
        if !ext.isEmpty && fileName.hasSuffix("." + ext) {
            base = String(fileName.dropLast(ext.count + 1))
        } else {
            base = fileName
        }
        let suffix = ext.isEmpty ? "" : ".\(ext)"
        var counter = 1
        while true {
            let candidate = "\(base) \(counter)\(suffix)"
            if !isTaken(candidate) { return candidate }
            counter += 1
        }
    }

    /// 以无 Dock 图标（.accessory）身份运行时，NSOpenPanel.runModal() 可能不会
    /// 顶到前面：面板躲在别的窗口后面，用户看到的是「点了按钮没反应」，而且模态
    /// 循环已经占住了应用。这里临时切到 .regular 并激活，关闭后恢复原来的策略。
    /// （CommonDirsSettingTabView 里原本就是这段逻辑，另外几个面板漏了。）
    @MainActor
    static func runOpenPanel(_ configure: (NSOpenPanel) -> Void) -> URL? {
        let oldPolicy = NSApp.activationPolicy()
        if oldPolicy != .regular {
            NSApp.setActivationPolicy(.regular)
        }
        NSApp.activate(ignoringOtherApps: true)

        let panel = NSOpenPanel()
        configure(panel)
        let response = panel.runModal()

        if oldPolicy != .regular {
            NSApp.setActivationPolicy(oldPolicy)
        }
        return response == .OK ? panel.url : nil
    }

    /// 自定义图标的存放目录。
    ///
    /// 必须落在 **App Group 容器**里。FinderSync 扩展是沙盒进程，读不到
    /// `~/Library/Application Support`（那是主应用的真实路径，不是它的容器），
    /// 图标存在那儿时扩展里的 `NSImage(contentsOfFile:)` 恒为 nil ——
    /// 表现是设置界面里图标正常、Finder 右键菜单里静默变回系统图标。
    /// 扩展的 entitlements 里已经有同一个 App Group 的访问权限（见 Config/Shared.xcconfig）。
    ///
    /// `containerURL(forSecurityApplicationGroupIdentifier:)` 在这里不能用：主应用**没有**
    /// 沙盒，也就没有该 entitlement，这个 API 会返回 nil，所以直接拼标准路径。
    ///
    /// 返回 nil = 群组容器不可用。此时**不能**退到 Application Support：
    /// 扩展读不到那里，结果就是设置里图标正常、Finder 里静默变回系统图标，
    /// 而且这个坏路径已经被写进配置。宁可让调用方保持原图标，也不制造静默故障。
    static var customIconsDir: URL? {
        let fm = FileManager.default
        let groupDir = fm.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Group Containers")
            .appendingPathComponent(Constants.suitName)
        if !fm.fileExists(atPath: groupDir.path) {
            do {
                try fm.createDirectory(at: groupDir, withIntermediateDirectories: true)
            } catch {
                logger.error("App Group 容器不可用，无法保存自定义图标: \(error.localizedDescription)")
                return nil
            }
        }
        return groupDir.appendingPathComponent("CustomIcons")
    }

    // MARK: - 自定义图标缓存

    /// 自定义图标文件（用户从设置里选的图片）的「路径 + mtime」缓存。
    ///
    /// 设置列表在开关切换 / 拖拽排序时整屏重绘，Finder 每次重建菜单也会取图标；
    /// 原来这三处都是 `NSImage(contentsOfFile:)`，每次同步读盘 + 解码。
    /// 文件内容变了 mtime 就变，同一路径不会把旧图复用给新文件。
    private final class IconCache: @unchecked Sendable {
        private let limit: Int
        private let lock = NSLock()
        private var images: [String: NSImage] = [:]
        private var order: [String] = []

        init(limit: Int) {
            self.limit = limit
        }

        func image(for key: String) -> NSImage? {
            lock.lock()
            defer { lock.unlock() }
            guard let image = images[key] else { return nil }
            if let idx = order.firstIndex(of: key) { order.remove(at: idx) }
            order.append(key)
            return image
        }

        func insert(_ image: NSImage, for key: String) {
            lock.lock()
            defer { lock.unlock() }
            images[key] = image
            order.removeAll { $0 == key }
            order.append(key)
            while order.count > limit {
                images.removeValue(forKey: order.removeFirst())
            }
        }
    }

    /// 正常配置远达不到这个量；上限只为防止长时间运行后无界增长。
    private static let customIconCache = IconCache(limit: 64)

    /// 读取用户自定义的图标文件，按「路径 + 修改时间」缓存解码结果。
    /// 返回 nil 表示文件不存在或读不出图片（调用方自行回退）。
    static func customIcon(forPath path: String) -> NSImage? {
        let attrs = try? FileManager.default.attributesOfItem(atPath: path)
        let mtime = (attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let key = "\(path):\(mtime)"
        if let cached = customIconCache.image(for: key) { return cached }
        guard let image = NSImage(contentsOfFile: path) else { return nil }
        customIconCache.insert(image, for: key)
        return image
    }

    // MARK: - SF Symbol 着色渲染缓存

    /// 着色 SF Symbol（分层 / palette 渲染）的结果缓存。
    ///
    /// 设置列表拖拽排序时整屏重绘、Finder 每次重建菜单都会走渲染；
    /// `NSImage.withSymbolConfiguration(_:)` 每次都是真实的光栅化工作，
    /// 同一个图标一秒内可能被重复渲染几十次。key 覆盖所有影响输出的参数
    /// （符号名、颜色分量、字号、字重、渲染方式、是否归一到菜单尺寸），
    /// 输入相同则输出必然相同，复用同一个 NSImage 不改变观感。
    ///
    /// 渲染本身只在主线程发生；缓存加锁是为了让「读 key → 查缓存」这一步
    /// 在任何调用入口都安全，锁的成本远低于重复光栅化。
    nonisolated(unsafe) private static var tintedSymbolCache: [String: NSImage] = [:]
    /// 插入顺序即访问顺序（命中时移到末尾），淘汰最久未用的。
    nonisolated(unsafe) private static var tintedSymbolOrder: [String] = []
    /// 正常配置远达不到这个量；设上限只为防止长时间运行后无限增长。
    private static let tintedSymbolCacheLimit = 256
    private static let tintedSymbolLock = NSLock()

    static func tintedSymbol(
        named name: String,
        color: NSColor,
        size: CGFloat,
        weight: NSFont.Weight = .regular,
        hierarchical: Bool = true,
        normalizeToMenuSize: Bool = false
    ) -> NSImage? {
        // 用解析后的 RGB 做 key：动态色（secondaryLabelColor / controlAccentColor）
        // 在浅色/深色或不同强调色下分量不同，避免把一种外观的渲染结果复用到另一种。
        let colorHex = color.usingColorSpace(.sRGB).map { c in
            String(format: "#%02X%02X%02X",
                   Int(round(c.redComponent * 255)),
                   Int(round(c.greenComponent * 255)),
                   Int(round(c.blueComponent * 255)))
        } ?? "?"
        let key = "\(name):\(colorHex):\(size):\(weight.rawValue):\(hierarchical):\(normalizeToMenuSize)"

        tintedSymbolLock.lock()
        if let cached = tintedSymbolCache[key] {
            if let idx = tintedSymbolOrder.firstIndex(of: key) {
                tintedSymbolOrder.remove(at: idx)
            }
            tintedSymbolOrder.append(key)
            tintedSymbolLock.unlock()
            return cached
        }
        tintedSymbolLock.unlock()

        guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil) else {
            return nil
        }
        var config = NSImage.SymbolConfiguration(pointSize: size, weight: weight)
        if hierarchical {
            config = config.applying(NSImage.SymbolConfiguration(hierarchicalColor: color))
        } else {
            config = config.applying(NSImage.SymbolConfiguration(paletteColors: [color]))
        }
        guard let tinted = symbol.withSymbolConfiguration(config) else { return nil }
        tinted.isTemplate = false
        if normalizeToMenuSize {
            // Finder 菜单图标统一到 16×16 画布，保证菜单里视觉大小一致
            tinted.size = NSSize(width: 16, height: 16)
        }

        tintedSymbolLock.lock()
        tintedSymbolCache[key] = tinted
        tintedSymbolOrder.removeAll { $0 == key }
        tintedSymbolOrder.append(key)
        while tintedSymbolOrder.count > tintedSymbolCacheLimit {
            let oldest = tintedSymbolOrder.removeFirst()
            tintedSymbolCache.removeValue(forKey: oldest)
        }
        tintedSymbolLock.unlock()
        return tinted
    }

    // MARK: - 文件 / 应用图标缓存

    /// 按路径缓存系统图标。
    ///
    /// `NSWorkspace.shared.icon(forFile:)` 每次都会走 Icon Services；设置列表在
    /// 开关切换、拖拽排序时整屏重绘，同一个 App 的图标一帧里可能被取好几次。
    /// 图标随应用更新而变化的概率很低，进程内复用即可。
    nonisolated(unsafe) private static var fileIconCache: [String: NSImage] = [:]
    nonisolated(unsafe) private static var fileIconOrder: [String] = []
    private static let fileIconCacheLimit = 128
    private static let fileIconLock = NSLock()

    static func fileIcon(forPath path: String) -> NSImage {
        fileIconLock.lock()
        if let cached = fileIconCache[path] {
            if let idx = fileIconOrder.firstIndex(of: path) {
                fileIconOrder.remove(at: idx)
            }
            fileIconOrder.append(path)
            fileIconLock.unlock()
            return cached
        }
        fileIconLock.unlock()

        let icon = NSWorkspace.shared.icon(forFile: path)
        fileIconLock.lock()
        fileIconCache[path] = icon
        fileIconOrder.removeAll { $0 == path }
        fileIconOrder.append(path)
        while fileIconOrder.count > fileIconCacheLimit {
            let oldest = fileIconOrder.removeFirst()
            fileIconCache.removeValue(forKey: oldest)
        }
        fileIconLock.unlock()
        return icon
    }

    /// 从 NSOpenPanel 选择图片并复制到自定义图标目录，返回目标路径
    @MainActor
    @discardableResult
    static func pickAndCopyIcon() -> String? {
        guard let picked = runOpenPanel({ panel in
            panel.title = "选择图标"
            panel.allowedContentTypes = [.image]
            panel.allowsMultipleSelection = false
            panel.canChooseDirectories = false
        }) else { return nil }
        let url = picked

        guard let iconsDir = customIconsDir else { return nil }
        let fm = FileManager.default
        let desired = iconsDir.appendingPathComponent(url.lastPathComponent)

        do {
            try fm.createDirectory(at: iconsDir, withIntermediateDirectories: true)

            // 同名文件不能无条件覆盖：另一个 App / 子菜单可能正引用着这个路径，
            // 用户给 B 选了同名的 icon.png，A 的图标会跟着变。
            // 内容相同就复用原路径；内容不同则换一个唯一的文件名。
            var dest = desired
            if fm.fileExists(atPath: desired.path) {
                // 只有两边都成功读出来且逐字节相同时才复用；任一边读取失败都不能
                // 当成「相同」（nil == nil 会错误地返回一个可能不可用的旧路径）。
                if let old = try? Data(contentsOf: desired),
                   let new = try? Data(contentsOf: url),
                   old == new {
                    return desired.path
                }
                let base = url.deletingPathExtension().lastPathComponent
                let ext = url.pathExtension
                var n = 1
                repeat {
                    let name = ext.isEmpty ? "\(base)-\(n)" : "\(base)-\(n).\(ext)"
                    dest = iconsDir.appendingPathComponent(name)
                    n += 1
                    if n > 1000 { throw CocoaError(.fileWriteFileExists) }
                } while fm.fileExists(atPath: dest.path)
            }

            try fm.copyItem(at: url, to: dest)
            return dest.path
        } catch {
            // 失败必须返回 nil，不能返回 dest.path。返回路径会让设置里记下一个并不存在
            // 的文件（三个调用点都是 `if let`，nil 会保持原图标不动），
            // 而症状又恰好是「设置界面看着正常、Finder 菜单里变回系统图标」这种静默故障 ——
            // 正是 customIconsDir 那条注释里描述的现象，别再制造一次。
            logger.error("复制自定义图标失败: \(url.path) -> \(error.localizedDescription)")
            return nil
        }
    }
}
