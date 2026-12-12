//
//  UpdateVerifier.swift
//  IClick
//
//  更新包的安全校验：SHA-256、bundle 标识、代码签名与 Team ID。
//
//  这些判断是发版的最后一道防线，但原先全是 `UpdateManager` 的 private 方法，
//  只有真的点一次「检查更新」才会执行 —— 等于上线前无法验证。
//  抽成无状态工具后，`scripts/smoke-test.sh` 可以对着真实 app 直接断言：
//  换个 bundle id 的包会被拒、签名主体不一致会被拒。
//
//  只依赖 Foundation / CryptoKit / Security，不能放进 Shared/（扩展不链接这些框架）。
//

import CryptoKit
import Foundation
import Security

enum UpdateVerifier {
    enum Failure: LocalizedError, Equatable {
        case invalidAppBundle(String)
        case integrityCheckFailed(String)

        var errorDescription: String? {
            switch self {
            case .invalidAppBundle(let message), .integrityCheckFailed(let message):
                return message
            }
        }
    }

    /// 计算文件的 SHA-256（小写十六进制）。
    static func sha256Hex(ofFileAt fileURL: URL) throws -> String {
        let data = try Data(contentsOf: fileURL, options: .mappedIfSafe)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// 校验下载文件的 SHA-256（仅当 release 提供了 digest 时调用）。大小写不敏感。
    static func verifySHA256(fileURL: URL, expectedHex: String) throws {
        let actualHex = try sha256Hex(ofFileAt: fileURL)
        guard actualHex.caseInsensitiveCompare(expectedHex) == .orderedSame else {
            throw Failure.integrityCheckFailed("下载文件校验失败，可能已损坏或被篡改")
        }
    }

    /// 安装前的安全校验：必须是与当前应用同一个签名主体的合法副本。
    /// 没有这层校验时，任何被替换的 zip 都能直接覆盖已安装的应用。
    ///
    /// - Parameters:
    ///   - expectedBundleID: 当前应用的 bundle id；空值视为读不出，按失败处理
    ///   - expectedTeamID: 当前应用签名里的 Team ID；nil / 空值同样按失败处理
    ///     （ad-hoc 签名没有 Team ID，不能因为「取不到」就跳过这层校验）
    static func verifyAppBundle(
        _ appURL: URL,
        expectedBundleID: String,
        expectedTeamID: String?
    ) throws {
        // 1. bundle id 必须与当前应用一致
        guard !expectedBundleID.isEmpty,
              let bundle = Bundle(url: appURL),
              let newBundleID = bundle.bundleIdentifier else {
            throw Failure.invalidAppBundle("应用程序包无效或损坏")
        }
        guard newBundleID == expectedBundleID else {
            throw Failure.invalidAppBundle("应用程序标识不匹配，已中止安装")
        }

        // 2. 代码签名必须有效
        let codesign = Process()
        codesign.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        codesign.arguments = ["--verify", "--deep", "--strict", appURL.path]
        let errPipe = Pipe()
        codesign.standardOutput = Pipe()
        codesign.standardError = errPipe
        try codesign.run()
        codesign.waitUntilExit()
        guard codesign.terminationStatus == 0 else {
            let detail = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            throw Failure.integrityCheckFailed("更新包签名校验失败：\(detail)")
        }

        // 3. 签名 Team ID 必须与当前应用一致
        guard let expectedTeamID, !expectedTeamID.isEmpty,
              let newTeam = teamIdentifier(of: appURL) else {
            throw Failure.integrityCheckFailed("无法读取更新包或当前应用的签名主体，已中止安装")
        }
        guard newTeam == expectedTeamID else {
            throw Failure.integrityCheckFailed("更新包签名主体与当前应用不一致，已中止安装")
        }
    }

    /// 读取 bundle 的签名 Team ID；未签名或读取失败时返回 nil
    static func teamIdentifier(of bundleURL: URL) -> String? {
        var staticCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(bundleURL as CFURL, [], &staticCode) == errSecSuccess,
              let staticCode else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dict = info as? [String: Any] else { return nil }
        return dict[kSecCodeInfoTeamIdentifier as String] as? String
    }
}
