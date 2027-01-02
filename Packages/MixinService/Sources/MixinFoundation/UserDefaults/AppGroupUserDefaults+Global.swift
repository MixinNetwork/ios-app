import Foundation

extension AppGroupUserDefaults {
    
    public enum Global: Sendable {}
    
    public var global: ScopeAccessor<Global> {
        ScopeAccessor(userDefaults: userDefaults, namespace: nil)
    }
    
}

extension AppGroupUserDefaults.Key where Scope == AppGroupUserDefaults.Global {
    
    public static var requiresUpdateVersion: AppGroupUserDefaults.Key<AppGroupUserDefaults.Global, String?> {
        .init("requires_update_version", defaultValue: nil)
    }
    
    public static var firstLaunchDate: AppGroupUserDefaults.Key<AppGroupUserDefaults.Global, Date?> {
        .init("first_launch_date", defaultValue: nil)
    }
    
    public static var currencyRates: AppGroupUserDefaults.Key<AppGroupUserDefaults.Global, [String: Double]> {
        .init("currency_rates", defaultValue: [:])
    }
    
    public static var serverIndex: AppGroupUserDefaults.Key<AppGroupUserDefaults.Global, Int> {
        .init("server_index", defaultValue: 0)
    }
    
    public static var notificationTipDismissalDate: AppGroupUserDefaults.Key<AppGroupUserDefaults.Global, Date?> {
        .init("notification_bulletin_dismissal_date", defaultValue: nil)
    }
    
    public static var appUpdateTipDismissalDate: AppGroupUserDefaults.Key<AppGroupUserDefaults.Global, Date?> {
        .init("app_update_bulletin_dismissal_date", defaultValue: nil)
    }
    
    public static var appRatingRequestDate: AppGroupUserDefaults.Key<AppGroupUserDefaults.Global, Date?> {
        .init("app_rating_request_date", defaultValue: nil)
    }
    
    // Key is chain ID
    public static var web3RPCURL: AppGroupUserDefaults.Key<AppGroupUserDefaults.Global, [String: String]> {
        .init("web3_rpc", defaultValue: [:])
    }
    
    public static var isClockSkewed: AppGroupUserDefaults.Key<AppGroupUserDefaults.Global, Bool> {
        .init("clock_skew", defaultValue: false)
    }
    
    // Key is app ID
    public static var appPublicKey: AppGroupUserDefaults.Key<AppGroupUserDefaults.Global, [String: Data]> {
        .init("app_public_key", defaultValue: [:])
    }
    
    public static var accountVerificationIntent: AppGroupUserDefaults.Key<AppGroupUserDefaults.Global, Int?> {
        .init("account_verification_intent", defaultValue: nil)
    }
    
    public static var pendingAppsFlyerDeeplink: AppGroupUserDefaults.Key<AppGroupUserDefaults.Global, String?> {
        .init("pending_apps_flyer_deeplink", defaultValue: nil)
    }
    
    public static var appsFlyerReferralCode: AppGroupUserDefaults.Key<AppGroupUserDefaults.Global, String?> {
        .init("apps_flyer_ref_code", defaultValue: nil)
    }
    
    public static var appsFlyerReferralCodeSavedAt: AppGroupUserDefaults.Key<AppGroupUserDefaults.Global, Date?> {
        .init("apps_flyer_ref_code_date", defaultValue: nil)
    }
    
}
