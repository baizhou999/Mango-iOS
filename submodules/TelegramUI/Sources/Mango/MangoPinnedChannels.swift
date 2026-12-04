import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore
import AccountContext
import MangoSettings

// MARK: - 强制置顶频道
//
// 云端「置顶频道」列表里的频道，登录后自动用与聊天列表图钉（Pin）完全一致的方式置顶：
// 未加入的频道先加入，已经是置顶状态的不重复操作。

enum MangoPinnedChannels {
    private static let appliedSignatureKey = "mango.pinned.channels.signature"
    private static let appliedTimeKey = "mango.pinned.channels.time"
    private static let retryInterval: Double = 30.0 * 60.0

    private static var isApplying = false

    static func applyIfNeeded(context: AccountContext, force: Bool = false) {
        let channels = MangoRemoteConfig.pinnedChannels
        guard !channels.isEmpty else {
            return
        }
        if MangoPinnedChannels.isApplying {
            return
        }

        let signature = channels.joined(separator: ",")
        let defaults = UserDefaults.standard
        if !force {
            let lastSignature = defaults.string(forKey: MangoPinnedChannels.appliedSignatureKey)
            let lastTime = defaults.double(forKey: MangoPinnedChannels.appliedTimeKey)
            if lastSignature == signature && Date().timeIntervalSince1970 - lastTime < MangoPinnedChannels.retryInterval {
                return
            }
        }

        MangoPinnedChannels.isApplying = true

        var signal: Signal<Never, NoError> = .complete()
        for name in channels {
            signal = signal
            |> then(MangoPinnedChannels.pinSignal(context: context, name: name))
        }

        let _ = (signal
        |> deliverOnMainQueue).start(completed: {
            MangoPinnedChannels.isApplying = false
            defaults.set(Date().timeIntervalSince1970, forKey: MangoPinnedChannels.appliedTimeKey)
            defaults.set(signature, forKey: MangoPinnedChannels.appliedSignatureKey)
        })
    }

    private static func pinSignal(context: AccountContext, name: String) -> Signal<Never, NoError> {
        return context.engine.peers.resolvePeerByName(name: name, referrer: nil)
        |> map { result -> EnginePeer? in
            if case let .result(peer) = result {
                return peer
            }
            return nil
        }
        |> filter { $0 != nil }
        |> map { $0! }
        |> take(1)
        |> mapToSignal { peer -> Signal<Never, NoError> in
            var join: Signal<Never, NoError> = .complete()
            if case let .channel(channel) = peer, channel.participationStatus != .member {
                join = context.engine.peers.joinChannel(peerId: peer.id, hash: nil)
                |> ignoreValues
                |> `catch` { _ in
                    return .complete()
                }
            }
            return join
            |> then(context.engine.peers.getPinnedItemIds(location: .group(.root))
                |> mapToSignal { itemIds -> Signal<Never, NoError> in
                    if itemIds.contains(.peer(peer.id)) {
                        return .complete()
                    }
                    return context.engine.peers.toggleItemPinned(location: .group(.root), itemId: .peer(peer.id))
                    |> ignoreValues
                })
        }
    }
}
