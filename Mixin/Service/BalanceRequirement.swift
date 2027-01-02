import Foundation
import MixinClient

final class BalanceRequirement {
    
    let token: any (ValuableToken & OnChainToken)
    let amount: Decimal
    let isSufficient: Bool
    
    private(set) lazy var localizedAmountWithSymbol = CurrencyFormatter.localizedString(
        from: amount,
        format: .precision,
        sign: .never,
        symbol: .custom(token.symbol)
    )
    
    init(token: any OnChainToken & ValuableToken, amount: Decimal) {
        self.token = token
        self.amount = amount
        self.isSufficient = token.decimalBalance >= amount
    }
    
    func localizedFiatMoneyAmountWithSymbol(currency: FiatCurrency) -> String {
        CurrencyFormatter.localizedString(
            from: amount * token.decimalUSDPrice * currency.decimalRate,
            format: .fiatMoneyPrecision,
            sign: .never,
            symbol: .currencySymbol(currency),
        )
    }
    
    func merging(with another: BalanceRequirement) -> [BalanceRequirement] {
        if token.assetID == another.token.assetID {
            [BalanceRequirement(token: token, amount: amount + another.amount)]
        } else {
            [self, another]
        }
    }
    
}
