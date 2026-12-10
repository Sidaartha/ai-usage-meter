import UIKit

enum DeskDisplay {
    static func setIdleTimerDisabled(_ disabled: Bool) {
        UIApplication.shared.isIdleTimerDisabled = disabled
    }

    static var brightness: CGFloat {
        get { UIScreen.main.brightness }
        set { UIScreen.main.brightness = min(1, max(0.01, newValue)) }
    }
}
