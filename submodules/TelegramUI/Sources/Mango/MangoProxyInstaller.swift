import Foundation
import UIKit
import TelegramCore
import AccountContext
import MangoSettings

/// 把内置「代理链接」写进 Telegram 的代理设置
///
/// 之前只把拉取到的代理展示在设置页，没有真正写入 ProxySettings，所以首次启动仍然直连，
/// 在无法直连的网络环境下会一直提示 “Please check your Internet connection”。
/// 这里在启动时把内置/远程代理合并进代理列表并启用；远程列表拉取成功后、以及首次回到前台时再执行一次。
enum MangoProxyInstaller {
    private static var didApplyThisLaunch = false
    private static weak var weakContext: AccountContext?

    static func applyIfNeeded(context: AccountContext) {
        weakContext = context
        guard !didApplyThisLaunch else {
            return
        }
        didApplyThisLaunch = true
        apply(context: context)
        // 首次回到前台时再补一次，避免启动早期写入被其它初始化覆盖
        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main, using: { _ in
            if let context = MangoProxyInstaller.weakContext {
                MangoProxyInstaller.apply(context: context)
            }
        })
    }

    static func servers(from entries: [MangoProxyEntry]) -> [ProxyServerSettings] {
        var result: [ProxyServerSettings] = []
        for entry in entries {
            guard let spec = MangoRemoteConfig.parseProxyLink(entry.url) else {
                continue
            }
            let server: ProxyServerSettings
            if let secretHex = spec.secretHex, let secret = MangoRemoteConfig.hexData(secretHex) {
                server = ProxyServerSettings(host: spec.host, port: spec.port, connection: .mtp(secret: secret))
            } else if let username = spec.username {
                server = ProxyServerSettings(host: spec.host, port: spec.port, connection: .socks5(username: username, password: spec.password))
            } else {
                continue
            }
            if !result.contains(server) {
                result.append(server)
            }
        }
        return result
    }

    static func apply(context: AccountContext) {
        // 代理关系到能不能连上服务器，不跟随「远程配置」开关
        let entries = MangoRemoteConfig.proxies
        let servers = servers(from: entries)
        guard !servers.isEmpty else {
            MangoRemoteConfig.recordProxyInstall("解析失败：条目 \(entries.count) 条，可用 0 条")
            return
        }

        let _ = updateProxySettingsInteractively(accountManager: context.sharedContext.accountManager, { current in
            var updated = current
            var didAdd = false
            for server in servers where !updated.servers.contains(server) {
                updated.servers.append(server)
                didAdd = true
            }
            if didAdd {
                updated.enabled = true
                if updated.activeServer == nil {
                    updated.activeServer = servers[0]
                }
            } else if updated.enabled, let active = updated.activeServer, !updated.servers.contains(active) {
                updated.activeServer = servers[0]
            }
            let formatter = DateFormatter()
            formatter.dateFormat = "MM-dd HH:mm:ss"
            MangoRemoteConfig.recordProxyInstall("\(formatter.string(from: Date())) 解析 \(entries.count) 条，可用 \(servers.count) 条，现有 \(updated.servers.count) 条，启用=\(updated.enabled)")
            return updated
        }).start()
    }
}
