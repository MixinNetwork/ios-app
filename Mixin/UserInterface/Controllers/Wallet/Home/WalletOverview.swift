import Foundation
import MixinClient

final class WalletOverview {
    
    let currency: FiatCurrency
    
    private(set) var value: String
    private(set) var btcValue: String?
    
    private let tokensValue: Decimal
    private let btcPrice: Decimal?
    
    private var perpsValue: Decimal
    private var cashValue: Decimal
    private var earnValue: Decimal
    
    init(
        currency: FiatCurrency,
        tokensValue: Decimal,
        perpsValue: Decimal,
        cashValue: Decimal,
        earnValue: Decimal,
        btcPrice: Decimal?,
    ) {
        (self.value, self.btcValue) = Self.calculateValues(
            currency: currency,
            tokensValue: tokensValue,
            perpsValue: perpsValue,
            cashValue: cashValue,
            earnValue: earnValue,
            btcPrice: btcPrice
        )
        self.currency = currency
        self.tokensValue = tokensValue
        self.btcPrice = btcPrice
        self.perpsValue = perpsValue
        self.cashValue = cashValue
        self.earnValue = earnValue
    }
    
    func update(perpsValue: Decimal) {
        self.perpsValue = perpsValue
        (self.value, self.btcValue) = Self.calculateValues(
            currency: currency,
            tokensValue: tokensValue,
            perpsValue: perpsValue,
            cashValue: cashValue,
            earnValue: earnValue,
            btcPrice: btcPrice
        )
    }
    
    func update(cashValue: Decimal) {
        self.cashValue = cashValue
        (self.value, self.btcValue) = Self.calculateValues(
            currency: currency,
            tokensValue: tokensValue,
            perpsValue: perpsValue,
            cashValue: cashValue,
            earnValue: earnValue,
            btcPrice: btcPrice
        )
    }
    
    func update(earnValue: Decimal) {
        self.earnValue = earnValue
        (self.value, self.btcValue) = Self.calculateValues(
            currency: currency,
            tokensValue: tokensValue,
            perpsValue: perpsValue,
            cashValue: cashValue,
            earnValue: earnValue,
            btcPrice: btcPrice
        )
    }
    
}

extension WalletOverview {
    
    enum Action {
        case importSecret(ImportSecretAction)
        case general
    }
    
    enum ImportSecretAction {
        case importPrivateKey
        case importMnemonics
    }
    
    enum Tray {
        case watching(description: String)
        case pendingDeposits(tokens: [MixinToken], snapshots: [SafeSnapshot])
        case pendingTransactions([Web3Transaction])
    }
    
}

extension WalletOverview {
    
    private static func calculateValues(
        currency: FiatCurrency,
        tokensValue: Decimal,
        perpsValue: Decimal,
        cashValue: Decimal,
        earnValue: Decimal,
        btcPrice: Decimal?,
    ) -> (value: String, btcValue: String?) {
        let usdValue = tokensValue + perpsValue + cashValue + earnValue
        let value = CurrencyFormatter.localizedString(
            from: usdValue * currency.decimalRate,
            format: .fiatMoneyPrecision,
            sign: .never,
        )
        let btcValue: String? = if let btcPrice {
            CurrencyFormatter.localizedString(
                from: usdValue / btcPrice,
                format: .precision,
                sign: .never,
                symbol: .custom("BTC")
            )
        } else {
            nil
        }
        return (value, btcValue)
    }
    
}
