import UIKit
import CloudKit

final class SharingAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        if DataStack.cloudServicesEnabled {
            application.registerForRemoteNotifications()
        }
        return true
    }
    func application(_ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any], fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void) {
        guard CKNotification(fromRemoteNotificationDictionary: userInfo)?.containerIdentifier == DataStack.cloudKitContainerIdentifier else {
            completionHandler(.noData)
            return
        }
        Task { @MainActor in
            let deps = AppDependencies.shared
            do {
                try await deps.bootstrap()
                let before = deps.dataRevision
                await deps.refreshSharing()
                completionHandler(before == deps.dataRevision ? .noData : .newData)
            } catch { completionHandler(.failed) }
        }
    }

    func application(_ application: UIApplication, userDidAcceptCloudKitShareWith metadata: CKShare.Metadata) {
        SharingInvitationInbox.shared.append(metadata)
    }
    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        configuration.delegateClass = SharingSceneDelegate.self
        return configuration
    }
}

final class SharingSceneDelegate: NSObject, UIWindowSceneDelegate {
    func windowScene(_ windowScene: UIWindowScene, userDidAcceptCloudKitShareWith metadata: CKShare.Metadata) {
        SharingInvitationInbox.shared.append(metadata)
    }
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        if let metadata = connectionOptions.cloudKitShareMetadata { SharingInvitationInbox.shared.append(metadata) }
    }
}
