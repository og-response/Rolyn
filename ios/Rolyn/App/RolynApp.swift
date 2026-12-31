import SwiftUI
import AppIntents
import UIKit

@main
struct RolynApp: App {
    @UIApplicationDelegateAdaptor(SharingAppDelegate.self) private var sharingDelegate
    @State private var showsOnboarding = OnboardingGate.shouldShow()
    init() {
        LaunchMetrics.markProcessStart()
        if NSClassFromString("XCTestCase") == nil { CoffeeStore.shared.listen() }
    }

    @ViewBuilder private var root: some View {
        if showsOnboarding {
            OnboardingView {
                withAnimation(.easeInOut(duration: 0.35)) { showsOnboarding = false }
            }
            .transition(.opacity)
        } else {
            MainTabView()
        }
    }

    var body: some Scene {
        WindowGroup {
            Group {
                #if DEBUG
                if CloudSchemaPreparation.requested { CloudSchemaPreparationView() }
                else { root }
                #else
                root
                #endif
            }
                .modifier(ReadableColumn())
                .font(DS.Font.system(size: 17))
                .tint(DS.Colors.accent)
                .task {
                    RolynAppShortcuts.updateAppShortcutParameters()
                    NavigationBarFonts.apply()
                    #if targetEnvironment(macCatalyst)
                    MacWindowChrome.apply()
                    MacMenuBar.shared.apply()
                    #endif
                }
        }
        .commands { RolynCommands() }
        #if targetEnvironment(macCatalyst)
        .defaultSize(width: 1480, height: 960)
        #endif
    }
}

// UIKit appearance only reaches bars created afterwards, so a font change shows on the next screen.
enum NavigationBarFonts {
    @MainActor
    static func apply() {
        let font = AppSettings.shared.font
        let bar = UINavigationBar.appearance()
        bar.titleTextAttributes = [
            .font: font.postScriptName(.semibold).flatMap { UIFont(name: $0, size: 17) }
                ?? .systemFont(ofSize: 17, weight: .semibold)
        ]
        bar.largeTitleTextAttributes = [
            .font: font.postScriptName(.bold).flatMap { UIFont(name: $0, size: 34) }
                ?? .systemFont(ofSize: 34, weight: .bold)
        ]
    }
}

#if targetEnvironment(macCatalyst)
private enum MacWindowChrome {
    static func apply() {
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            windowScene.sizeRestrictions?.minimumSize = CGSize(width: 900, height: 640)
        }
    }
}
#endif

struct ReadableColumn: ViewModifier {
    static let maxWidth: CGFloat = 720

    func body(content: Content) -> some View {
        #if targetEnvironment(macCatalyst)
        content
        #else
        content
            .frame(maxWidth: Self.maxWidth)
            .frame(maxWidth: .infinity)
            .background(DS.Colors.background.ignoresSafeArea())
        #endif
    }
}
