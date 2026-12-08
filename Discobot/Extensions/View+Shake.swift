import SwiftUI
import UIKit

extension Notification.Name {
    /// Posted when the user shakes the device
    static let deviceDidShake = Notification.Name("deviceDidShake")
}

extension UIWindow {
    /// SwiftUI has no shake event, so forward the system's shake gesture as a notification.
    override open func motionEnded(_ motion: UIEvent.EventSubtype, with event: UIEvent?) {
        if motion == .motionShake {
            NotificationCenter.default.post(name: .deviceDidShake, object: nil)
        }
        super.motionEnded(motion, with: event)
    }
}

extension View {
    /// Performs `action` when the user shakes the device while this view is on screen.
    func onShake(perform action: @escaping () -> Void) -> some View {
        task {
            for await _ in NotificationCenter.default.notifications(named: .deviceDidShake) {
                action()
            }
        }
    }
}
