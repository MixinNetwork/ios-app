import Foundation

public enum PeriodicPINVerificationInterval {
    public static let min: TimeInterval = 60 * 10
    public static let max: TimeInterval = 60 * 60 * 24
}

extension AppGroupUserDefaults {
    
    public enum Wallet: Sendable {
        public static let didChangeWalletIntroductionNotification = Notification.Name("one.mixin.services.DidChangeWalletIntro")
    }
    
}

extension AppGroupUserDefaults.Key where Scope == AppGroupUserDefaults.Wallet {
    
    public static var lastPINVerifiedDate: AppGroupUserDefaults.Key<AppGroupUserDefaults.Wallet, Date?> {
        .init("last_pin_verified_date", defaultValue: nil)
    }
    
    public static var periodicPINVerificationInterval: AppGroupUserDefaults.Key<AppGroupUserDefaults.Wallet, TimeInterval> {
        .init("periodic_pin_verification_interval", defaultValue: PeriodicPINVerificationInterval.min)
    }
    
    public static var payWithBiometricAuthentication: AppGroupUserDefaults.Key<AppGroupUserDefaults.Wallet, Bool> {
        .init("pay_with_biometric_auth", defaultValue: false)
    }
    
    public static var biometricPaymentExpirationInterval: AppGroupUserDefaults.Key<AppGroupUserDefaults.Wallet, TimeInterval> {
        .init("biometric_payment_expiration_interval", defaultValue: 60 * 120)
    }
    
    public static var defaultTransferAssetID: AppGroupUserDefaults.Key<AppGroupUserDefaults.Wallet, String?> {
        .init("default_transfer_asset_id", defaultValue: nil)
    }
    
    public static var withdrawnAddressIDs: AppGroupUserDefaults.Key<AppGroupUserDefaults.Wallet, [String: Bool]> {
        .init("withdrawn_asset_ids", defaultValue: [:])
    }
    
    public static var currencyCode: AppGroupUserDefaults.Key<AppGroupUserDefaults.Wallet, String?> {
        .init("currency_code", defaultValue: nil)
    }
    
    public static var areOutputSequencesReloaded: AppGroupUserDefaults.Key<AppGroupUserDefaults.Wallet, Bool> {
        .init("output_sequences_reloaded", defaultValue: false)
    }
    
    public static var swapTokens: AppGroupUserDefaults.Key<AppGroupUserDefaults.Wallet, [String]> {
        .init("swap_tokens", defaultValue: [])
    }
    
    public static var tradeMode: AppGroupUserDefaults.Key<AppGroupUserDefaults.Wallet, Int> {
        .init("trade_mode", defaultValue: 0)
    }
    
    public static var lastSelectedCategory: AppGroupUserDefaults.Key<AppGroupUserDefaults.Wallet, Int> {
        .init("last_selected_category", defaultValue: 0)
    }
    
    public static var lastSelectedWalletRawValue: AppGroupUserDefaults.Key<AppGroupUserDefaults.Wallet, String> {
        .init("last_selected_wallet", defaultValue: "p")
    }
    
    public static var dappConnectionWalletID: AppGroupUserDefaults.Key<AppGroupUserDefaults.Wallet, String?> {
        .init("dapp_connection_wallet_id", defaultValue: nil)
    }
    
    public static var hasViewedPrivacyWalletIntroduction: AppGroupUserDefaults.Key<AppGroupUserDefaults.Wallet, Bool> {
        .init("has_viewed_privacy_wallet_tip", defaultValue: false)
    }
    
    public static var hasViewedClassicWalletIntroduction: AppGroupUserDefaults.Key<AppGroupUserDefaults.Wallet, Bool> {
        .init("has_viewed_classic_wallet_tip", defaultValue: false)
    }
    
    public static var hasViewedSafeWalletIntroduction: AppGroupUserDefaults.Key<AppGroupUserDefaults.Wallet, Bool> {
        .init("has_viewed_safe_wallet_tip", defaultValue: false)
    }
    
    public static var lastBuyingAssetID: AppGroupUserDefaults.Key<AppGroupUserDefaults.Wallet, String?> {
        .init("last_buy_asset", defaultValue: nil)
    }
    
    public static var lastBuyingCurrencyCode: AppGroupUserDefaults.Key<AppGroupUserDefaults.Wallet, String?> {
        .init("last_buy_currency", defaultValue: nil)
    }
    
    // Key is market ID
    public static var lastPerpsLeverageMultiplier: AppGroupUserDefaults.Key<AppGroupUserDefaults.Wallet, [String: Int]> {
        .init("last_perps_leverage", defaultValue: [:])
    }
    
    public static var perpsClosingConditionInputContent: AppGroupUserDefaults.Key<AppGroupUserDefaults.Wallet, Int> {
        .init("perps_closing_condition_input_content", defaultValue: 0)
    }
    
    public static var perpsOpenPositionTakeProfitDismissalDate: AppGroupUserDefaults.Key<AppGroupUserDefaults.Wallet, Date> {
        .init("perps_open_position_take_profit_dismissal", defaultValue: .distantPast)
    }
    
    public static var perpsOpenPositionStopLossDismissalDate: AppGroupUserDefaults.Key<AppGroupUserDefaults.Wallet, Date> {
        .init("perps_open_position_stop_loss_dismissal", defaultValue: .distantPast)
    }
    
    public static var reducePerpsPositionAmountDisplay: AppGroupUserDefaults.Key<AppGroupUserDefaults.Wallet, Int?> {
        .init("reduce_perp_position_amount_display", defaultValue: nil)
    }
    
    public static var perpsPriceDisplay: AppGroupUserDefaults.Key<AppGroupUserDefaults.Wallet, Int> {
        .init("perps_price_display", defaultValue: 0)
    }
    
    public static var marketChartPeriod: AppGroupUserDefaults.Key<AppGroupUserDefaults.Wallet, String?> {
        .init("market_chart_period", defaultValue: nil)
    }
    
    public static var perpsChartTimeFrame: AppGroupUserDefaults.Key<AppGroupUserDefaults.Wallet, String?> {
        .init("perps_chart_time_frame", defaultValue: nil)
    }
    
    public static var closedBannerIDs: AppGroupUserDefaults.Key<AppGroupUserDefaults.Wallet, [String]> {
        .init("closed_banner_ids", defaultValue: [])
    }
    
}
