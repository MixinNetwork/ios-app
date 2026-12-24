import Foundation
import MixinClient

protocol ValuableToken: Token {
    
    var decimalBalance: Decimal { get }
    var decimalUSDPrice: Decimal { get }
    
    var decimalUSDBalance: Decimal { get }
    var localizedBalanceWithSymbol: String { get }
    
}

extension ValuableToken {
    
    func localizeFiatMoneyPrice(currency: FiatCurrency) -> String {
        CurrencyFormatter.localizedString(
            from: decimalUSDPrice * currency.decimalRate,
            format: .fiatMoneyPrice,
            sign: .never,
            symbol: .currencySymbol(currency)
        )
    }
    
    func localizeBalanceWithSymbol() -> String {
        CurrencyFormatter.localizedString(
            from: decimalBalance,
            format: .precision,
            sign: .never,
            symbol: .custom(symbol)
        )
    }
    
    func estimateFiatMoneyBalance(currency: FiatCurrency) -> String {
        "≈ " + localizeFiatMoneyBalance(currency: currency)
    }
    
    func localizeFiatMoneyBalance(currency: FiatCurrency) -> String {
        CurrencyFormatter.localizedString(
            from: decimalUSDBalance * currency.decimalRate,
            format: .fiatMoneyPrecision,
            sign: .never,
            symbol: .currencySymbol(currency)
        )
    }
    
}
