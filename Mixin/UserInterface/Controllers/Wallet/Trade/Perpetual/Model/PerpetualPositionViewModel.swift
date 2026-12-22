import Foundation
import MixinFoundation
import MixinClient

struct PerpetualPositionViewModel {
    
    let wallet: Wallet
    let position: PerpetualPositionItem
    let side: PerpetualOrderSide
    let directionWithSymbol: String
    let leverage: String
    let pnl: String
    let pnlColor: MarketColor
    let decimalROE: Decimal?
    let roeWithSign: String?
    let roeWithoutSign: String?
    let pnlWithROE: String
    let decimalQuantity: Decimal
    let quantity: String
    let orderValueInToken: String
    let decimalEntryPrice: Decimal?
    let entryPrice: String
    let date: String
    let state: PerpetualPosition.State?
    let decimalMargin: Decimal
    let margin: String
    let decimalLiquidationPrice: Decimal?
    let liquidationPrice: String?
    let takeProfitPrice: Decimal?
    let stopLossPrice: Decimal?
    let orderValueInFiatMoney: String?
    
    init(wallet: Wallet, position: PerpetualPositionItem) {
        let pnl = position.decimalUnrealizedPnL
        let decimalEntryPrice = Decimal(string: position.entryPrice, locale: .enUSPOSIX)
        let decimalQuantity = Decimal(string: position.quantity, locale: .enUSPOSIX) ?? 0
        let leverage = PerpetualLeverage.stringRepresentation(multiplier: position.leverage)
        let side = PerpetualOrderSide(rawValue: position.side) ?? .short
        let margin = Decimal(string: position.margin, locale: .enUSPOSIX) ?? 0
        let roe = Decimal(string: position.roe, locale: .enUSPOSIX)
        let localizedPnL = CurrencyFormatter.localizedString(
            from: pnl,
            format: .fiatMoneyPretty,
            sign: .always,
            symbol: .dollarSign
        )
        
        self.wallet = wallet
        self.position = position
        self.side = side
        switch side {
        case .long:
            self.directionWithSymbol = R.string.localizable.long_asset(position.tokenSymbol)
        case .short:
            self.directionWithSymbol = R.string.localizable.short_asset(position.tokenSymbol)
        }
        self.leverage = leverage
        self.pnl = localizedPnL
        self.pnlColor = pnl >= 0 ? .rising : .falling
        if margin != 0 {
            let roe = roe ?? (pnl / margin)
            let roeWithSign = PercentageFormatter.string(
                from: roe,
                format: .pretty,
                sign: .always,
                options: .keepOneFractionDigitForZero
            )
            let roeWithoutSign = PercentageFormatter.string(
                from: roe,
                format: .pretty,
                sign: .never,
                options: .keepOneFractionDigitForZero
            )
            self.decimalROE = roe
            self.roeWithSign = roeWithSign
            self.roeWithoutSign = roeWithoutSign
            self.pnlWithROE = localizedPnL + " (" + roeWithoutSign + ")"
            self.orderValueInFiatMoney = CurrencyFormatter.localizedString(
                from: decimalQuantity * position.decimalMarkPrice,
                format: .fiatMoneyPretty,
                sign: .never,
                symbol: .dollarSign,
            )
        } else {
            self.decimalROE = roe
            self.roeWithSign = nil
            self.roeWithoutSign = nil
            self.pnlWithROE = localizedPnL
            self.orderValueInFiatMoney = nil
        }
        self.decimalQuantity = decimalQuantity
        self.quantity = CurrencyFormatter.localizedString(
            from: decimalQuantity,
            format: .precision,
            sign: .never,
        )
        self.orderValueInToken = CurrencyFormatter.localizedString(
            from: decimalQuantity,
            format: .precision,
            sign: .never,
            symbol: .custom(position.tokenSymbol)
        )
        self.decimalEntryPrice = decimalEntryPrice
        self.entryPrice = if let decimalEntryPrice {
            decimalEntryPrice.formatted(position.priceFormatStyle)
        } else {
            position.entryPrice
        }
        self.date = if let date = DateFormatter.iso8601Full.date(from: position.createdAt) {
            DateFormatter.dateFull.string(from: date)
        } else {
            position.createdAt
        }
        
        self.state = position.state.knownCase
        self.decimalMargin = margin
        self.margin = CurrencyFormatter.localizedString(
            from: margin,
            format: .fiatMoneyPretty,
            sign: .never,
            symbol: .dollarSign
        )
        if let price = position.liquidationPrice,
           !price.isEmpty,
           let decimalPrice = Decimal(string: price, locale: .enUSPOSIX)
        {
            self.decimalLiquidationPrice = decimalPrice
            self.liquidationPrice = decimalPrice.formatted(position.priceFormatStyle)
        } else {
            self.decimalLiquidationPrice = nil
            self.liquidationPrice = nil
        }
        self.takeProfitPrice = if let price = position.takeProfitPrice, !price.isEmpty {
            Decimal(string: price, locale: .enUSPOSIX)
        } else {
            nil
        }
        self.stopLossPrice = if let price = position.stopLossPrice, !price.isEmpty {
            Decimal(string: price, locale: .enUSPOSIX)
        } else {
            nil
        }
    }
    
}
