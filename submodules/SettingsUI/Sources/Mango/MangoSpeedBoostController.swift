import UIKit
import Display
import SwiftSignalKit
import AccountContext
import TelegramPresentationData
import MangoSettings

// MARK: - 下载 / 上传加速倍数（1～50 倍滑动调节）

final class MangoSpeedBoostController: ViewController {
    private let context: AccountContext
    private let isDownload: Bool

    private var presentationData: PresentationData
    private var presentationDataDisposable: Disposable?

    private let titleLabel = UILabel()
    private let valueLabel = UILabel()
    private let slider = UISlider()
    private let hintLabel = UILabel()

    private var value: Int

    init(context: AccountContext, isDownload: Bool) {
        self.context = context
        self.isDownload = isDownload
        self.presentationData = context.sharedContext.currentPresentationData.with { $0 }

        let storedValue = isDownload ? MangoSettingsStore.shared.downloadSpeedBoost : MangoSettingsStore.shared.uploadSpeedBoost
        self.value = max(1, min(50, storedValue <= 0 ? 1 : storedValue))

        super.init(navigationBarPresentationData: NavigationBarPresentationData(presentationData: self.presentationData))

        self.statusBar.statusBarStyle = self.presentationData.theme.rootController.statusBarStyle.style
        self.title = isDownload ? "下载加速" : "上传加速"
        self.navigationItem.backBarButtonItem = UIBarButtonItem(title: self.presentationData.strings.Common_Back, style: .plain, target: nil, action: nil)

        self.presentationDataDisposable = (context.sharedContext.presentationData
        |> deliverOnMainQueue).start(next: { [weak self] presentationData in
            guard let self else {
                return
            }
            let previousTheme = self.presentationData.theme
            self.presentationData = presentationData
            if previousTheme !== presentationData.theme {
                self.updateTheme()
            }
        })

        self.titleLabel.font = Font.semibold(22.0)
        self.titleLabel.text = isDownload ? "下载速率倍数" : "上传速率倍数"
        self.titleLabel.textAlignment = .center

        self.valueLabel.font = Font.bold(40.0)
        self.valueLabel.textAlignment = .center

        self.hintLabel.font = Font.regular(14.0)
        self.hintLabel.textAlignment = .center
        self.hintLabel.numberOfLines = 0
        self.hintLabel.text = "1 倍为默认速度，最高 50 倍。\n倍数越高，并发请求越多，实际速度仍受服务器与网络限制。"

        self.slider.minimumValue = 1.0
        self.slider.maximumValue = 50.0
        self.slider.value = Float(self.value)
        self.slider.isContinuous = true
        self.slider.addTarget(self, action: #selector(self.sliderChanged), forControlEvents: .valueChanged)

        self.view.addSubview(self.titleLabel)
        self.view.addSubview(self.valueLabel)
        self.view.addSubview(self.slider)
        self.view.addSubview(self.hintLabel)

        self.updateTheme()
        self.updateValueLabel()
    }

    required init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        self.presentationDataDisposable?.dispose()
    }

    private func updateTheme() {
        let theme = self.presentationData.theme
        self.view.backgroundColor = theme.list.plainBackgroundColor
        self.titleLabel.textColor = theme.list.itemPrimaryTextColor
        self.valueLabel.textColor = theme.list.itemAccentColor
        self.hintLabel.textColor = theme.list.itemSecondaryTextColor
    }

    private func updateValueLabel() {
        self.valueLabel.text = "\(self.value) 倍"
    }

    @objc private func sliderChanged() {
        let updated = max(1, min(50, Int(round(self.slider.value))))
        if updated != self.value {
            self.value = updated
            self.updateValueLabel()
            if self.isDownload {
                MangoSettingsStore.update { $0.downloadSpeedBoost = updated }
            } else {
                MangoSettingsStore.update { $0.uploadSpeedBoost = updated }
            }
        }
    }

    override func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)

        let navigationLayout = self.navigationLayout(layout: layout)
        let top = navigationLayout.navigationFrame.maxY

        let width = layout.size.width - layout.safeInsets.left - layout.safeInsets.right - 48.0
        let originX = layout.safeInsets.left + 24.0

        var offset = top + 48.0

        transition.updateFrame(view: self.titleLabel, frame: CGRect(x: originX, y: offset, width: width, height: 30.0))
        offset += 30.0 + 28.0

        transition.updateFrame(view: self.valueLabel, frame: CGRect(x: originX, y: offset, width: width, height: 48.0))
        offset += 48.0 + 24.0

        transition.updateFrame(view: self.slider, frame: CGRect(x: originX, y: offset, width: width, height: 32.0))
        offset += 32.0 + 28.0

        let hintHeight = self.hintLabel.sizeThatFits(CGSize(width: width, height: 200.0)).height
        transition.updateFrame(view: self.hintLabel, frame: CGRect(x: originX, y: offset, width: width, height: hintHeight))
    }
}

public func mangoSpeedBoostController(context: AccountContext, isDownload: Bool) -> ViewController {
    return MangoSpeedBoostController(context: context, isDownload: isDownload)
}
