import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore
import AccountContext
import MangoSettings
import SaveToCameraRoll

// MARK: - 云端内容同步（频道 @hhhhp 帖子）
//
// 芒果云链内容改为「登录后在账号内拉取」：先解析频道，再按帖子 ID 取消息，
// 帖子正文直接使用，帖内 .txt 附件下载后按文本解析，结果写入 MangoRemoteConfig 缓存。

private final class MangoCloudSyncTaskState {
    var handled = false
    var finished = false

    func finish(_ group: DispatchGroup) {
        if self.finished {
            return
        }
        self.finished = true
        group.leave()
    }
}

enum MangoCloudSync {
    private static var isSyncing = false

    static func syncIfNeeded(context: AccountContext, force: Bool = false, completion: ((Bool) -> Void)? = nil) {
        // 公告与强制置顶频道不支持关闭，云端同步始终执行
        if !force && !MangoRemoteConfig.isCloudSyncDue() {
            completion?(false)
            return
        }
        if MangoCloudSync.isSyncing {
            completion?(false)
            return
        }
        MangoCloudSync.isSyncing = true

        var tasks: [(MangoRemoteSource, Int32)] = []
        for source in MangoRemoteSource.allCases {
            if let postId = source.telegramPostId {
                tasks.append((source, postId))
            }
        }

        let group = DispatchGroup()
        let successCount = MangoCloudSyncCounter()

        let resolvedPeer: Signal<EnginePeer, NoError> = context.engine.peers.resolvePeerByName(name: MangoRemoteSource.telegramChannelName, referrer: nil)
        |> mapToSignal { result -> Signal<EnginePeer, NoError> in
            guard case let .result(peer) = result, let peer = peer else {
                return .complete()
            }
            return .single(peer)
        }

        let _ = (resolvedPeer
        |> deliverOnMainQueue).start(next: { peer in
            for (source, postId) in tasks {
                group.enter()
                let state = MangoCloudSyncTaskState()
                let messageId = MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: postId)
                let _ = (context.engine.messages.getMessagesLoadIfNecessary([messageId])
                |> deliverOnMainQueue).start(next: { result in
                    guard !state.handled, case let .result(messages) = result, let message = messages.first else {
                        return
                    }
                    state.handled = true

                    let messageText = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !messageText.isEmpty {
                        MangoRemoteConfig.storeSyncedText(messageText, for: source)
                        successCount.value += 1
                        state.finish(group)
                        return
                    }

                    guard let file = message.media.first as? TelegramMediaFile else {
                        state.finish(group)
                        return
                    }

                    let mediaReference = AnyMediaReference.message(message: MessageReference(message), media: file)
                    let _ = (fetchMediaData(context: context, userLocation: .other, mediaReference: mediaReference)
                    |> deliverOnMainQueue).start(next: { fetchValue in
                        guard case let .data(data) = fetchValue.0 else {
                            return
                        }
                        if let contents = try? String(contentsOfFile: data.path, encoding: .utf8) {
                            MangoRemoteConfig.storeSyncedText(contents, for: source)
                            successCount.value += 1
                        }
                    }, completed: {
                        state.finish(group)
                    })
                }, error: { _ in
                    if !state.handled {
                        state.finish(group)
                    }
                }, completed: {
                    if !state.handled {
                        state.finish(group)
                    }
                })
            }
        })

        group.notify(queue: .main) {
            MangoCloudSync.isSyncing = false
            if successCount.value > 0 && MangoRemoteConfig.isCloudSyncDue() {
                MangoRemoteConfig.markCloudSynced()
            }
            completion?(successCount.value > 0)
        }
    }
}

private final class MangoCloudSyncCounter {
    var value = 0
}
