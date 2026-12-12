//
//  SettingsWindow.swift
//  IClick
//
//  Created by 李旭 on 2024/9/25.
//

import SwiftUI

struct SettingsWindow: Scene {
    @ObservedObject var appState: AppState

    @EnvironmentObject var updateManager: UpdateManager

    let onAppear: () -> Void

    var body: some Scene {
        Window("Settings", id: Constants.settingsWindowID) {
            SettingsView()
                .environmentObject(appState)
                .background(SettingsWindowConfigurator())
                .onAppear {
                    onAppear()
                }
                .frame(minWidth: 800, minHeight: 500)
                .sheet(isPresented: $updateManager.showUpdateSheet) {
                    UpdateView(updateManager: updateManager)
                }
        }
        // 不要用 .contentSize：那会把窗口锁死在内容的理想尺寸上，绿灯因此变成
        // 「+」（只能缩放、不能全屏），与系统设置、Finder 等窗口的绿灯样式不一致。
        // 用默认的自动行为，窗口可自由调整、绿灯是可用的全屏按钮。
        .windowResizability(.automatic)
        .defaultSize(width: 800, height: 500)
        // 启动时不要把这个窗口开出来。
        // 手记：SwiftUI 的 Window 场景默认在每次进程启动时present一次，所以扩展
        // 一旦把主应用冷启动起来（launchHostApp），用户的屏幕上就会冒出设置窗口 ——
        // 这正是「右键点一下菜单项，管理界面就弹出来」的原因（2026-09-23 实测：
        // 冷启动后 1~12 秒窗口数稳定为 1，加 -ApplePersistenceIgnoreState YES 仍是 1，
        // 排除窗口状态恢复）。suppressed 只影响「启动时自动呈现」，
        // openWindow(id:) 照常能打开。
        //
        // 「用户自己双击应用 / 重开应用」的入口由 AppDelegate 负责：
        // didFinishLaunching（非扩展拉起、非登录项）和 applicationShouldHandleReopen
        // 会触发 SettingsCommands 里那条 Cmd+, 菜单项来打开本窗口。没有这一步，
        // 菜单栏图标一旦被关掉，suppressed 会让应用彻底失去入口。
        .defaultLaunchBehavior(.suppressed)
    }

}

/// 把设置窗口配置成「标准可缩放窗口」：绿灯应该是「进入全屏」的对角箭头，
/// 而不是受限的「+」。
///
/// SwiftUI 的 `Window` 场景 + `.defaultLaunchBehavior(.suppressed)` 下，
/// 窗口有时拿不到 `.fullScreenPrimary`，绿灯就退化成 zoom 按钮。
/// 仅靠 `.windowResizability(.automatic)` 不足以改变这一点（实测仍是「+」），
/// 必须在拿到 NSWindow 后显式补上窗口样式与集合行为。
private struct SettingsWindowConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        DispatchQueue.main.async { Self.configure(view.window) }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async { Self.configure(nsView.window) }
    }

    private static func configure(_ window: NSWindow?) {
        guard let window else { return }
        // 设置窗口不需要全屏，也不做一键放大：明确声明不支持全屏，
        // 并把绿灯禁用。否则系统会把它当成「可缩放但不可全屏」的窗口，
        // 悬停时显示一个误导性的「+」。
        guard window.standardWindowButton(.zoomButton)?.isEnabled != false else { return }
        window.collectionBehavior = [.managed, .fullScreenNone]
        window.standardWindowButton(.zoomButton)?.isEnabled = false
        DiagnosticLog.shared.write(
            "settings window: fullscreen disabled, behavior=\(window.collectionBehavior.rawValue)"
        )
    }
}
