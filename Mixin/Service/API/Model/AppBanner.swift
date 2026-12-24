import Foundation
import MixinFoundation
import MixinClient

struct AppBanner: Codable {
    
    enum CodingKeys: String, CodingKey {
        case bannerID = "banner_id"
        case placement = "placement"
        case iconURL = "icon_url"
        case title = "title"
        case description = "description"
        case actionURL = "action_url"
        case actions = "actions"
        case trackingKey = "tracking_key"
        case endAt = "end_at"
        case chains = "chains"
    }
    
    let bannerID: String
    let placement: UnknownableEnum<Placement>
    let iconURL: String
    let title: String
    let description: String
    let actionURL: String?
    let actions: [Action]?
    let trackingKey: String
    let endAt: String
    let chains: [String]
    
    func available(to chainIDs: Set<String>) -> Bool {
        if chains.isEmpty {
            true
        } else {
            !chainIDs.intersection(chains).isEmpty
        }
    }
    
}

extension AppBanner {
    
    enum Placement: String {
        case wallet = "wallet_banner"
        case marketStock = "market_stock"
        case marketCrypto = "market_crypto"
        case marketPerps = "market_perps"
    }
    
    struct Action: Codable {
        
        enum CodingKeys: String, CodingKey {
            case label = "label"
            case action = "action"
        }
        
        let label: String
        let action: String
        
    }
    
}

extension AppBanner: Equatable {
    
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.bannerID == rhs.bannerID
    }
    
}

extension AppBanner: Hashable {
    
    func hash(into hasher: inout Hasher) {
        hasher.combine(bannerID)
    }
    
}

extension AppBanner {
    
    // nil for all chains
    static func loadFromCache(
        client: MixinClient,
        placement: Placement,
        chainIDs: Set<String>?,
    ) async throws -> [AppBanner] {
        let closedBannerIDs = Set(client.userDefaults.wallet[.closedBannerIDs])
        let banners: [AppBanner] = try await client.properties.jsonObject(forKey: .walletBanners) ?? []
        return banners.filter { banner in
            guard banner.placement.knownCase == placement,
                  !closedBannerIDs.contains(banner.bannerID),
                  let endAt = DateFormatter.iso8601Full.date(from: banner.endAt),
                  endAt.timeIntervalSinceNow >= 0 else {
                return false
            }
            return chainIDs.map { banner.available(to: $0) } ?? true
        }
    }
    
}
