import Foundation
import GRDB
import MixinClient

class PerpetualMarket: Codable, DatabaseColumnConvertible, FetchableRecord, @unchecked Sendable {
    
    enum CodingKeys: String, CodingKey {
        case marketID = "market_id"
        case displaySymbol = "display_symbol"
        case tokenSymbol = "token_symbol"
        case quoteSymbol = "quote_symbol"
        case markPrice = "mark_price"
        case leverage = "leverage"
        case iconURL = "icon_url"
        case fundingRate = "funding_rate"
        case minAmount = "min_amount"
        case maxAmount = "max_amount"
        case last = "last"
        case volume = "volume"
        case high = "high"
        case low = "low"
        case openPrice = "open"
        case change = "change"
        case bidPrice = "bid_price"
        case askPrice = "ask_price"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case category = "category"
        case tags = "tags"
        case priceScale = "price_scale"
        case descriptions = "descriptions"
        case fundingIntervalHours = "funding_interval_hours"
        case nextFundingAt = "next_funding_at"
        case openInterest = "open_interest"
        case tradeVolumeScore1D = "trade_volume_score_1d"
        case quantityScale = "quantity_scale"
        case minOrderValue = "min_order_value"
        case feeRate = "fee_rate"
    }
    
    enum Category: String, CaseIterable, Sendable {
        case crypto = "crypto"
        case stocks = "stocks"
        case indices = "indices"
        case commodities = "commodities"
        case forex = "forex"
        case memes = "memes"
    }
    
    let marketID: String
    let displaySymbol: String
    let tokenSymbol: String
    let quoteSymbol: String
    let markPrice: String
    let leverage: Int
    let iconURL: String
    let fundingRate: String
    let minAmount: String
    let maxAmount: String
    let last: String
    let volume: String
    let high: String
    let low: String
    let openPrice: String
    let change: String
    let bidPrice: String
    let askPrice: String
    let createdAt: String
    let updatedAt: String
    let category: UnknownableEnum<Category>
    let tags: [String]
    let priceScale: Int
    let descriptions: [String: String]?
    let fundingIntervalHours: Int
    let nextFundingAt: String
    let openInterest: String
    let tradeVolumeScore1D: Int
    let quantityScale: Int
    let minOrderValue: String
    let feeRate: String
    
    var canonicalPriceFormatStyle: Decimal.FormatStyle {
        Decimal.FormatStyle.number
            .locale(.enUSPOSIX)
            .grouping(.never)
            .sign(strategy: .never)
            .rounded(rule: .towardZero)
            .precision(.fractionLength(0...priceScale))
    }
    
    var canonicalQuantityFormatStyle: Decimal.FormatStyle {
        Decimal.FormatStyle.number
            .locale(.enUSPOSIX)
            .grouping(.never)
            .sign(strategy: .never)
            .rounded(rule: .towardZero)
            .precision(.fractionLength(0...quantityScale))
    }
    
    private(set) lazy var decimalMarkPrice = Decimal(string: markPrice, locale: .enUSPOSIX) ?? 0
    private(set) lazy var localizedMarkPrice = decimalMarkPrice.formatted(
        PerpetualMarket.userDisplayPriceFormatStyle(scale: priceScale)
    )
    private(set) lazy var decimalLastPrice = Decimal(string: last, locale: .enUSPOSIX) ?? 0
    private(set) lazy var localizedLastPrice = decimalLastPrice.formatted(
        PerpetualMarket.userDisplayPriceFormatStyle(scale: priceScale)
    )
    
    private(set) lazy var decimalVolume = Decimal(string: volume, locale: .enUSPOSIX) ?? 0
    private(set) lazy var prettyVolume = NamedLargeNumberFormatter.string(number: decimalVolume, currency: .usd)
    
    private(set) lazy var decimalChange = Decimal(string: change, locale: .enUSPOSIX) ?? 0
    private(set) lazy var changePercentage = NumberFormatter.percentage.string(decimal: decimalChange) ?? "-%"
    
    private(set) lazy var decimalMinAmount = Decimal(string: minAmount, locale: .enUSPOSIX) ?? 1
    private(set) lazy var decimalMinOrderValue = Decimal(string: minOrderValue, locale: .enUSPOSIX) ?? 0
    
    private(set) lazy var decimalFeeRate = Decimal(string: feeRate, locale: .enUSPOSIX)
    
    init(
        marketID: String,
        displaySymbol: String,
        tokenSymbol: String,
        quoteSymbol: String,
        markPrice: String,
        leverage: Int,
        iconURL: String,
        fundingRate: String,
        minAmount: String,
        maxAmount: String,
        last: String,
        volume: String,
        high: String,
        low: String,
        openPrice: String,
        change: String,
        bidPrice: String,
        askPrice: String,
        createdAt: String,
        updatedAt: String,
        category: UnknownableEnum<PerpetualMarket.Category>,
        tags: [String],
        priceScale: Int,
        descriptions: [String : String]?,
        fundingIntervalHours: Int,
        nextFundingAt: String,
        openInterest: String,
        tradeVolumeScore1D: Int,
        quantityScale: Int,
        minOrderValue: String,
        feeRate: String,
    ) {
        self.marketID = marketID
        self.displaySymbol = displaySymbol
        self.tokenSymbol = tokenSymbol
        self.quoteSymbol = quoteSymbol
        self.markPrice = markPrice
        self.leverage = leverage
        self.iconURL = iconURL
        self.fundingRate = fundingRate
        self.minAmount = minAmount
        self.maxAmount = maxAmount
        self.last = last
        self.volume = volume
        self.high = high
        self.low = low
        self.openPrice = openPrice
        self.change = change
        self.bidPrice = bidPrice
        self.askPrice = askPrice
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.category = category
        self.tags = tags
        self.priceScale = priceScale
        self.descriptions = descriptions
        self.fundingIntervalHours = fundingIntervalHours
        self.nextFundingAt = nextFundingAt
        self.openInterest = openInterest
        self.tradeVolumeScore1D = tradeVolumeScore1D
        self.quantityScale = quantityScale
        self.minOrderValue = minOrderValue
        self.feeRate = feeRate
    }
    
}

extension PerpetualMarket: TableRecord, PersistableRecord {
    
    static let databaseTableName = "markets"
    
}

extension PerpetualMarket {
    
    static func userDisplayPriceFormatStyle(
        scale: Int
    ) -> Decimal.FormatStyle.Currency {
        .currency(code: "USD")
        .presentation(.narrow)
        .precision(.fractionLength(0...scale))
        .rounded(rule: .towardZero)
    }
    
}

extension PerpetualMarket {
    
    enum QueryCategory: Sendable {
        case watchlist
        case all
        case categorized(Category)
    }
    
    enum RequestCategory: String, CaseIterable, Sendable {
        case all
        case favorite
        case featured
    }
    
}

extension PerpetualMarket {
    
    struct FavoriteStorage: Codable, FetchableRecord, TableRecord, PersistableRecord, DatabaseColumnConvertible, Sendable {
        
        enum CodingKeys: String, CodingKey {
            case marketID = "market_id"
            case isFavorite = "is_favored"
            case createdAt = "created_at"
        }
        
        static let databaseTableName = "favorites"
        
        let marketID: String
        let isFavorite: Bool
        let createdAt: String
        
    }
    
}

extension PerpetualMarket {
    
    struct Ordering: Equatable, Hashable, CustomDebugStringConvertible, Sendable {
        
        enum Field: Equatable, Hashable, Sendable {
            case volume
            case price
            case change
            case score
            case addedAt
        }
        
        let field: Field
        let direction: OrderingDirection
        
        var debugDescription: String {
            var description = switch field {
            case .volume:
                "Volume"
            case .price:
                "Price"
            case .change:
                "24H%"
            case .score:
                "Score"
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
