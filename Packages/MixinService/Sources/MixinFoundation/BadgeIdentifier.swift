public enum BadgeIdentifier: String, CaseIterable, Sendable {
    case moreTab = "more_tab"
    case walletSwitch = "wallet_switch"
    case addWalletAction = "add_wallet"
    case buy = "buying"
    case trade = "swap"
    case tradeOrder = "swap_order"
    case membership = "membership"
    case referral = "referral"
    case safeVault = "safe_vault"
    case advancedTrade = "advanced_trade"
    case perps = "perps"
    case perpsManual = "perps_manual"
    case spotTradingManual = "spot_trade_manual"
    case freeTransfer = "free_transfer"
    case perpsTakeProfit = "perps_take_profit"
    case perpsStopLoss = "perps_stop_loss"
    case addWalletBanner = "add_wallet_tip"
    case walletHomeReferral = "wallet_home_referral"
    case addressBook = "address_book"
    
    public var propertyKey: String {
        "has_viewed_" + rawValue
    }
}
