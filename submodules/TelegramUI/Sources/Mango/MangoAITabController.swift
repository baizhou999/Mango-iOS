import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit
import TelegramCore
import AccountContext
import TelegramPresentationData
import ChatListUI
import TabBarUI

// MARK: - 底部导航「AI」标签
//
// 点击后直接进入与内置 AI 机器人 @mangguoaibot 的私聊；
// 机器人解析失败时停留在占位页，可点按钮重试。

private func generateMangoAITabIcon() -> UIImage? {
    let size = CGSize(width: 28.0, height: 28.0)
    UIGraphicsBeginImageContextWithOptions(size, false, 0.0)
    guard let context = UIGraphicsGetCurrentContext() else {
        return nil
    }
    let bounds = CGRect(origin: CGPoint(), size: size)
    context.clear(bounds)
    context.setFillColor(UIColor.black.cgColor)
    let bubble = UIBezierPath(roundedRect: CGRect(x: 1.5, y: 3.5, width: 25.0, height: 21.0), cornerRadius: 6.0)
    bubble.fill()
    context.setBlendMode(.clear)
    let text = "AI" as NSString
    let attributes: [NSAttributedString.Key: Any] = [
        .font: UIFont.boldSystemFont(ofSize: 11.0),
        .foregroundColor: UIColor.white
    ]
    let textSize = text.size(withAttributes: attributes)
    text.draw(at: CGPoint(x: floor((size.width - textSize.width) / 2.0), y: floor((size.height - textSize.height) / 2.0)), withAttributes: attributes)
    context.setBlendMode(.normal)
    let image = UIGraphicsGetImageFromCurrentImageContext()
    UIGraphicsEndImageContext()
    return image?.withRenderingMode(.alwaysTemplate)
}

private final class MangoAITabNode: ASDisplayNode {
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let actionButton = UIButton(type: .system)

    var openAction: (() -> Void)?

    override init() {
        super.init()

        self.backgroundColor = .white

        self.titleLabel.text = "芒果 AI 助手"
        self.titleLabel.font = UIFont.boldSystemFont(ofSize: 20.0)
        self.titleLabel.textAlignment = .center

        self.subtitleLabel.text = "正在打开 @mangguoaibot …"
        self.subtitleLabel.font = UIFont.systemFont(ofSize: 14.0)
        self.subtitleLabel.textAlignment = .center
        self.subtitleLabel.numberOfLines = 0

        self.actionButton.setTitle("打开 AI 助手", for: .normal)
        self.actionButton.titleLabel?.font = UIFont.systemFont(ofSize: 17.0, weight: .semibold)
        self.actionButton.addTarget(self, action: #selector(self.actionPressed), for: .touchUpInside)
    }

    override func didLoad() {
        super.didLoad()

        self.view.addSubview(self.titleLabel)
        self.view.addSubview(self.subtitleLabel)
        self.view.addSubview(self.actionButton)
    }

    @objc private func actionPressed() {
        self.openAction?()
    }

    func updateTheme(_ theme: PresentationTheme) {
        self.backgroundColor = theme.list.plainBackgroundColor
        self.titleLabel.textColor = theme.list.itemPrimaryTextColor
        self.subtitleLabel.textColor = theme.list.itemSecondaryTextColor
        self.actionButton.tintColor = theme.list.itemAccentColor
    }

    func updateStatus(_ text: String) {
        self.subtitleLabel.text = text
    }

    func updateLayout(size: CGSize, bottomInset: CGFloat) {
        let contentWidth = max(0.0, size.width - 64.0)
        let titleSize = self.titleLabel.sizeThatFits(CGSize(width: contentWidth, height: .greatestFiniteMagnitude))
        let subtitleSize = self.subtitleLabel.sizeThatFits(CGSize(width: contentWidth, height: .greatestFiniteMagnitude))
        let totalHeight = titleSize.height + 10.0 + subtitleSize.height + 24.0 + 44.0
        let originY = max(0.0, (size.height - bottomInset - totalHeight) / 2.0)

        self.titleLabel.frame = CGRect(x: 32.0, y: originY, width: contentWidth, height: titleSize.height)
        self.subtitleLabel.frame = CGRect(x: 32.0, y: originY + titleSize.height + 10.0, width: contentWidth, height: subtitleSize.height)
        self.actionButton.frame = CGRect(x: (size.width - 200.0) / 2.0, y: originY + titleSize.height + 10.0 + subtitleSize.height + 24.0, width: 200.0, height: 44.0)
    }
}

final class MangoAITabController: ViewController {
    private let context: AccountContext
    private var isOpening = false

    init(context: AccountContext) {
        self.context = context

        super.init(navigationBarPresentationData: nil)

        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        self.statusBar.statusBarStyle = presentationData.theme.rootController.statusBarStyle.style
        self.tabBarItem.title = "AI"
        let icon = generateMangoAITabIcon()
        self.tabBarItem.image = icon
        self.tabBarItem.selectedImage = icon
    }

    required init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadDisplayNode() {
        let node = MangoAITabNode()
        node.updateTheme(self.context.sharedContext.currentPresentationData.with { $0 }.theme)
        node.openAction = { [weak self] in
            self?.openBotChat()
        }
        self.displayNode = node
        self.displayNodeDidLoad()
    }

    override func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)

        if let node = self.displayNode as? MangoAITabNode {
            node.updateLayout(size: layout.size, bottomInset: layout.intrinsicInsets.bottom)
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)

        // 每次点到底部「AI」都直接进入机器人会话
        self.openBotChat()
    }

    private var rootNavigationController: NavigationController? {
        if let navigationController = self.navigationController as? NavigationController {
            return navigationController
        }
        return (self.parent as? TabBarControllerImpl)?.navigationController as? NavigationController
    }

    private func setStatus(_ text: String) {
        (self.displayNode as? MangoAITabNode)?.updateStatus(text)
    }

    private func openBotChat() {
        if self.isOpening {
            return
        }
        self.isOpening = true
        self.setStatus("正在打开 @mangguoaibot …")

        let peerSignal: Signal<EnginePeer?, NoError> = self.context.engine.peers.resolvePeerByName(name: "mangguoaibot", referrer: nil)
        |> map { result -> EnginePeer? in
            if case let .result(peer) = result {
                return peer
            }
            return nil
        }
        |> filter { $0 != nil }
        |> map { $0! }
        |> map { Optional($0) }

        let _ = (peerSignal
        |> timeout(12.0, queue: Queue.mainQueue(), alternate: .single(nil))
        |> take(1)
        |> deliverOnMainQueue).start(next: { [weak self] peer in
            guard let strongSelf = self else {
                return
            }
            strongSelf.isOpening = false
            guard let peer = peer, let navigationController = strongSelf.rootNavigationController else {
                strongSelf.setStatus("打开失败，请先连接网络后点下方按钮重试")
                return
            }
            // AI 标签相当于快捷入口：打开会话后把底部导航切回聊天列表，返回时不会停在占位页
            if let tabBarController = strongSelf.parent as? TabBarControllerImpl, let chatListIndex = tabBarController.controllers.firstIndex(where: { $0 is ChatListController }) {
                tabBarController.selectedIndex = chatListIndex
            }
            strongSelf.context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: strongSelf.context, chatLocation: .peer(peer), keepStack: .always))
        })
    }
}
