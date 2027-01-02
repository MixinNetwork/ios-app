import Foundation
import MixinClient

extension FiatCurrency {
    
    var rate: Double {
        NSDecimalNumber(decimal: decimalRate).doubleValue
    }
    
    func localizedPrice(amount: String, priceUSD: String) -> String {
        "≈ " + CurrencyFormatter.localizedString(
            from: amount.doubleValue * priceUSD.doubleValue * rate,
            format: .fiatMoneyPrecision,
            sign: .never,
            symbol: .currencySymbol(self),
        )
    }
    
}
