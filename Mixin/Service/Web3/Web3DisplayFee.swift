import Foundation
import MixinClient

class Web3DisplayFee: NetworkFee {
    
    let gasless: Bool
    let token: Web3TokenItem
    let amount: Decimal
    
    init(token: Web3TokenItem, amount: Decimal, gasless: Bool) {
        self.token = token
        self.amount = amount
        self.gasless = gasless
    }
    
    func localizedFiatMoneyAmount(currency: FiatCurrency) -> String {
        let value = amount * token.decimalUSDPrice * currency.decimalRate
        let minimum: Decimal = 0.01
        let formatted = CurrencyFormatter.localizedString(
            from: max(value, minimum),
            format: .fiatMoneyPrecision,
            sign: .never,
            symbol: .currencySymbol(currency),
        )
        return value >= minimum ? formatted : "<" + formatted
    }
    
}
