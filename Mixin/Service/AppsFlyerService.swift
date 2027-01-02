import Foundation
import MixinFoundation
import MixinReporting
import AppsFlyerLib
import FirebaseAnalytics
import MixinClient

final class AppsFlyerService: NSObject {
    
    static let shared = AppsFlyerService()
    static let didResolveDeepLinkNotification = Notification.Name("one.mixin.messenger.AppsFlyerService.didResolveDeepLink")
    
    private let oneLinkHost = "mixin.onelink.me"
    
    @MainActor private var launchURL: URL?
    @MainActor private var logger: MixinLogger?
    private var hasConfigured = false
    
    private override init() {
        super.init()
    }
    
    @MainActor
    func configure(logger: MixinLogger) {
        self.logger = logger
        guard !hasConfigured else {
            return
        }
        AppsFlyerLib.shared().initialize(devKey: MixinKeys.appsFlyer, appId: appStoreAppID)
        AppsFlyerLib.shared().delegate = self
        AppsFlyerLib.shared().deepLinkDelegate = self
        AppsFlyerLib.shared().deepLinkTimeout = UInt(10 * MSEC_PER_SEC)
        AppsFlyerLib.shared().registerSessionReadyListener {
            self.log(.info, "Session ready")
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
                    self.log(.error, "Get ga_session_id: \(error)")
                } else {
                    ErrorReporting.report(error: error)
                }
            }
            self.log(.debug, "Reporting \(customData)")
            AppsFlyerLib.shared().customData = customData
            do {
                try await AppsFlyerLib.shared().start()
                let storedLink: String?
                if let defaults = globalDefaults {
                    storedLink = defaults[.pendingAppsFlyerDeeplink]
                    defaults[.pendingAppsFlyerDeeplink] = nil
                } else {
                    storedLink = nil
                }
                let url = launchURL ?? storedLink.flatMap { URL(string: $0) }
                launchURL = nil
                if let url, url.host?.lowercased() == oneLinkHost {
                    AppsFlyerLib.shared().handleUniversalLink(url)
                }
            } catch {
                let nsError = error as NSError
                if nsError.domain == "com.appsflyer.sdk.event" && nsError.code == 10 {
                    // AppsFlyer throttles session starts via `minTimeBetweenSessions`, which this
                    // method can hit when called again shortly after a previous call.
                    self.log(.info, "Start throttled: \(error)")
                } else {
                    ErrorReporting.report(error: error)
                }
            }
        }
    }
    
    func setCustomerUserID(_ userIDHash: String?) {
        AppsFlyerLib.shared().customerUserID = userIDHash
    }
    
    func report(event: EventReporting.Event, tags: [String: String]?) {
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
    
    @MainActor
    func handleURL(_ url: URL) -> Bool {
        guard url.host?.lowercased() == oneLinkHost else {
            return false
        }
        if hasConfigured {
            AppsFlyerLib.shared().handleOpen(url, options: nil)
            return true
        } else {
            savePendingLink(url)
            return true
        }
    }
    
    // A nil result lets the scene route activities that do not belong to AppsFlyer.
    @MainActor
    func handleUserActivity(_ userActivity: NSUserActivity) -> Bool? {
        if userActivity.activityType == NSUserActivityTypeBrowsingWeb,
           let url = userActivity.webpageURL,
           url.host?.lowercased() == oneLinkHost
        {
            if hasConfigured {
                return AppsFlyerLib.shared().continue(userActivity, restorationHandler: nil)
            } else {
                savePendingLink(url)
                return true
            }
        } else {
            return nil
        }
    }
    
    @MainActor
    func pendingReferralCode() -> String? {
        guard let defaults = globalDefaults,
              let code = defaults[.appsFlyerReferralCode],
              !code.isEmpty
        else {
            return nil
        }
        if let date = defaults[.appsFlyerReferralCodeSavedAt], -date.timeIntervalSinceNow > 7 * .day {
            defaults[.appsFlyerReferralCode] = nil
            defaults[.appsFlyerReferralCodeSavedAt] = nil
            return nil
        }
        return code
    }
    
    func clearPendingReferralCode() {
        Task { @MainActor in
            guard let defaults = globalDefaults else {
                return
            }
            defaults[.appsFlyerReferralCode] = nil
            defaults[.appsFlyerReferralCodeSavedAt] = nil
        }
    }
    
    @MainActor
    private func savePendingLink(_ url: URL) {
        launchURL = url
        globalDefaults?[.pendingAppsFlyerDeeplink] = url.absoluteString
    }
    
    @MainActor
    private var globalDefaults: UserDefaultsService.Global? {
        switch AppDelegate.current.sessionHost.sessionState {
        case let .signedIn(session):
            session.client.userDefaults.global
        case let .onboarding(client):
            client.userDefaults.global
        case .launching, .protectedDataUnavailable, .requiresUpdate, .failed:
            nil
        }
    }
    
    private func log(_ level: MixinLogLevel, _ message: String) {
        Task { @MainActor in
            self.logger?.log(
                level: level,
                category: "AppsFlyer",
                message: message,
                metadata: [:],
            )
        }
    }
    
}

extension AppsFlyerService: AppsFlyerLibDelegate {
    
    // Handle Organic/Non-organic installation
    func onConversionDataSuccess(_ conversionInfo: [AnyHashable: Any]) {
        self.log(.debug, "status \(conversionInfo)")
        
        let status = conversionInfo["af_status"] as? String
        let mediaSource = conversionInfo["media_source"] as? String
        let campaign = conversionInfo["campaign"] as? String
        
        EventReporting.updateUserProperty(key: "af_source", value: status ?? "")
        EventReporting.updateUserProperty(key: "af_media_source", value: mediaSource ?? "")
        EventReporting.updateUserProperty(key: "af_campaign", value: campaign ?? "")
    }
    
    func onConversionDataFail(_ error: any Error) {
        self.log(.error, "onConversionDataFail: \(error)")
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
                self.log(.error, "Empty referral code")
                return
            }
            self.log(.info, "Referral code: \(referralCode)")
            Task { @MainActor in
                guard let defaults = globalDefaults else {
                    log(.error, "Failed to save referral: client inactive")
                    return
                }
                defaults[.appsFlyerReferralCode] = referralCode
                defaults[.appsFlyerReferralCodeSavedAt] = Date()
                EventReporting.report(event: .referralStart, tags: ["source": "signup"])
                NotificationCenter.default.post(name: Self.didResolveDeepLinkNotification, object: self)
            }
        case .failure:
            self.log(.error, "Deeplink failed: \(String(describing: result.error))")
        case .notFound:
            self.log(.debug, "Deeplink not found")
        @unknown default:
            break
        }
    }
    
}
