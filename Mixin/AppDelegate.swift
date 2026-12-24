import UIKit
import UserNotifications
import FirebaseCore
import FirebasePerformance
import SDWebImage
import SDWebImageLottieCoder
import SDWebImageSVGCoder
import MixinClient
import MixinReporting

final class AppDelegate: UIResponder, UIApplicationDelegate {
    
    static var current: AppDelegate {
        UIApplication.shared.delegate as! AppDelegate
    }
    
    private(set) var sessionHost: AppSessionHost
    
    private let transactionObserver: IAPTransactionObserver
    
    override init() {
        let reporter = ErrorReporting.start(process: .mainApp)
        let sessionHost = AppSessionHost(reporter: reporter)
        self.sessionHost = sessionHost
        self.transactionObserver = IAPTransactionObserver(sessionHost: sessionHost)
        super.init()
    }
    
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?,
    ) -> Bool {
        #if DEBUG
        if let container = try? AppGroupContainer.resolve(
            groupIdentifier: MixinClientConfiguration.appGroupIdentifier,
        ) {
            print("Documents URL:\n\(container.documentsURL.path)")
        }
        #endif
        
        sessionHost.logs.general.info(
            category: "AppDelegate",
            message: "App \(Bundle.main.shortVersionString)(\(Bundle.main.bundleVersion)) did finish launching with state: \(UIApplication.shared.applicationStateString), device: \(Device.current.machineName) \(ProcessInfo.processInfo.operatingSystemVersionString)",
        )
        
        SDImageCacheConfig.default.maxDiskSize = 1024 * bytesPerMegaByte
        SDImageCacheConfig.default.maxDiskAge = -1
        SDImageCacheConfig.default.diskCacheExpireType = .accessDate
        SDImageCodersManager.shared.addCoder(WebPImageDecoder.shared)
        SDImageCodersManager.shared.addCoder(SDImageLottieCoder.shared)
        SDImageCodersManager.shared.addCoder(SDImageSVGCoder.shared)
        
        _ = CacheableAssetFileManager.shared
        UNUserNotificationCenter.current().setNotificationCategories([.message])
        UNUserNotificationCenter.current().delegate = NotificationManager.shared
        sessionHost.callHost.registerPushKitIfAvailable()
        
        // [_UIAppearance setSectionHeaderTopPadding:] not working on macOS 11.6 (disguised as iOS 14.7)
        if !ProcessInfo.processInfo.isiOSAppOnMac {
            UITableView.appearance().sectionHeaderTopPadding = 0
        }
        
        if UIDevice.isJailbreak {
            Keychain.shared.clearPIN()
        }
        
        return true
    }
    
    func application(
        _ application: UIApplication,
        didDiscardSceneSessions sceneSessions: Set<UISceneSession>,
    ) {
        
    }
    
    func applicationDidReceiveMemoryWarning(_ application: UIApplication) {
        
    }
    
    func applicationWillTerminate(_ application: UIApplication) {
        
    }
    
    func application(
        _ application: UIApplication,
        didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data,
    ) {
        sessionHost.registerRemoteNotificationToken(deviceToken)
    }
    
    func application(
        _ application: UIApplication,
        didFailToRegisterForRemoteNotificationsWithError error: any Error,
    ) {
        PushNotificationDiagnostic.global.token = .failed(error)
    }
    
    func application(
        _ application: UIApplication,
        performFetchWithCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void,
    ) {
        completionHandler(.noData)
    }
    
    func application(
        _ application: UIApplication,
        didReceiveRemoteNotification userInfo: [AnyHashable: Any],
        fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void,
    ) {
        sessionHost.handleBackgroundFetchNotification(completionHandler: completionHandler)
    }
    
    func updateApplicationIconBadgeNumber() {
        sessionHost.updateApplicationIconBadgeNumber()
    }
    
}
