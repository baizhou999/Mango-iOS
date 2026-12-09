import Foundation

/// 芒果：用自有广告位替换 Telegram 内置赞助广告
/// - 频道 / 群组：t.me/shangse/6、8、9 中随机一个
/// - 聊天对话框：t.me/shangse/10、11、12 中随机一个
/// 每个场景至少间隔 30 分钟才会再次出现
public enum MangoCustomAds {
    public enum Surface {
        case channel
        case chat
    }

    public struct Ad {
        public let url: String
        public let title: String
        public let text: String
        public let buttonText: String
        public let opaqueId: Data
    }

    public static let isEnabled: Bool = true
    public static let minimumInterval: TimeInterval = 30 * 60.0

    public static let channelUrls: [String] = [
        "https://t.me/shangse/6",
        "https://t.me/shangse/8",
        "https://t.me/shangse/9"
    ]

    public static let chatUrls: [String] = [
        "https://t.me/shangse/10",
        "https://t.me/shangse/11",
        "https://t.me/shangse/12"
    ]

    private static let marker: [UInt8] = [0x4D, 0x47, 0x43, 0x41]

    private static func lastShownKey(_ surface: Surface) -> String {
        switch surface {
        case .channel:
            return "mango.customAd.lastShown.channel"
        case .chat:
            return "mango.customAd.lastShown.chat"
        }
    }

    public static func isCustomAd(opaqueId: Data) -> Bool {
        return opaqueId.count >= 4 && [UInt8](opaqueId.prefix(4)) == self.marker
    }

    /// 取出当前可展示的广告；未到 30 分钟间隔时返回 nil
    public static func takeAd(surface: Surface) -> Ad? {
        guard self.isEnabled else {
            return nil
        }
        let defaults = UserDefaults.standard
        let key = self.lastShownKey(surface)
        let now = Date().timeIntervalSince1970
        let last = defaults.double(forKey: key)
        if last > 0.0 && now - last < self.minimumInterval {
            return nil
        }
        let urls = surface == .channel ? self.channelUrls : self.chatUrls
        guard !urls.isEmpty else {
            return nil
        }
        let url = urls[Int(arc4random_uniform(UInt32(urls.count)))]
        defaults.set(now, forKey: key)

        var opaqueId = Data(self.marker)
        var randomBytes = [UInt8](repeating: 0, count: 12)
        arc4random_buf(&randomBytes, randomBytes.count)
        opaqueId.append(contentsOf: randomBytes)

        return Ad(url: url, title: "芒果推荐", text: url, buttonText: "查看", opaqueId: opaqueId)
    }
}
