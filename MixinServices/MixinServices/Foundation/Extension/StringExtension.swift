import UIKit
import CommonCrypto
import CoreText

public extension String {

    private static var hashCodeMaps = SafeDictionary<String, Int>()
    
    var isDigitsOnly: Bool {
        range(of: "^[0-9]*$", options: .regularExpression) != nil
    }
    
    var isGenericNumber: Bool {
        let number = NumberFormatter.usLocalizedDecimal.number(from: self)
        return number != nil
    }
    
    var isNumeric: Bool {
        let number = NumberFormatter.decimal.number(from: self)
        return number != nil
    }
    
    var hasMinusPrefix: Bool {
        return hasPrefix("-")
    }
    
    var integerValue: Int {
        return Int(self) ?? 0
    }
    
    var doubleValue: Double {
        return Double(self)
            ?? NumberFormatter.decimal.number(from: self)?.doubleValue
            ?? 0
    }

    var intValue: Int? {
        return Int(self) ?? NumberFormatter.decimal.number(from: self)?.intValue
    }

    var int64Value: Int64? {
        return Int64(self) ?? NumberFormatter.decimal.number(from: self)?.int64Value
    }

    var sqlEscaped: String {
        return replacingOccurrences(of: "/", with: "//")
            .replacingOccurrences(of: "%", with: "/%")
            .replacingOccurrences(of: "_", with: "/_")
            .replacingOccurrences(of: "[", with: "/[")
            .replacingOccurrences(of: "]", with: "/]")
    }
    
    var sha1: String? {
        guard let data = self.data(using: .utf8) else {
            return nil
        }
        var digest = Data(count: Int(CC_SHA1_DIGEST_LENGTH))
        data.withUnsafeBytes { (data: UnsafeRawBufferPointer) -> Void in
            digest.withUnsafeMutableUInt8Pointer { (digest) -> Void in
                CC_SHA1(data.baseAddress, CC_LONG(data.count), digest)
            }
        }
        return digest.hexEncodedString()
    }
    
    func uuidDigest() -> String {
        UUID.uniqueObjectIDString(self)
    }
    
    func md5() -> String {
        guard let messageData = data(using: .utf8) else {
            return self
        }
        var digestData = Data(count: Int(CC_MD5_DIGEST_LENGTH))

        _ = digestData.withUnsafeMutableUInt8Pointer { digestBytes in
            messageData.withUnsafeBytes({ messageBytes in
                CC_MD5(messageBytes.baseAddress, CC_LONG(messageData.count), digestBytes)
            })
        }

        return digestData.hexEncodedString()
    }
    
    func substring(endChar: Character) -> String {
        guard let endIndex = self.firstIndex(of: endChar) else {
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
        if let date = DateFormatter.iso8601Full.date(from: self) {
            return date
        } else if let date = DateFormatter.iso8601.date(from: self) {
            return date
        } else {
            return Date()
        }
    }
    
    // Parses an RFC3339 / RFC3339Nano timestamp into exact UTC epoch nanoseconds without Double precision loss.
    func rfc3339NanoEpochNanoseconds() -> Int64? {
        let bytes = Array(utf8)
        guard bytes.count >= 20 else {
            return nil
        }
        func parseDigits(from start: Int, count: Int) -> Int? {
            guard start + count <= bytes.count else {
                return nil
            }
            var value = 0
            for index in start..<(start + count) {
                let byte = bytes[index]
                guard byte >= 48 && byte <= 57 else {
                    return nil
                }
                value = value * 10 + Int(byte - 48)
            }
            return value
        }
        guard
            bytes[4] == 45, // '-'
            bytes[7] == 45, // '-'
            bytes[10] == 84 || bytes[10] == 116, // 'T' or 't'
            bytes[13] == 58, // ':'
            bytes[16] == 58, // ':'
            let year = parseDigits(from: 0, count: 4),
            let month = parseDigits(from: 5, count: 2),
            let day = parseDigits(from: 8, count: 2),
            let hour = parseDigits(from: 11, count: 2),
            let minute = parseDigits(from: 14, count: 2),
            let second = parseDigits(from: 17, count: 2),
            (1...12).contains(month),
            (0...23).contains(hour),
            (0...59).contains(minute),
            (0...59).contains(second)
        else {
            return nil
        }
        let isLeapYear = (year % 4 == 0 && year % 100 != 0) || (year % 400 == 0)
        let maxDay: Int
        switch month {
        case 2:
            maxDay = isLeapYear ? 29 : 28
        case 4, 6, 9, 11:
            maxDay = 30
        default:
            maxDay = 31
        }
        guard (1...maxDay).contains(day) else {
            return nil
        }
        
        var cursor = 19
        var nanoseconds: Int64 = 0
        if cursor < bytes.count && bytes[cursor] == 46 { // '.'
            cursor += 1
            var digits = 0
            while cursor < bytes.count {
                let byte = bytes[cursor]
                guard byte >= 48 && byte <= 57 else {
                    break
                }
                if digits < 9 {
                    nanoseconds = nanoseconds * 10 + Int64(byte - 48)
                }
                digits += 1
                cursor += 1
            }
            guard digits > 0 else {
                return nil
            }
            if digits < 9 {
                for _ in digits..<9 {
                    nanoseconds *= 10
                }
            }
        }
        
        guard cursor < bytes.count else {
            return nil
        }
        let timezoneOffsetSeconds: Int64
        let tzByte = bytes[cursor]
        if tzByte == 90 || tzByte == 122 { // 'Z' or 'z'
            guard cursor + 1 == bytes.count else {
                return nil
            }
            timezoneOffsetSeconds = 0
        } else if tzByte == 43 || tzByte == 45 { // '+' or '-'
            guard
                cursor + 6 == bytes.count,
                bytes[cursor + 3] == 58, // ':'
                let tzHour = parseDigits(from: cursor + 1, count: 2),
                let tzMinute = parseDigits(from: cursor + 4, count: 2),
                (0...23).contains(tzHour),
                (0...59).contains(tzMinute)
            else {
                return nil
            }
            let sign: Int64 = tzByte == 43 ? 1 : -1
            timezoneOffsetSeconds = sign * (Int64(tzHour) * 3600 + Int64(tzMinute) * 60)
        } else {
            return nil
        }
        
        let adjustedYear = Int64(month <= 2 ? year - 1 : year)
        let era = (adjustedYear >= 0 ? adjustedYear : adjustedYear - 399) / 400
        let yearOfEra = adjustedYear - era * 400
        let monthValue = Int64(month)
        let dayOfYear = (153 * (monthValue + (monthValue > 2 ? -3 : 9)) + 2) / 5 + Int64(day) - 1
        let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
        let daysSinceEpoch = era * 146097 + dayOfEra - 719468
        let epochSeconds = daysSinceEpoch * 86400
            + Int64(hour) * 3600
            + Int64(minute) * 60
            + Int64(second)
            - timezoneOffsetSeconds
        let (secondsInNanoseconds, mulOverflow) = epochSeconds.multipliedReportingOverflow(by: Int64(NSEC_PER_SEC))
        guard !mulOverflow else {
            return nil
        }
        let (totalNanoseconds, addOverflow) = secondsInNanoseconds.addingReportingOverflow(nanoseconds)
        guard !addOverflow else {
            return nil
        }
        return totalNanoseconds
    }
    
    func positiveHashCode() -> Int {
        if let code = String.hashCodeMaps[self] {
            return code
        }
        let code = Int(abs(hashCode()))
        String.hashCodeMaps[self] = code
        return code
    }

    func hashCode() -> Int32 {
        let components = self.split(separator: "-")
        guard components.count >= 5 else {
            return 0
        }

        var mostSigBits = Int64(components[0], radix: 16)!
        mostSigBits <<= 16

        let c1 = Int64(components[1], radix: 16)!
        mostSigBits |= c1
        mostSigBits <<= 16
        let c2 = Int64(components[2], radix: 16)!
        mostSigBits |= c2

        var leastSigBits = Int64(components[3], radix: 16)!
        leastSigBits <<= 48
        let c4 = Int64(components[4], radix: 16)!
        leastSigBits |= c4

        let hilo = mostSigBits ^ leastSigBits

        return Int32(truncatingIfNeeded: hilo>>32) ^ Int32(truncatingIfNeeded: hilo)
    }

    subscript (i: Int) -> String {
        guard i < count else {
            return ""
        }
        let startIndex = self.index(self.startIndex, offsetBy: i)
        let endIndex = self.index(startIndex, offsetBy: i + 1)
        return String(self[startIndex ..< endIndex])
    }
    
    func removeWhiteSpaces() -> String {
        let nsStr = self as NSString
        let fullRange = NSRange(location: 0, length: nsStr.length)
        return nsStr.replacingOccurrences(of: "\\s", with: "", options: .regularExpression, range: fullRange)
    }

    func trim() -> String {
        return self.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    
    func digits() -> String {
        return components(separatedBy: CharacterSet.decimalDigits.inverted).joined()
    }

    func isInteger() -> Bool {
        return self == digits()
    }

    func base64Encoded() -> String? {
        if let data = self.data(using: .utf8) {
            return data.base64EncodedString()
        }
        return nil
    }

    func base64Decoded() -> String? {
        if let data = Data(base64Encoded: self) {
            return String(data: data, encoding: .utf8)
        }
        return nil
    }
    
}

public extension Optional where Wrapped == String {
    
    var isNilOrEmpty: Bool {
        switch self {
        case .some(let value):
            return value.isEmpty
        case .none:
            return true
        }
    }

    var uuidString: String? {
        guard let value = self, UUID(uuidString: value) != nil else {
            return nil
        }
        return value
    }
}

extension Substring {

    func dropFirstAndLast() -> String {
        let text = String(self)
        let start = text.index(text.startIndex, offsetBy: 1)
        let end = text.index(text.endIndex, offsetBy: -1)
        return String(text[start..<end])
    }

}
