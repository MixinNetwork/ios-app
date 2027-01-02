import Foundation

struct BotServiceConfig: Sendable, Equatable {
    
    static let route = BotServiceConfig(
        botUserID: BotUserID.mixinRoute,
        host: "https://api.route.mixin.one",
        logCategory: "RouteAPI",
    )
    
    static let rewards = BotServiceConfig(
        botUserID: BotUserID.rewards,
        host: "https://api.reward.mixin.one",
        logCategory: "RewardAPI",
    )
    
    static let cash = BotServiceConfig(
        botUserID: BotUserID.mixinCash,
        host: "https://api.cash.mixin.one",
        logCategory: "CashAPI",
    )
    
    static let earn = BotServiceConfig(
        botUserID: BotUserID.mixinEarn,
        host: "https://api.earn.mixin.one",
        logCategory: "EarnAPI",
    )
    
    let botUserID: String
    let host: String
    let logCategory: String
    
}
