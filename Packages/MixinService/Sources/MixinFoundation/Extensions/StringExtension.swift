import Foundation
import CommonCrypto

public extension String {
    
    var isDigitsOnly: Bool {
        range(of: "^[0-9]*$", options: .regularExpression) != nil
    }
    
    var isGenericNumber: Bool {
        NumberFormatter.usLocalizedDecimal.number(from: self) != nil
    }
    
    var isNumeric: Bool {
        NumberFormatter.decimal.number(from: self) != nil
    }
    
    var hasMinusPrefix: Bool {
        hasPrefix("-")
    }
    
    var integerValue: Int {
        Int(self) ?? 0
    }
    
    var doubleValue: Double {
        Double(self)
            ?? NumberFormatter.decimal.number(from: self)?.doubleValue
            ?? 0
    }
    
    var intValue: Int? {
        Int(self) ?? NumberFormatter.decimal.number(from: self)?.intValue
    }
    
    var int64Value: Int64? {
        Int64(self) ?? NumberFormatter.decimal.number(from: self)?.int64Value
    }
    
    var sqlEscaped: String {
        replacingOccurrences(of: "/", with: "//")
            .replacingOccurrences(of: "%", with: "/%")
            .replacingOccurrences(of: "_", with: "/_")
            .replacingOccurrences(of: "[", with: "/[")
            .replacingOccurrences(of: "]", with: "/]")
    }
    
    var sha1: String? {
        guard let data = data(using: .utf8) else {
            return nil
        }
        var digest = Data(count: Int(CC_SHA1_DIGEST_LENGTH))
        data.withUnsafeBytes { (data: UnsafeRawBufferPointer) -> Void in
            _ = digest.withUnsafeMutableUInt8Pointer { digest in
                CC_SHA1(data.baseAddress, CC_LONG(data.count), digest)
            }
        }
        return digest.hexEncodedString()
    }
    
    func uuidDigest() -> String {
        UUID.uniqueObjectIDString(self)
    }
    
    func substring(endChar: Character) -> String {
        guard let endIndex = firstIndex(of: endChar) else {
            return self
        }
        return String(self[..<endIndex])
    }
    
    func suffix(char: Character) -> String? {
        guard let suffixIndex = firstIndex(of: char) else {
            return nil
        }
        return String(suffix(from: index(suffixIndex, offsetBy: 1)))
    }
    
    func toUTCDate() -> Date {
        DateFormatter.iso8601Full.date(from: self) ?? Date()
    }
    
    subscript(i: Int) -> String {
        guard i < count else {
            return ""
        }
        let startIndex = index(self.startIndex, offsetBy: i)
        let endIndex = index(startIndex, offsetBy: i + 1)
        return String(self[startIndex ..< endIndex])
    }
    
    func trim() -> String {
        trimmingCharacters(in: .whitespacesAndNewlines)
    }
    
    func digits() -> String {
        components(separatedBy: CharacterSet.decimalDigits.inverted).joined()
    }
    
    func base64Encoded() -> String? {
        guard let data = data(using: .utf8) else {
            return nil
        }
        return data.base64EncodedString()
    }
    
    func base64Decoded() -> String? {
        guard let data = Data(base64Encoded: self) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }
    
}

public extension Optional where Wrapped == String {
    
    var isNilOrEmpty: Bool {
        switch self {
        case .some(let value):
            value.isEmpty
        case .none:
            true
        }
    }
    
    var uuidString: String? {
        guard let value = self, UUID(uuidString: value) != nil else {
            return nil
        }
        return value
    }
    
}
