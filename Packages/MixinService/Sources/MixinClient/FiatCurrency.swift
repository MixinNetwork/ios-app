import Foundation

public struct FiatCurrency: Sendable {
    
    public static let usd = FiatCurrency(code: "USD", symbol: "$", precision: 2, rate: 1)
    
    public static let all: [FiatCurrency] = [
        .usd,
        FiatCurrency(code: "CNY", symbol: "¥", precision: 2, rate: 7.3),
        FiatCurrency(code: "JPY", symbol: "¥", precision: 0, rate: 147.7),
        FiatCurrency(code: "EUR", symbol: "€", precision: 2, rate: 0.937315),
        FiatCurrency(code: "KRW", symbol: "₩", precision: 0, rate: 1325.47),
        FiatCurrency(code: "HKD", symbol: "HK$", precision: 2, rate: 7.82),
        FiatCurrency(code: "GBP", symbol: "£", precision: 2, rate: 0.807872),
        FiatCurrency(code: "AUD", symbol: "A$", precision: 2, rate: 1.56),
        FiatCurrency(code: "SGD", symbol: "S$", precision: 2, rate: 1.36),
        FiatCurrency(code: "MYR", symbol: "RM", precision: 2, rate: 4.69),
        FiatCurrency(code: "PHP", symbol: "₱", precision: 2, rate: 56.68),
        FiatCurrency(code: "AED", symbol: "AED ", precision: 2, rate: 3.67),
        FiatCurrency(code: "TWD", symbol: "NT$", precision: 2, rate: 31.96),
        FiatCurrency(code: "CAD", symbol: "C$", precision: 2, rate: 1.35),
        FiatCurrency(code: "IDR", symbol: "Rp", precision: 2, rate: 15379.57),
        FiatCurrency(code: "VND", symbol: "₫", precision: 0, rate: 24388),
        FiatCurrency(code: "TRY", symbol: "₺", precision: 2, rate: 27.02),
    ]
    
    public let code: String
    public let symbol: String
    public let precision: Int16
    public let decimalRate: Decimal
    
    public init(code: String, rates: [String: Double]) {
        guard let currency = Self.all.first(where: { $0.code == code }) else {
            self = .usd
            return
        }
        if let rate = rates[code] {
            self.init(code: code, symbol: currency.symbol, precision: currency.precision, rate: rate)
        } else {
            self = currency
        }
    }
    
    private init(code: String, symbol: String, precision: Int16, rate: Double) {
        self.code = code
        self.symbol = symbol
        self.precision = precision
        self.decimalRate = Decimal(rate)
    }
    
}
