import Foundation
import GRDB
import MixinClient

class Market: Codable, DatabaseColumnConvertible, FetchableRecord {
    
    enum CodingKeys: String, CodingKey, CaseIterable {
        case coinID = "coin_id"
        case name = "name"
        case symbol = "symbol"
        case iconURL = "icon_url"
        case currentPrice = "current_price"
        case marketCap = "market_cap"
        case marketCapRank = "market_cap_rank"
        case totalVolume = "total_volume"
        case high24H = "high_24h"
        case low24H = "low_24h"
        case priceChange24H = "price_change_24h"
        case priceChangePercentage1H = "price_change_percentage_1h"
        case priceChangePercentage24H = "price_change_percentage_24h"
        case priceChangePercentage7D = "price_change_percentage_7d"
        case priceChangePercentage30D = "price_change_percentage_30d"
        case marketCapChange24H = "market_cap_change_24h"
        case marketCapChangePercentage24H = "market_cap_change_percentage_24h"
        case circulatingSupply = "circulating_supply"
        case totalSupply = "total_supply"
        case maxSupply = "max_supply"
        case ath = "ath"
        case athChangePercentage = "ath_change_percentage"
        case athDate = "ath_date"
        case atl = "atl"
        case atlChangePercentage = "atl_change_percentage"
        case atlDate = "atl_date"
        case assetIDs = "asset_ids"
        case sparklineIn7D = "sparkline_in_7d"
        case sparklineIn24H = "sparkline_in_24h"
        case updatedAt = "updated_at"
        case descriptions = "descriptions"
        case perpsMarketID = "perps_market_id"
    }
    
    let coinID: String
    let name: String
    let symbol: String
    let iconURL: String
    let currentPrice: String
    let marketCap: String
    let marketCapRank: String
    let totalVolume: String
    let high24H: String
    let low24H: String
    let priceChange24H: String
    let priceChangePercentage1H: String
    let priceChangePercentage24H: String
    let priceChangePercentage7D: String
    let priceChangePercentage30D: String
    let marketCapChange24H: String
    let marketCapChangePercentage24H: String
    let circulatingSupply: String
    let totalSupply: String
    let maxSupply: String
    let ath: String
    let athChangePercentage: String
    let athDate: String
    let atl: String
    let atlChangePercentage: String
    let atlDate: String
    let assetIDs: [String]?
    let sparklineIn7D: String
    let sparklineIn24H: String
    let updatedAt: String
    let descriptions: [String: String]?
    let perpsMarketID: String?
    
    private(set) lazy var decimalMarketCap = Decimal(string: marketCap, locale: .enUSPOSIX) ?? 0
    
    private(set) lazy var numberedRank: String? = {
        if marketCapRank.isEmpty  {
            nil
        } else {
            "#" + marketCapRank
        }
    }()
    
    private(set) lazy var decimalVolume = Decimal(string: totalVolume, locale: .enUSPOSIX) ?? 0
    
    private(set) lazy var localizedUSDPrice = CurrencyFormatter.localizedString(
        from: decimalPrice,
        format: .fiatMoneyPrice,
        sign: .never,
        symbol: .custom("USD")
    )
    
    private(set) lazy var decimalPrice = Decimal(string: currentPrice, locale: .enUSPOSIX) ?? 0
    
    private(set) lazy var decimalPriceChangePercentage7D = Decimal(string: priceChangePercentage7D, locale: .enUSPOSIX) ?? 0
    private(set) lazy var localizedPriceChangePercentage7D = NumberFormatter.percentage.string(decimal: decimalPriceChangePercentage7D / 100) ?? ""
    private(set) lazy var sparklineIn7DURL = URL(string: sparklineIn7D)
    
    private(set) lazy var decimalPriceChangePercentage24H = Decimal(string: priceChangePercentage24H, locale: .enUSPOSIX) ?? 0
    private(set) lazy var localizedPriceChangePercentage24H = NumberFormatter.percentage.string(decimal: decimalPriceChangePercentage24H / 100) ?? ""
    private(set) lazy var localizedPriceChangePercentage24HAlwaysSign = PercentageFormatter.string(from: decimalPriceChangePercentage24H / 100, format: .pretty, sign: .always)
    private(set) lazy var sparklineIn24HURL = URL(string: sparklineIn24H)
    
    private(set) lazy var localizedDescription: String? = {
        if let description = descriptions?[Self.languageIdentifier],
           !description.isEmpty
        {
            return description
        } else {
            return nil
        }
    }()
    
    init(
        coinID: String, name: String, symbol: String, iconURL: String, currentPrice: String,
        marketCap: String, marketCapRank: String, totalVolume: String, high24H: String,
        low24H: String, priceChange24H: String, priceChangePercentage1H: String,
        priceChangePercentage24H: String, priceChangePercentage7D: String,
        priceChangePercentage30D: String, marketCapChange24H: String,
        marketCapChangePercentage24H: String, circulatingSupply: String, 
        totalSupply: String, maxSupply: String, ath: String, athChangePercentage: String,
        athDate: String, atl: String, atlChangePercentage: String, atlDate: String,
        assetIDs: [String]?, sparklineIn7D: String, sparklineIn24H: String, updatedAt: String,
        descriptions: [String: String]?, perpsMarketID: String?,
    ) {
        self.coinID = coinID
        self.name = name
        self.symbol = symbol
        self.iconURL = iconURL
        self.currentPrice = currentPrice
        self.marketCap = marketCap
        self.marketCapRank = marketCapRank
        self.totalVolume = totalVolume
        self.high24H = high24H
        self.low24H = low24H
        self.priceChange24H = priceChange24H
        self.priceChangePercentage1H = priceChangePercentage1H
        self.priceChangePercentage24H = priceChangePercentage24H
        self.priceChangePercentage7D = priceChangePercentage7D
        self.priceChangePercentage30D = priceChangePercentage30D
        self.marketCapChange24H = marketCapChange24H
        self.marketCapChangePercentage24H = marketCapChangePercentage24H
        self.circulatingSupply = circulatingSupply
        self.totalSupply = totalSupply
        self.maxSupply = maxSupply
        self.ath = ath
        self.athChangePercentage = athChangePercentage
        self.athDate = athDate
        self.atl = atl
        self.atlChangePercentage = atlChangePercentage
        self.atlDate = atlDate
        self.assetIDs = assetIDs
        self.sparklineIn7D = sparklineIn7D
        self.sparklineIn24H = sparklineIn24H
        self.updatedAt = updatedAt
        self.descriptions = descriptions
        self.perpsMarketID = perpsMarketID
    }
    
    func replacingMarketCapRank(with rank: String) -> Market {
        Market(
            coinID: coinID,
            name: name,
            symbol: symbol,
            iconURL: iconURL,
            currentPrice: currentPrice,
            marketCap: marketCap,
            marketCapRank: rank,
            totalVolume: totalVolume,
            high24H: high24H,
            low24H: low24H,
            priceChange24H: priceChange24H,
            priceChangePercentage1H: priceChangePercentage1H,
            priceChangePercentage24H: priceChangePercentage24H,
            priceChangePercentage7D: priceChangePercentage7D,
            priceChangePercentage30D: priceChangePercentage30D,
            marketCapChange24H: marketCapChange24H,
            marketCapChangePercentage24H: marketCapChangePercentage24H,
            circulatingSupply: circulatingSupply,
            totalSupply: totalSupply,
            maxSupply: maxSupply,
            ath: ath,
            athChangePercentage: athChangePercentage,
            athDate: athDate,
            atl: atl,
            atlChangePercentage: atlChangePercentage,
            atlDate: atlDate,
            assetIDs: assetIDs,
            sparklineIn7D: sparklineIn7D,
            sparklineIn24H: sparklineIn24H,
            updatedAt: updatedAt,
            descriptions: descriptions,
            perpsMarketID: perpsMarketID,
        )
    }
    
}

extension Market: TableRecord, PersistableRecord {
    
    static let databaseTableName = "markets"
    
}

extension Market {
    
    static let languageIdentifier = if #available(iOS 16, *) {
        Locale.current.language.languageCode?.identifier ?? "en"
    } else {
        Locale.current.languageCode ?? "en"
    }
    
}

extension Market {
    
    enum QueryCategory: CaseIterable {
        case watchlist
        case trending
        case topGainer
        case topLoser
        case all
        case stock
    }
    
    enum RequestCategory: String, CaseIterable {
        case all
        case favorite
        case trending
        case stocks
        case topGainers = "top_gainers"
        case topLosers = "top_losers"
        case featured = "featured"
    }
    
}

extension Market {
    
    enum DatabaseCategory: Int {
        case trending   = 1
        case topGainer  = 2
        case topLoser   = 3
        case stock      = 4
        case featured   = 5
    }
    
    struct CategoryStorage: Encodable, PersistableRecord {
        
        enum CodingKeys: String, CodingKey {
            case coinID = "coin_id"
            case category = "category"
        }
        
        static let databaseTableName = "market_categories"
        
        let coinID: String
        let category: Int
        
        init(coinID: String, category: DatabaseCategory) {
            self.coinID = coinID
            self.category = category.rawValue
        }
        
    }
    
}

extension Market {
    
    struct MarketCapRankStorage: Codable, PersistableRecord {
        
        enum CodingKeys: String, CodingKey {
            case coinID = "coin_id"
            case marketCapRank = "market_cap_rank"
            case updatedAt = "updated_at"
        }
        
        static let databaseTableName = "market_cap_ranks"
        
        let coinID: String
        let marketCapRank: String
        let updatedAt: String
        
    }
    
    var rankStorage: MarketCapRankStorage {
        MarketCapRankStorage(
            coinID: coinID,
            marketCapRank: marketCapRank,
            updatedAt: updatedAt
        )
    }
    
}

extension Market {
    
    struct FavoriteStorage: Codable, FetchableRecord, TableRecord, PersistableRecord, DatabaseColumnConvertible {
        
        enum CodingKeys: String, CodingKey {
            case coinID = "coin_id"
            case isFavored = "is_favored"
            case createdAt = "created_at"
        }
        
        static let databaseTableName = "market_favored"
        
        let coinID: String
        let isFavored: Bool
        let createdAt: String
        
        init(coinID: String, isFavored: Bool, createdAt: String) {
            self.coinID = coinID
            self.isFavored = isFavored
            self.createdAt = createdAt
        }
        
    }
    
}

extension Market {
    
    func localizedMarketCap(currency: FiatCurrency) -> String {
        NamedLargeNumberFormatter.string(
            number: decimalMarketCap * currency.decimalRate,
            currency: currency,
        )
    }
    
    func prettyVolume(currency: FiatCurrency) -> String {
        NamedLargeNumberFormatter.string(
            number: decimalVolume * currency.decimalRate,
            currency: currency,
        )
    }
    
    func localizedPrice(currency: FiatCurrency) -> String {
        CurrencyFormatter.localizedString(
            from: decimalPrice * currency.decimalRate,
            format: .fiatMoneyPrice,
            sign: .never,
            symbol: .currencySymbol(currency),
        )
    }
    
}

extension Market {
    
    struct Ordering: Equatable, Hashable, CustomDebugStringConvertible {
        
        enum Field: Equatable, Hashable {
            case marketCap
            case volume
            case price
            case change(MarketChangePeriod)
            case rowid
            case addedAt
        }
        
        let field: Field
        let direction: OrderingDirection
        
        var debugDescription: String {
            var description = switch field {
            case .marketCap:
                "MarketCap"
            case .volume:
                "Volume"
            case .price:
                "Price"
            case .change(let period):
                switch period {
                case .twentyFourHours:
                    "24H%"
                case .sevenDays:
                    "7D%"
                }
            case .rowid:
                "RowID"
            case .addedAt:
                "AddedAt"
            }
            switch direction {
            case .ascending:
                description += " ↑"
            case .descending:
                description += " ↓"
            }
            return description
        }
        
        init(field: Field, direction: OrderingDirection) {
            self.field = field
            self.direction = direction
        }
        
        func directionToggled() -> Ordering {
            Ordering(field: field, direction: direction.toggled())
        }
        
    }
    
}
