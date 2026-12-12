//
//  AppDelegate+Transfer.swift
//  IClick
//
//  复制 / 移动文件的公共实现，以及「移动到常用目录」动作。
//

import AppKit
import Foundation
import os.log

extension AppDelegate {
    enum TransferOperation: Sendable {
        case copy
        case move

        var label: String {
            switch self {
            case .copy: return "复制"
            case .move: return "移动"
            }
        }

        /// 诊断日志里使用的稳定标识（便于 grep，不受界面语言影响）。
        var key: String {
            switch self {
            case .copy: return "copy"
            case .move: return "move"
            }
        }
    }

    struct TransferOutcome: Sendable {
        var success = 0
        var failedPaths: [String] = []
    }

    /// 把选中的项目移动到常用目录（后台执行，同名时加序号）。
    ///
    /// 目标来自扩展的 `move-to:<path>` rid；主线程只做路径校验、通知和
    /// `isProcessingMove` 状态，真正的移动在后台队列。
    func moveSelectedItems(_ target: [String], to destinationPath: String) {
        guard !isProcessingMove else {
            logger.warning("moveSelectedItems 正在处理中，忽略重复请求")
            return
        }

        let decodedDest = destinationPath.removingPercentEncoding ?? destinationPath
        let destURL = URL(fileURLWithPath: decodedDest, isDirectory: true)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: destURL.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            deliverNotification(title: "移动失败", informativeText: "目标目录不存在或不是文件夹：\(decodedDest)")
            DiagnosticLog.shared.write("move-to missing dest=\(decodedDest)")
            return
        }

        // 只接受当前仍启用、且确实在常用路径列表里的目标：菜单可能是旧快照，
        // 或目标在设置里已被删除/禁用。不能让 rid 里的任意路径变成移动目的地。
        let destStandardPath = destURL.standardizedFileURL.path
        func isConfiguredDestination() -> Bool {
            appState.cdirs.contains {
                $0.enabled && $0.url.standardizedFileURL.path == destStandardPath
            }
        }
        var configured = isConfiguredDestination()
        if !configured {
            // 多副本 / 旧快照下，主应用内存里的 cdirs 可能过期；
            // 与 openApp 的处理一致，从磁盘重读一次再判断。
            appState.refresh()
            configured = isConfiguredDestination()
        }
        guard configured else {
            deliverNotification(title: "移动失败", informativeText: "目标已不在常用路径中，请重新添加后再试。")
            DiagnosticLog.shared.write("move-to rejected dest=\(destStandardPath)")
            return
        }

        var movable: [String] = []
        var skipped = 0
        for item in target {
            let path = item.removingPercentEncoding ?? item
            if Utils.shouldSkipMove(sourcePath: path, destinationPath: destURL.path) {
                skipped += 1
            } else {
                movable.append(path)
            }
        }
        guard !movable.isEmpty else {
            deliverNotification(
                title: "无需移动",
                informativeText: "选中的项目已经在「\(destURL.lastPathComponent)」中，或目标位于所选文件夹内部。"
            )
            return
        }

        isProcessingMove = true
        let destinationName = destURL.lastPathComponent
        // 捕获进 @Sendable 闭包前先转成不可变值，避免 Swift 6 的区域隔离报错。
        let filesToMove = movable
        let skippedCount = skipped
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let outcome = Self.transfer(files: filesToMove, to: destURL, operation: .move)
            DispatchQueue.main.async {
                self?.isProcessingMove = false
                self?.deliverMoveNotification(
                    outcome,
                    destinationName: destinationName,
                    skipped: skippedCount
                )
            }
        }
    }

    /// 后台：把一批文件复制/移动到一个目录。目标同名时加序号，绝不覆盖。
    /// 只依赖传入值，不读写任何 MainActor 状态。
    nonisolated static func transfer(
        files: [String],
        to destBaseURL: URL,
        operation: TransferOperation
    ) -> TransferOutcome {
        let fm = FileManager.default
        let log = Logger(subsystem: subsystem, category: "AppDelegate")
        var outcome = TransferOutcome()

        for filePath in files {
            let sourceURL = URL(fileURLWithPath: filePath)
            let fileName = sourceURL.lastPathComponent
            let ext = sourceURL.pathExtension
            // ext / nameWithoutExt 是循环不变量，移出冲突循环只算一次。
            let nameWithoutExt = (!ext.isEmpty && fileName.hasSuffix("." + ext))
                ? String(fileName.dropLast(ext.count + 1))
                : fileName

            var finalURL = destBaseURL.appendingPathComponent(fileName)
            var counter = 1
            while fm.fileExists(atPath: finalURL.path) {
                // 无扩展名时不能再补那个「.」，否则 "Photos" 会变成 "Photos 1."。
                let suffix = ext.isEmpty ? "" : ".\(ext)"
                finalURL = destBaseURL.appendingPathComponent("\(nameWithoutExt) \(counter)\(suffix)")
                counter += 1
            }

            do {
                switch operation {
                case .copy:
                    try fm.copyItem(at: sourceURL, to: finalURL)
                case .move:
                    try fm.moveItem(at: sourceURL, to: finalURL)
                }
                outcome.success += 1
                log.info("\(operation.label)成功: \(filePath) → \(finalURL.path)")
            } catch {
                outcome.failedPaths.append(filePath)
                log.error("\(operation.label)失败: \(filePath) -> \(error.localizedDescription)")
                DiagnosticLog.shared.write(
                    "transfer failed op=\(operation.key) path=\(filePath) "
                    + "dest=\(finalURL.path) err=\((error as NSError).code) \(error.localizedDescription)"
                )
            }
        }
        return outcome
    }

    /// 主线程：移动结果通知。
    private func deliverMoveNotification(
        _ outcome: TransferOutcome,
        destinationName: String,
        skipped: Int
    ) {
        let skippedText = skipped > 0 ? "，跳过 \(skipped) 项" : ""
        if outcome.failedPaths.isEmpty {
            deliverNotification(
                title: "移动完成",
                informativeText: "已移动 \(outcome.success) 项到「\(destinationName)」\(skippedText)。"
            )
            DiagnosticLog.shared.write(
                "move-to ok dest=\(destinationName) moved=\(outcome.success) skipped=\(skipped)"
            )
        } else {
            deliverNotification(
                title: "移动完成（部分失败）",
                informativeText: "成功 \(outcome.success) 项，失败 \(outcome.failedPaths.count) 项\(skippedText)。"
            )
            DiagnosticLog.shared.write(
                "move-to partial dest=\(destinationName) ok=\(outcome.success) "
                + "failed=\(outcome.failedPaths.count) skipped=\(skipped)"
            )
        }
    }
}
