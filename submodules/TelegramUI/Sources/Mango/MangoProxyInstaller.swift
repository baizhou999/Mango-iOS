import Foundation
import TelegramCore
import AccountContext
import MangoSettings
import UrlHandling

/// 把内置「代理链接」写进 Telegram 的代理设置
///
/// 之前只把拉取到的代理展示在设置页，没有真正写入 ProxySettings，所以首次启动仍然直连，
/// 在无法直连的网络环境下会一直提示 “Please check your Internet connection”。
/// 这里在启动时把内置/远程代理合并进代理列表并启用；远程列表拉取成功后再次执行。
enum MangoProxyInstaller {
    private static var didApplyThisLaunch = false

    static func applyIfNeeded(context: AccountContext) {
        guard !didApplyThisLaunch else {
            return
        }
        didApplyThisLaunch = true
        apply(context: context)
    }

    static func apply(context: AccountContext) {
        guard MangoSettingsStore.shared.remoteConfigEnabled else {
            return
        }
        var servers: [ProxyServerSettings] = []
        for entry in MangoRemoteConfig.proxies {
            guard let url = URL(string: entry.url), let server = parseProxyUrl(sharedContext: context.sharedContext, url: url) else {
                continue
            }
            if !servers.contains(server) {
                servers.append(server)
            }
        }
        guard !servers.isEmpty else {
            return
        }

        let _ = updateProxySettingsInteractively(accountManager: context.sharedContext.accountManager, { current in
            var updated = current
            var didAdd = false
            for server in servers where !updated.servers.contains(server) {
                updated.servers.append(server)
                didAdd = true
            }
            // 只有确实新增了代理才启用，避免覆盖用户自己关掉代理的选择
            if didAdd {
                updated.enabled = true
                if updated.activeServer == nil {
                    updated.activeServer = servers[0]
                }
            } else if updated.enabled, let active = updated.activeServer, !updated.servers.contains(active) {
                updated.activeServer = servers[0]
            }
            return updated
        }).start()
    }
}
