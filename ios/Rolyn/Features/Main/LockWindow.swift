import SwiftUI
import UIKit

// Sheets and full-screen covers are presented above the root view, so the lock
// and the app-switcher cover live in their own window above all of them.
@MainActor
final class LockWindow {
    private var window: UIWindow?
    private var host: UIHostingController<AnyView>?

    func update(lock: AppLock, showsCover: Bool, settings: AppSettings) {
        guard lock.isLocked || showsCover else {
            window?.isHidden = true
            window = nil
            host = nil
            return
        }
        let content = AnyView(
            Group {
                if lock.isLocked { AppLockView(lock: lock) } else { AppPrivacyCover() }
            }
            .environment(\.dsTheme, settings.theme)
            .transaction { $0.disablesAnimations = true }
        )
        if let host {
            host.rootView = content
            return
        }
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState != .unattached && $0.activationState != .background })
        else { return }
        let host = UIHostingController(rootView: content)
        host.view.backgroundColor = .clear
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        window.overrideUserInterfaceStyle = settings.appearance.interfaceStyle
        window.traitOverrides[ThemeTrait.self] = settings.theme
        window.rootViewController = host
        window.isHidden = false
        self.window = window
        self.host = host
    }
}
