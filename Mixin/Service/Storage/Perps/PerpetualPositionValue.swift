import Foundation
import MixinClient

struct PerpetualPositionValue: Sendable {
    
    enum State: Sendable {
        
        case gain
        case loss
        case neutral
        
        init(value: Decimal) {
            if value.isZero {
                self = .neutral
            } else if value > 0 {
                self = .gain
            } else {
                self = .loss
            }
        }
        
    }
    
    let decimalValue: Decimal
    let value: String
    let changeValue: String?
    let change: String?
    let state: State
    
    private init(
        decimalValue: Decimal,
        value: String,
        changeValue: String?,
        change: String?,
        state: State,
    ) {
        self.decimalValue = decimalValue
        self.value = value
        self.changeValue = changeValue
        self.change = change
        self.state = state
    }
    
    static func open(margin: Decimal, pnl: Decimal) -> PerpetualPositionValue {
        let value = CurrencyFormatter.localizedString(
            from: margin,
            format: .fiatMoneyPretty,
            sign: .never,
            symbol: .dollarSign
        )
        
        let changeValue = if pnl == 0 {
            "$" + zeroWith2Fractions
        } else {
            CurrencyFormatter.localizedString(
                from: pnl,
                format: .fiatMoneyPretty,
                sign: .always,
                symbol: .dollarSign
            )
        }
        
        var change = changeValue
        if margin != 0 {
            let changeInPercent = PercentageFormatter.string(
                from: pnl / margin,
                format: .pretty,
                sign: .never,
                options: .keepOneFractionDigitForZero
            )
            change += " (" + changeInPercent + ")"
        }
        
        let state = State(value: pnl)
        return PerpetualPositionValue(
            decimalValue: margin,
            value: value,
            changeValue: changeValue,
            change: change,
            state: state
        )
    }
    
    static func closed(pnl: Decimal) -> PerpetualPositionValue {
        let value = CurrencyFormatter.localizedString(
            from: pnl,
            format: .fiatMoneyPretty,
            sign: .always,
            symbol: .dollarSign
        )
        let state = State(value: pnl)
        return PerpetualPositionValue(
            decimalValue: pnl,
            value: value,
            changeValue: nil,
            change: nil,
            state: state
        )
    }
    
}
