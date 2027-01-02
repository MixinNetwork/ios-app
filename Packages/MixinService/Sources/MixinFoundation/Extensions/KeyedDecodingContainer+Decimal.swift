import Foundation

extension KeyedDecodingContainer {
    
    public func decodeStringAsDecimal(
        forKey key: Key,
    ) throws -> Decimal {
        let string = try decode(String.self, forKey: key)
        if let decimal = Decimal(string: string, locale: .enUSPOSIX) {
            return decimal
        } else {
            throw DecodingError.dataCorruptedError(
                forKey: key,
                in: self,
                debugDescription: "Invalid Decimal",
            )
        }
    }
    
}
