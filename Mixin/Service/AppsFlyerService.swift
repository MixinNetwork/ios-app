import Foundation
import AppsFlyerLib
import FirebaseAnalytics
import MixinServices

final class AppsFlyerService: NSObject {
    
    static let shared = AppsFlyerService()
    static let didResolveDeepLinkNotification = Notification.Name("one.mixin.messenger.AppsFlyerService.didResolveDeepLink")
    
    private var hasConfigured = false
    
    private override init() {
        super.init()
    }
    
    func isOneLink(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && url.host?.lowercased() == "mixin.onelink.me"
    }
    
    func configure() {
        guard !hasConfigured else {
            return
        }
        if let key = MixinKeys.appsFlyer {
            AppsFlyerLib.shared().initialize(devKey: key, appId: appStoreAppID)
        } else {
            assertionFailure("Missing AppsFlyer key")
        }
        AppsFlyerLib.shared().delegate = self
        AppsFlyerLib.shared().deepLinkDelegate = self
        AppsFlyerLib.shared().deepLinkTimeout = UInt(10 * MSEC_PER_SEC)
        AppsFlyerLib.shared().registerSessionReadyListener {
            Logger.general.info(category: "AppsFlyer", message: "Session ready")
            self.startIfReady()
        }
        hasConfigured = true
    }
    
    func startIfReady() {
        guard AppsFlyerLib.shared().isSessionReady() else {
            return
        }
        var customData: [String: Any] = [:]
        if let appInstanceID = Analytics.appInstanceID() {
            customData["app_instance_id"] = appInstanceID
        } else {
            assertionFailure("Missing app_instance_id")
        }
        Task { @MainActor in
            do {
                let sessionID = try await Analytics.sessionID()
                customData["ga_session_id"] = sessionID
            } catch {
                let nsError = error as NSError
                if nsError.domain == "com.google.gmp.measurement.ErrorDomain" && nsError.code == 13 {
                    // Analytics uninitialized, commonly caused by poor/blocked network reachability
                    // to Google's endpoints rather than a Mixin-side bug, only log it locally.
                    Logger.general.error(category: "AppsFlyer", message: "Get ga_session_id: \(error)")
                } else {
                    reporter.report(error: error)
                }
            }
            Logger.general.debug(category: "AppsFlyer", message: "Reporting \(customData)")
            AppsFlyerLib.shared().customData = customData
            if let userID = LoginManager.shared.account?.userID {
                AppsFlyerLib.shared().customerUserID = Reporter.userIDHash(userID: userID)
            } else {
                AppsFlyerLib.shared().customerUserID = nil
            }
            do {
                try await AppsFlyerLib.shared().start()
                if let deeplink = AppGroupUserDefaults.pendingAppsFlyerDeeplink {
                    AppGroupUserDefaults.pendingAppsFlyerDeeplink = nil
                    if let url = URL(string: deeplink), isOneLink(url) {
                        AppsFlyerLib.shared().handleUniversalLink(url)
                    }
                }
            } catch {
                let nsError = error as NSError
                if nsError.domain == "com.appsflyer.sdk.event" && nsError.code == 10 {
                    // AppsFlyer throttles session starts via `minTimeBetweenSessions`, which this
                    // method can hit when called again shortly after a previous call.
                    Logger.general.info(category: "AppsFlyer", message: "Start throttled: \(error)")
                } else {
                    reporter.report(error: error)
                }
            }
        }
    }
    
    func setCustomerUserID(_ userIDHash: String?) {
        AppsFlyerLib.shared().customerUserID = userIDHash
    }
    
    func report(event: Reporter.Event, tags: [String: String]?) {
        switch event {
        case .buyStart,
                .tradeSpotStart,
                .tradeSpotEnd,
                .tradePerpsOpenStart,
                .tradePerpsOpenEnd,
                .tradePerpsCloseStart,
                .tradePerpsCloseEnd,
                .receiveStart,
                .receiveEnd,
                .receiveSuccess,
                .sendStart,
                .sendEnd,
                .signUpAccountCreated,
                .signUpStart:
            AppsFlyerLib.shared().logEvent(event.rawValue, withValues: tags)
        case .loginEnd:
            AppsFlyerLib.shared().logEvent(AFEventLogin, withValues: tags)
            startIfReady()
        case .signUpEnd:
            AppsFlyerLib.shared().logEvent(AFEventCompleteRegistration, withValues: tags)
            startIfReady()
        default:
            break
        }
    }
    
    func handleURL(_ url: URL) -> Bool {
        guard isOneLink(url) else {
            return false
        }
        if hasConfigured {
            AppsFlyerLib.shared().handleUniversalLink(url)
        } else {
            AppGroupUserDefaults.pendingAppsFlyerDeeplink = url.absoluteString
        }
        return true
    }
    
    // A nil result lets the scene route activities that do not belong to AppsFlyer.
    func handleUserActivity(_ userActivity: NSUserActivity) -> Bool? {
        if userActivity.activityType == NSUserActivityTypeBrowsingWeb,
           let url = userActivity.webpageURL,
           isOneLink(url)
        {
            if hasConfigured {
                return AppsFlyerLib.shared().continue(userActivity, restorationHandler: nil)
            } else {
                AppGroupUserDefaults.pendingAppsFlyerDeeplink = url.absoluteString
                return true
            }
        } else {
            return nil
        }
    }
    
    func pendingReferralCode() -> String? {
        guard let code = AppGroupUserDefaults.appsFlyerReferralCode, !code.isEmpty else {
            return nil
        }
        if let savedAt = AppGroupUserDefaults.appsFlyerReferralCodeSavedAt,
           -savedAt.timeIntervalSinceNow > 7 * .day
        {
            clearPendingReferralCode()
            return nil
        }
        return code
    }
    
    func clearPendingReferralCode() {
        AppGroupUserDefaults.appsFlyerReferralCode = nil
        AppGroupUserDefaults.appsFlyerReferralCodeSavedAt = nil
    }
    
}

extension AppsFlyerService: AppsFlyerLibDelegate {
    
    // Handle Organic/Non-organic installation
    func onConversionDataSuccess(_ conversionInfo: [AnyHashable: Any]) {
        Logger.general.debug(category: "AppsFlyer", message: "status \(conversionInfo)")
        
        let status = conversionInfo["af_status"] as? String
        let mediaSource = conversionInfo["media_source"] as? String
        let campaign = conversionInfo["campaign"] as? String
        
        reporter.updateUserProperty(key: "af_source", value: status ?? "")
        reporter.updateUserProperty(key: "af_media_source", value: mediaSource ?? "")
        reporter.updateUserProperty(key: "af_campaign", value: campaign ?? "")
    }
    
    func onConversionDataFail(_ error: any Error) {
        Logger.general.error(category: "AppsFlyer", message: "onConversionDataFail: \(error)")
    }
    
}

extension AppsFlyerService: AppsFlyerDeepLinkDelegate {
    
    func didResolveDeepLink(_ result: DeepLinkResult) {
        switch result.status {
        case .found:
            guard let deepLink = result.deepLink, deepLink.deeplinkValue?.lowercased() == "referral" else {
                return
            }
            let referralCode: String
            if let code = deepLink.clickEvent["deep_link_sub1"] as? String, !code.isEmpty {
                referralCode = code
            } else if let code = deepLink.afSub1, !code.isEmpty {
                referralCode = code
            } else {
                Logger.general.error(category: "AppsFlyer", message: "Empty referral code")
                return
            }
            Logger.general.info(category: "AppsFlyer", message: "Referral code: \(referralCode)")
            DispatchQueue.main.async {
                if !deepLink.isDeferred,
                   LoginManager.shared.isLoggedIn,
                   let container = UIApplication.shared.homeContainerViewController
                {
                    container.presentReferralInput(code: referralCode)
                } else {
                    AppGroupUserDefaults.appsFlyerReferralCode = referralCode
                    AppGroupUserDefaults.appsFlyerReferralCodeSavedAt = Date()
                    reporter.report(event: .referralStart, tags: ["source": "signup"])
                    NotificationCenter.default.post(name: Self.didResolveDeepLinkNotification, object: self)
                }
            }
        case .failure:
            Logger.general.error(category: "AppsFlyer", message: "Deeplink failed: \(String(describing: result.error))")
        case .notFound:
            Logger.general.debug(category: "AppsFlyer", message: "Deeplink not found")
        @unknown default:
            break
        }
    }
    
}
