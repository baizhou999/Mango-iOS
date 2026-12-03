import Foundation

// MARK: - 内置远程配置
//
// 7 个远程链接不再写死在业务代码里，而是作为内置配置源：启动时异步拉取、每 2 小时节流刷新，
// 拉取结果与时间戳缓存到 UserDefaults，失败时继续沿用上一次缓存（与 Android 芒果一致）。

public enum MangoRemoteSource: String, CaseIterable {
    case proxies
    case pinnedChannels
    case adBlockKeywords
    case whitelistChannels
    case scamKeywords
    case scamUserIds
    case announcement

    public var title: String {
        switch self {
        case .proxies:
            return "代理链接"
        case .pinnedChannels:
            return "置顶频道"
        case .adBlockKeywords:
            return "广告链接屏蔽词"
        case .whitelistChannels:
            return "芒果客户端频道流"
        case .scamKeywords:
            return "反诈词库"
        case .scamUserIds:
            return "骗子标记"
        case .announcement:
            return "公告"
        }
    }

    public var url: String {
        let base = "https://1812652903.cdn.123clouddisk.com/1812652903/"
        switch self {
        case .proxies:
            return base + "JY/DL.txt"
        case .pinnedChannels:
            return base + "JY/DJ.txt"
        case .adBlockKeywords:
            return base + "GY/%E5%B9%BF%E5%91%8A%E9%93%BE%E6%8E%A5%E5%B1%8F%E8%94%BD%E8%AF%8D.txt"
        case .whitelistChannels:
            return base + "GY/PDL.txt"
        case .scamKeywords:
            return base + "GY/%E5%8F%8D%E8%AF%88.txt"
        case .scamUserIds:
            return base + "GY/%E9%AA%97%E5%AD%90%E6%A0%87%E8%AE%B0.txt"
        case .announcement:
            return base + "GY/%E5%85%AC%E5%91%8A.txt"
        }
    }

    public var isListSource: Bool {
        return self != .announcement
    }

    /// 云端内容改为频道 @hhhhp 的帖子（帖子正文或帖内 .txt 附件），登录后通过账号拉取并缓存
    public var telegramPostId: Int32? {
        switch self {
        case .proxies:
            return nil
        case .pinnedChannels:
            return 17543
        case .adBlockKeywords:
            return 17790
        case .whitelistChannels:
            return 17791
        case .scamUserIds:
            return 17792
        case .announcement:
            return 17793
        case .scamKeywords:
            return 17794
        }
    }

    /// 频道用户名
    public static let telegramChannelName = "hhhhp"
}

public struct MangoProxyEntry: Equatable {
    public let name: String
    public let url: String

    public init(name: String, url: String) {
        self.name = name
        self.url = url
    }
}

public enum MangoRemoteConfig {
    /// 与安卓一致的刷新节流间隔（2 小时）
    public static let checkInterval: Double = 2 * 60 * 60
    private static let maxPayloadBytes = 1024 * 1024

    private static let keyPrefix = "mango.remote.v1."
    private static let lastRefreshKey = "mango.remote.v1.lastRefresh"
    private static let announcementShownKey = "mango.remote.v1.announcementShown"

    private static let queue = DispatchQueue(label: "mango.remote.config")
    private static let lock = NSLock()
    private static var isRefreshing = false
    private static var pendingTexts: [String: String] = [:]

    private static var defaults: UserDefaults {
        return .standard
    }

    public static var isEnabled: Bool {
        return MangoSettingsStore.shared.remoteConfigEnabled
    }

    public static var lastRefresh: Double {
        return defaults.double(forKey: lastRefreshKey)
    }

    // MARK: 缓存读取

    public static func text(for source: MangoRemoteSource) -> String {
        return defaults.string(forKey: keyPrefix + source.rawValue + ".text") ?? ""
    }

    public static func updatedAt(for source: MangoRemoteSource) -> Double {
        return defaults.double(forKey: keyPrefix + source.rawValue + ".time")
    }

    public static func error(for source: MangoRemoteSource) -> String? {
        return defaults.string(forKey: keyPrefix + source.rawValue + ".error")
    }

    // MARK: 拉取

    public static func refreshIfNeeded(force: Bool, completion: ((Bool) -> Void)? = nil) {
        guard isEnabled || force else {
            completion?(false)
            return
        }
        let now = Date().timeIntervalSince1970
        if !force && now - lastRefresh < checkInterval {
            completion?(false)
            return
        }

        queue.async {
            lock.lock()
            let alreadyRefreshing = isRefreshing
            if !alreadyRefreshing {
                isRefreshing = true
            }
            lock.unlock()
            guard !alreadyRefreshing else {
                DispatchQueue.main.async {
                    completion?(false)
                }
                return
            }

            lock.lock()
            pendingTexts.removeAll()
            lock.unlock()

            let group = DispatchGroup()
            for source in MangoRemoteSource.allCases {
                guard let url = URL(string: source.url) else {
                    continue
                }
                var request = URLRequest(url: url)
                request.timeoutInterval = 12.0
                request.cachePolicy = .reloadIgnoringLocalCacheData
                request.setValue("text/plain, application/octet-stream", forHTTPHeaderField: "Accept")
                request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")

                group.enter()
                let task = URLSession.shared.dataTask(with: request) { data, _, _ in
                    if let data, data.count > 0, data.count <= maxPayloadBytes, let value = String(data: data, encoding: .utf8) {
                        if isValidPayload(value, for: source) {
                            MangoRemoteConfig.storePending(source: source, text: value)
                        }
                    }
                    group.leave()
                }
                task.resume()
            }
            _ = group.wait(timeout: .now() + 40.0)

            let updatedAny = MangoRemoteConfig.applyPending()

            lock.lock()
            isRefreshing = false
            lock.unlock()

            DispatchQueue.main.async {
                completion?(updatedAny)
            }
        }
    }

    private static func storePending(source: MangoRemoteSource, text: String) {
        lock.lock()
        pendingTexts[source.rawValue] = text
        lock.unlock()
    }

    private static func applyPending() -> Bool {
        lock.lock()
        let snapshot = pendingTexts
        pendingTexts.removeAll()
        lock.unlock()

        guard !snapshot.isEmpty else {
            return false
        }
        let now = Date().timeIntervalSince1970
        for (rawSource, value) in snapshot {
            defaults.set(value, forKey: keyPrefix + rawSource + ".text")
            defaults.set(now, forKey: keyPrefix + rawSource + ".time")
            defaults.removeObject(forKey: keyPrefix + rawSource + ".error")
        }
        defaults.set(now, forKey: lastRefreshKey)
        return true
    }

    private static func isValidPayload(_ text: String, for source: MangoRemoteSource) -> Bool {
        var value = text
        if value.hasPrefix("\u{FEFF}") {
            value.removeFirst()
        }
        value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else {
            return false
        }
        let lowered = value.lowercased()
        if lowered.hasPrefix("<!doctype") || lowered.hasPrefix("<html") || lowered.hasPrefix("{") || lowered.hasPrefix("[") {
            return false
        }
        if !source.isListSource {
            return true
        }
        return !rawLines(value).isEmpty
    }

    // MARK: 解析

    private static func rawLines(_ text: String) -> [String] {
        return text.components(separatedBy: .newlines).compactMap { line -> String? in
            let value = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if value.isEmpty || value.hasPrefix("#") || value.hasPrefix("//") {
                return nil
            }
            return value
        }
    }

    public static func lines(for source: MangoRemoteSource) -> [String] {
        return rawLines(text(for: source))
    }

    /// 内置代理兜底列表：首次安装时还没有网络，远程配置拉不到，必须用编译进包里的代理先把连接打通
    private static let builtinProxyText = """
    🥭独家-https://t.me/proxy?server=35.198.244.242&port=12347&secret=eeb7f01f7abec67bbaf227ce230659e08a7777772e6d6963726f736f66742e636f6d
    🥭独家2-https://t.me/proxy?server=35.198.244.242&port=12346&secret=eeb7f01f7abec67bbaf227ce230659e08a7777772e6d6963726f736f66742e636f6d
    🥭独家3-tg://proxy?server=35.198.244.242&port=12345&secret=eeb7f01f7abec67bbaf227ce230659e08a7777772e6d6963726f736f66742e636f6d
    🥭1-tg://proxy?server=136.85.80.227&port=12345&secret=ee7197ac3ebb5e3b1cd9c5daf96b47d89b7777772e6d6963726f736f66742e636f6d
    """

    public static var builtinProxies: [MangoProxyEntry] {
        return parseProxies(builtinProxyText)
    }

    /// 远程列表优先，拉取失败时回退到内置列表
    public static var proxies: [MangoProxyEntry] {
        let remote = parseProxies(text(for: .proxies))
        return remote.isEmpty ? builtinProxies : remote
    }

    private static func parseProxies(_ text: String) -> [MangoProxyEntry] {
        var result: [MangoProxyEntry] = []
        for line in rawLines(text) {
            guard let start = proxyURLStartIndex(in: line) else {
                continue
            }
            let url = String(line[start...]).trimmingCharacters(in: .whitespacesAndNewlines)
            var name = String(line[..<start]).trimmingCharacters(in: CharacterSet(charactersIn: " \t-—:|,，"))
            if name.isEmpty {
                name = "代理"
            }
            result.append(MangoProxyEntry(name: name, url: url))
        }
        return result
    }

    private static func proxyURLStartIndex(in line: String) -> String.Index? {
        for scheme in ["https://", "http://", "tg://"] {
            if let range = line.range(of: scheme, options: .caseInsensitive) {
                return range.lowerBound
            }
        }
        return nil
    }

    // MARK: 代理链接解析（不依赖 TelegramCore，便于在各层复用）

    public struct ProxyServerSpec: Equatable {
        public let host: String
        public let port: Int32
        public let secretHex: String?
        public let username: String?
        public let password: String?

        public init(host: String, port: Int32, secretHex: String?, username: String?, password: String?) {
            self.host = host
            self.port = port
            self.secretHex = secretHex
            self.username = username
            self.password = password
        }
    }

    /// 支持 t.me/proxy、tg://proxy、t.me/socks、tg://socks 四种形式
    public static func parseProxyLink(_ value: String) -> ProxyServerSpec? {
        guard let components = URLComponents(string: value) else {
            return nil
        }
        let scheme = (components.scheme ?? "").lowercased()
        let host = (components.host ?? "").lowercased()
        let path = components.path.lowercased()
        let isTg = scheme == "tg" && (host == "proxy" || host == "socks")
        let isWeb = (scheme == "http" || scheme == "https") && host == "t.me" && (path == "/proxy" || path == "/socks")
        guard isTg || isWeb else {
            return nil
        }
        var items: [String: String] = [:]
        for item in components.queryItems ?? [] {
            if let value = item.value {
                items[item.name.lowercased()] = value
            }
        }
        guard let server = items["server"] ?? items["host"], !server.isEmpty, let portText = items["port"], let port = Int32(portText), port > 0 else {
            return nil
        }
        var secret = items["secret"]
        if let value = secret, value.isEmpty {
            secret = nil
        }
        return ProxyServerSpec(host: server, port: port, secretHex: secret, username: items["user"] ?? items["username"], password: items["pass"] ?? items["password"])
    }

    public static func hexData(_ hex: String) -> Data? {
        let value = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.count % 2 == 0 else {
            return nil
        }
        var data = Data()
        var index = value.startIndex
        while index < value.endIndex {
            let next = value.index(index, offsetBy: 2)
            guard let byte = UInt8(value[index..<next], radix: 16) else {
                return nil
            }
            data.append(byte)
            index = next
        }
        return data
    }

    // MARK: 代理写入诊断

    private static let proxyInstallKey = "mango.proxy.install.last"

    public static var proxyInstallSummary: String {
        return defaults.string(forKey: proxyInstallKey) ?? "未执行"
    }

    public static func recordProxyInstall(_ text: String) {
        defaults.set(text, forKey: proxyInstallKey)
    }

    public static var pinnedChannels: [String] {
        return normalizeChannels(lines(for: .pinnedChannels))
    }

    /// 内置代理统一展示名（列表、分享都用这个）
    public static let builtinProxyDisplayName = "芒果内置代理"

    /// 判断某个代理服务器是否来自芒果内置/远程代理列表
    public static func isBuiltinProxy(host: String, port: Int32) -> Bool {
        let lowered = host.lowercased()
        for entry in proxies {
            if let spec = parseProxyLink(entry.url), spec.host.lowercased() == lowered, spec.port == port {
                return true
            }
        }
        return false
    }

    public static var whitelistChannels: [String] {
        return normalizeChannels(lines(for: .whitelistChannels))
    }

    private static func normalizeChannels(_ values: [String]) -> [String] {
        var result: [String] = []
        for value in values {
            var name = value
            if let range = name.range(of: "t.me/", options: .caseInsensitive) {
                name = String(name[range.upperBound...])
            }
            if name.hasPrefix("@") {
                name.removeFirst()
            }
            if let slash = name.firstIndex(of: "/") {
                name = String(name[..<slash])
            }
            name = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !name.isEmpty && !result.contains(name) {
                result.append(name)
            }
        }
        return result
    }

    public static var scamUserIds: Set<Int64> {
        var result: Set<Int64> = []
        for line in lines(for: .scamUserIds) {
            if let value = Int64(line) {
                result.insert(value)
            }
        }
        return result
    }

    public static func isScamUser(id: Int64) -> Bool {
        return scamUserIds.contains(id)
    }

    public static func isWhitelistedChannel(username: String) -> Bool {
        var name = username.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if name.hasPrefix("@") {
            name.removeFirst()
        }
        if name.hasPrefix("https://t.me/") {
            name = String(name.dropFirst("https://t.me/".count))
        }
        return !name.isEmpty && whitelistChannels.contains(name)
    }

    public static func firstMatchedScamKeyword(in text: String) -> String? {
        return firstMatchedKeyword(in: text, keywords: lines(for: .scamKeywords))
    }

    public static func firstMatchedAdKeyword(in text: String) -> String? {
        return firstMatchedKeyword(in: text, keywords: lines(for: .adBlockKeywords))
    }

    private static func firstMatchedKeyword(in text: String, keywords: [String]) -> String? {
        guard !text.isEmpty else {
            return nil
        }
        let lowered = text.lowercased()
        for keyword in keywords {
            let value = keyword.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if value.isEmpty {
                continue
            }
            if lowered.contains(value) {
                return keyword
            }
        }
        return nil
    }

    // MARK: 公告

    public static var announcement: String {
        return text(for: .announcement).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 只有内容发生变化时才返回，用于“每个版本只提示一次”
    public static var pendingAnnouncement: String? {
        let current = announcement
        guard !current.isEmpty else {
            return nil
        }
        if defaults.string(forKey: announcementShownKey) == current {
            return nil
        }
        return current
    }

    public static func markAnnouncementShown(_ text: String) {
        defaults.set(text, forKey: announcementShownKey)
    }

    // MARK: 账号内拉取（频道帖子 / 帖内 .txt 附件）

    /// 是否到了下一次云端同步时间
    public static func isCloudSyncDue() -> Bool {
        let now = Date().timeIntervalSince1970
        return now - lastRefresh >= checkInterval
    }

    /// 写入从频道帖子取到的内容（正文或 .txt 附件）
    public static func storeSyncedText(_ text: String, for source: MangoRemoteSource) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.count <= maxPayloadBytes, isValidPayload(value, for: source) else {
            return
        }
        defaults.set(value, forKey: keyPrefix + source.rawValue + ".text")
        defaults.set(Date().timeIntervalSince1970, forKey: keyPrefix + source.rawValue + ".time")
        defaults.removeObject(forKey: keyPrefix + source.rawValue + ".error")
    }

    public static func markCloudSynced() {
        defaults.set(Date().timeIntervalSince1970, forKey: lastRefreshKey)
    }

    // MARK: 状态摘要（设置页展示）

    public static func statusSummary() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "MM-dd HH:mm"
        var lines: [String] = []
        for source in MangoRemoteSource.allCases {
            let timestamp = updatedAt(for: source)
            let timeText = timestamp > 0 ? formatter.string(from: Date(timeIntervalSince1970: timestamp)) : "未更新"
            let countText: String
            if source.isListSource {
                countText = "\(self.lines(for: source).count) 条"
            } else {
                countText = announcement.isEmpty ? "无内容" : "已获取"
            }
            lines.append("\(source.title)：\(countText) · \(timeText)")
        }
        lines.append("代理写入：\(proxyInstallSummary)")
        return lines.joined(separator: "\n")
    }
}
