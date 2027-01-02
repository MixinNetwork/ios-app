import Foundation
import MixinClient
import MixinFoundation

struct CurrencyFormatter {
    
    enum Format {
        case precision
        case significantDigits
        case fiatMoneyPrice
        case fiatMoneyPrecision
        case fiatMoneyPretty
    }
    
    enum SignBehavior {
        case always
        case never
        case whenNegative
        case whenNotZero
    }
    
    enum Symbol {
        case currencyCode(FiatCurrency)
        case currencySymbol(FiatCurrency)
        case dollarSign
        case custom(String)
    }
    
    private static let precisionFormatterLock = NSLock()
    private static let precisionFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = .current
        formatter.roundingMode = .down
        formatter.maximumFractionDigits = 8
        return formatter
    }()
    
    private static let significantDigitsFormatterLock = NSLock()
    private static let significantDigitsFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.roundingMode = .down
        formatter.locale = .current
        return formatter
    }()
    
    private static let fiatMoneyFormatterLock = NSLock()
    private static let fiatMoneyFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 2
        formatter.roundingMode = .down
        formatter.locale = .current
        return formatter
    }()
    
    private static let roundToIntegerBehavior = NSDecimalNumberHandler(
        roundingMode: .down,
        scale: 0,
        raiseOnExactness: false,
        raiseOnOverflow: false,
        raiseOnUnderflow: false,
        raiseOnDivideByZero: false
    )
    
    static func localizedString(
        from string: String?,
        format: Format,
        sign: SignBehavior,
    ) -> String? {
        localizedString(from: string, locale: .enUSPOSIX, format: format, sign: sign, symbol: nil)
    }
    
    static func localizedString(
        from string: String?,
        format: Format,
        sign: SignBehavior,
        symbol: Symbol?,
    ) -> String? {
        localizedString(from: string, locale: .enUSPOSIX, format: format, sign: sign, symbol: symbol)
    }
    
    static func localizedString(
        from string: String?,
        locale: Locale,
        format: Format,
        sign: SignBehavior,
    ) -> String? {
        localizedString(from: string, locale: locale, format: format, sign: sign, symbol: nil)
    }
    
    static func localizedString(
        from string: String?,
        locale: Locale,
        format: Format,
        sign: SignBehavior,
        symbol: Symbol?,
    ) -> String? {
        guard let string = string, let decimal = Decimal(string: string, locale: locale), decimal.isZero || decimal.isNormal else {
            return nil
        }
        return localizedString(from: decimal, format: format, sign: sign, symbol: symbol)
    }
    
    static func localizedString(
        from number: Double,
        format: Format,
        sign: SignBehavior,
    ) -> String {
        localizedString(from: number, format: format, sign: sign, symbol: nil)
    }
    
    static func localizedString(
        from number: Double,
        format: Format,
        sign: SignBehavior,
        symbol: Symbol?,
    ) -> String {
        let decimal = Decimal(number)
        return localizedString(from: decimal, format: format, sign: sign, symbol: symbol)
    }
    
    static func localizedString(
        from decimal: Decimal,
        format: Format,
        sign: SignBehavior,
    ) -> String {
        localizedString(from: decimal, format: format, sign: sign, symbol: nil)
    }
    
    static func localizedString(
        from decimal: Decimal,
        format: Format,
        sign: SignBehavior,
        symbol: Symbol?,
    ) -> String {
        let number = NSDecimalNumber(decimal: decimal)
        let isNumberZero = decimal.isZero
        var symbolPrefix: String = switch symbol {
        case .currencySymbol(let currency):
            currency.symbol
        case .dollarSign:
            "$"
        default:
            ""
        }
        
        var str: String
        
        switch format {
        case .precision:
            precisionFormatterLock.lock()
            precisionFormatter.setSignBehavior(sign, symbolPrefix: symbolPrefix, isNumberZero: isNumberZero)
            str = precisionFormatter.string(from: number) ?? "\(decimal)"
            precisionFormatterLock.unlock()
        case .significantDigits:
            significantDigitsFormatterLock.lock()
            significantDigitsFormatter.setSignBehavior(sign, symbolPrefix: symbolPrefix, isNumberZero: isNumberZero)
            let numberOfFractionalDigits = max(-decimal.exponent, 0)
            let integralPart = number.rounding(accordingToBehavior: roundToIntegerBehavior).doubleValue
            if integralPart == 0 {
                significantDigitsFormatter.maximumFractionDigits = 8
            } else if numberOfFractionalDigits > 0 {
                let numberOfIntegralDigits = Int(floor(log10(abs(integralPart)))) + 1
                significantDigitsFormatter.maximumFractionDigits = max(0, 8 - numberOfIntegralDigits)
            } else {
                significantDigitsFormatter.maximumFractionDigits = 0
            }
            str = significantDigitsFormatter.string(from: number) ?? "\(decimal)"
            significantDigitsFormatterLock.unlock()
        case .fiatMoneyPrice:
            if abs(decimal) < 1 {
                precisionFormatterLock.lock()
                precisionFormatter.setSignBehavior(sign, symbolPrefix: symbolPrefix, isNumberZero: isNumberZero)
                str = precisionFormatter.string(from: number) ?? "\(decimal)"
                precisionFormatterLock.unlock()
            } else {
                fiatMoneyFormatterLock.lock()
                fiatMoneyFormatter.setSignBehavior(sign, symbolPrefix: symbolPrefix, isNumberZero: isNumberZero)
                str = fiatMoneyFormatter.string(from: number) ?? "\(decimal)"
                fiatMoneyFormatterLock.unlock()
            }
        case .fiatMoneyPrecision:
            fiatMoneyFormatterLock.lock()
            fiatMoneyFormatter.setSignBehavior(sign, symbolPrefix: symbolPrefix, isNumberZero: isNumberZero)
            str = fiatMoneyFormatter.string(from: number) ?? "\(decimal)"
            fiatMoneyFormatterLock.unlock()
        case .fiatMoneyPretty:
            fiatMoneyFormatterLock.lock()
            let value: NSDecimalNumber
            if isNumberZero {
                value = 0
                fiatMoneyFormatter.minimumFractionDigits = 2
            } else if abs(decimal) < 0.01 {
                symbolPrefix.insert("<", at: symbolPrefix.startIndex)
                value = Decimal(signOf: decimal, magnitudeOf: 0.01) as NSDecimalNumber
            } else {
                value = number
            }
            fiatMoneyFormatter.setSignBehavior(sign, symbolPrefix: symbolPrefix, isNumberZero: isNumberZero)
            str = fiatMoneyFormatter.string(from: value) ?? "\(value)"
            if isNumberZero {
                fiatMoneyFormatter.minimumFractionDigits = 0
            }
            fiatMoneyFormatterLock.unlock()
        }
        
        switch symbol {
        case .currencyCode(let currency):
            str += " " + currency.code
        case .currencySymbol, .dollarSign:
            // Inserted with `setSignBehavior`
            break
        case .custom(let symbol):
            str += " " + symbol
        case nil:
            break
        }
        
        return str
    }
    
}

fileprivate extension NumberFormatter {
    
    func setSignBehavior(
        _ behavior: CurrencyFormatter.SignBehavior,
        symbolPrefix: String,
        isNumberZero: Bool
    ) {
        switch behavior {
        case .always:
            positivePrefix = plusSign
            negativePrefix = minusSign
        case .never:
            positivePrefix = ""
            negativePrefix = ""
        case .whenNegative:
            positivePrefix = ""
            negativePrefix = minusSign
        case .whenNotZero:
            if isNumberZero {
                positivePrefix = ""
                negativePrefix = ""
            } else {
                positivePrefix = plusSign
                negativePrefix = minusSign
            }
        }
        positivePrefix += symbolPrefix
        negativePrefix += symbolPrefix
    }
    
}
