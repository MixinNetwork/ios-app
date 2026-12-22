import Foundation
import MixinClient

protocol ChangeReportingToken: Token {
    
    var decimalUSDChange: Decimal { get }
    var localizedUSDChange: String { get }
    
}

extension ChangeReportingToken {
    
    func localizeUSDChange() -> String {
        NumberFormatter.percentage.string(decimal: decimalUSDChange) ?? ""
    }
    
}
