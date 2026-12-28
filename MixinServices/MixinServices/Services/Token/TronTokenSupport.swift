import Foundation
import CryptoKit
import TIP

public enum TronAddress {
    
    public static let prefix: UInt8 = 0x41
    public static let payloadLength = 21
    
    public static func isValid(_ address: String) -> Bool {
        guard decode(address) != nil else {
            return false
        }
#if !targetEnvironment(simulator)
        return BlockchainIsTronAddressValid(address)
#else
        return true
#endif
    }
    
    public static func decode(_ address: String) -> Data? {
        guard let decoded = Data(base58EncodedString: address), decoded.count == payloadLength + 4 else {
            return nil
        }
        let payload = decoded.prefix(payloadLength)
        guard payload.first == prefix else {
            return nil
        }
        let checksum = decoded.suffix(4)
        let firstHash = SHA256.hash(data: payload)
        let secondHash = SHA256.hash(data: Data(firstHash))
        guard Data(secondHash).prefix(4) == checksum else {
            return nil
        }
        return Data(payload)
    }
    
    public static func encode(payload: Data) -> String? {
        guard payload.count == payloadLength, payload.first == prefix else {
            return nil
        }
        let firstHash = SHA256.hash(data: payload)
        let secondHash = SHA256.hash(data: Data(firstHash))
        var checked = payload
        checked.append(contentsOf: Data(secondHash).prefix(4))
        return checked.base58EncodedString()
    }
    
    public static func encode(address20: Data) -> String? {
        guard address20.count == 20 else {
            return nil
        }
        var payload = Data([prefix])
        payload.append(address20)
        return encode(payload: payload)
    }
    
}

public enum TronTokenType: Equatable {
    case nativeTRX
    case trc10
    case trc20
    
    public static func resolve(
        assetID: String?,
        chainID: String?,
        assetKey: String?,
    ) -> TronTokenType? {
        guard chainID == ChainID.tron else {
            return nil
        }
        if assetID == AssetID.trx {
            return .nativeTRX
        }
        guard let assetKey, !assetKey.isEmpty else {
            return nil
        }
        if assetKey.allSatisfy({ $0.isASCII && $0 >= "0" && $0 <= "9" }) {
            return .trc10
        }
        if TronAddress.isValid(assetKey) {
            return .trc20
        }
        return nil
    }
    
}

public enum TronAmountParser {
    
    public struct ParsedAmount: Equatable {
        
        public let normalizedString: String
        public let rawBaseUnitsString: String
        
        public var isZero: Bool {
            rawBaseUnitsString == "0"
        }
        
        public func exactDecimal() -> Decimal? {
            guard let decimal = Decimal(string: normalizedString, locale: .enUSPOSIX), !decimal.isNaN else {
                return nil
            }
            let roundTrip = Self.plainDecimalString(from: decimal)
            guard roundTrip == normalizedString else {
                return nil
            }
            return decimal
        }
        
        private static func plainDecimalString(from decimal: Decimal) -> String {
            let raw = NSDecimalNumber(decimal: decimal).description(withLocale: Locale.enUSPOSIX)
            if raw.contains(".") {
                var trimmed = raw
                while trimmed.last == "0" {
                    trimmed.removeLast()
                }
                if trimmed.last == "." {
                    trimmed.removeLast()
                }
                return trimmed
            }
            return raw
        }
        
    }
    
    public static let trxPrecision = 6
    public static let maxTokenPrecision = 78
    public static let maxInt64String = "9223372036854775807"
    public static let maxUInt256String = "115792089237316195423570985008687907853269984665640564039457584007913129639935"
    
    public static func isPaymentURISupported(
        assetID: String?,
        chainID: String?,
        assetKey: String?,
        precision: Int,
    ) -> Bool {
        guard let assetID, !assetID.isEmpty, (0...maxTokenPrecision).contains(precision) else {
            return false
        }
        return switch TronTokenType.resolve(assetID: assetID, chainID: chainID, assetKey: assetKey) {
        case .nativeTRX, .trc20:
            true
        case .trc10, .none:
            false
        }
    }
    
    public static func isTRXSyntaxValid(_ amount: String) -> Bool {
        guard !amount.isEmpty else {
            return false
        }
        let parts = amount.split(separator: ".", maxSplits: 2, omittingEmptySubsequences: false)
        switch parts.count {
        case 1:
            let integer = parts[0]
            return (1...13).contains(integer.count) && integer.allSatisfy(isASCIIDigit)
        case 2:
            let integer = parts[0]
            let fraction = parts[1]
            return (1...13).contains(integer.count)
                && !fraction.isEmpty
                && integer.allSatisfy(isASCIIDigit)
                && fraction.allSatisfy(isASCIIDigit)
        default:
            return false
        }
    }
    
    public static func isTokenSyntaxValid(_ amount: String) -> Bool {
        guard !amount.isEmpty else {
            return false
        }
        let parts = amount.split(separator: ".", maxSplits: 2, omittingEmptySubsequences: false)
        switch parts.count {
        case 1:
            let integer = parts[0]
            return (1...78).contains(integer.count) && integer.allSatisfy(isASCIIDigit)
        case 2:
            let integer = parts[0]
            let fraction = parts[1]
            return (1...78).contains(integer.count)
                && (1...78).contains(fraction.count)
                && integer.allSatisfy(isASCIIDigit)
                && fraction.allSatisfy(isASCIIDigit)
        default:
            return false
        }
    }
    
    public static func parseTRX(_ amount: String, precision: Int) -> ParsedAmount? {
        guard (0...maxTokenPrecision).contains(precision), isTRXSyntaxValid(amount) else {
            return nil
        }
        return parseUnsignedDecimal(
            amount,
            precision: precision,
            maxRawUnitsString: maxInt64String,
        )
    }
    
    public static func parseToken(_ amount: String, precision: Int) -> ParsedAmount? {
        guard (0...maxTokenPrecision).contains(precision), isTokenSyntaxValid(amount) else {
            return nil
        }
        return parseUnsignedDecimal(
            amount,
            precision: precision,
            maxRawUnitsString: maxUInt256String,
        )
    }
    
    public static func plainString(from decimal: Decimal) -> String? {
        guard !decimal.isNaN, decimal >= 0 else {
            return nil
        }
        let raw = NSDecimalNumber(decimal: decimal).description(withLocale: Locale.enUSPOSIX)
        guard !raw.contains("e"), !raw.contains("E") else {
            return nil
        }
        return raw
    }
    
    public static func parsePastedDecimal(
        _ raw: String,
        tokenType: TronTokenType,
        precision: Int,
        locale: Locale,
    ) -> Decimal? {
        guard let normalized = normalizePastedAmount(raw, locale: locale) else {
            return nil
        }
        let parsed: ParsedAmount? = switch tokenType {
        case .nativeTRX:
            parseTRX(normalized, precision: precision)
        case .trc20:
            parseToken(normalized, precision: precision)
        case .trc10:
            nil
        }
        return parsed?.exactDecimal()
    }
    
    private static func normalizePastedAmount(_ raw: String, locale: Locale) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return nil
        }
        let decimalSeparator = locale.decimalSeparator ?? "."
        let groupingSeparator = locale.groupingSeparator ?? ","
        let canonical: String
        if !groupingSeparator.isEmpty,
           groupingSeparator.allSatisfy(\.isWhitespace)
        {
            canonical = trimmed
                .replacingOccurrences(of: "\u{00A0}", with: groupingSeparator)
                .replacingOccurrences(of: "\u{202F}", with: groupingSeparator)
                .replacingOccurrences(of: " ", with: groupingSeparator)
        } else {
            canonical = trimmed
        }
        
        if decimalSeparator == "." {
            let parts = canonical.components(separatedBy: ".")
            guard parts.count <= 2 else {
                return nil
            }
            let integerPart = parts[0]
            let fractionPart = parts.count == 2 ? parts[1] : nil
            let normalizedInteger: String
            if !groupingSeparator.isEmpty,
               groupingSeparator != ".",
               integerPart.contains(groupingSeparator)
            {
                guard let stripped = stripValidGrouping(integerPart, separator: groupingSeparator) else {
                    return nil
                }
                normalizedInteger = stripped
            } else {
                normalizedInteger = integerPart
            }
            if let fractionPart {
                return "\(normalizedInteger).\(fractionPart)"
            } else {
                return normalizedInteger
            }
        }
        
        if canonical.contains(decimalSeparator) {
            let parts = canonical.components(separatedBy: decimalSeparator)
            guard parts.count == 2 else {
                return nil
            }
            let integerPart = parts[0]
            let fractionPart = parts[1]
            let normalizedInteger: String
            if !groupingSeparator.isEmpty, integerPart.contains(groupingSeparator) {
                guard let stripped = stripValidGrouping(integerPart, separator: groupingSeparator) else {
                    return nil
                }
                normalizedInteger = stripped
            } else {
                normalizedInteger = integerPart
            }
            return "\(normalizedInteger).\(fractionPart)"
        }
        
        if groupingSeparator == "." {
            let parts = canonical.components(separatedBy: ".")
            switch parts.count {
            case 1:
                return canonical
            case 2:
                return canonical
            default:
                return stripValidGrouping(canonical, separator: ".")
            }
        }
        
        let parts = canonical.components(separatedBy: ".")
        guard parts.count <= 2 else {
            return nil
        }
        let integerPart = parts[0]
        let fractionPart = parts.count == 2 ? parts[1] : nil
        let normalizedInteger: String
        if !groupingSeparator.isEmpty, integerPart.contains(groupingSeparator) {
            guard let stripped = stripValidGrouping(integerPart, separator: groupingSeparator) else {
                return nil
            }
            normalizedInteger = stripped
        } else {
            normalizedInteger = integerPart
        }
        if let fractionPart {
            return "\(normalizedInteger).\(fractionPart)"
        } else {
            return normalizedInteger
        }
    }
    
    private static func stripValidGrouping(_ integer: String, separator: String) -> String? {
        let groups = integer.components(separatedBy: separator)
        guard groups.count >= 2,
              let first = groups.first,
              (1...3).contains(first.count),
              first.allSatisfy(isASCIIDigit),
              groups.dropFirst().allSatisfy({ $0.count == 3 && $0.allSatisfy(isASCIIDigit) })
        else {
            return nil
        }
        return groups.joined()
    }
    
    private static func parseUnsignedDecimal(
        _ amount: String,
        precision: Int,
        maxRawUnitsString: String,
    ) -> ParsedAmount? {
        let parts = amount.split(separator: ".", maxSplits: 2, omittingEmptySubsequences: false)
        let rawInteger = parts[0]
        let rawFraction = parts.count == 2 ? parts[1] : ""
        
        var integer = String(rawInteger.drop(while: { $0 == "0" }))
        if integer.isEmpty {
            integer = "0"
        }
        var fraction = String(rawFraction)
        while fraction.last == "0" {
            fraction.removeLast()
        }
        guard fraction.count <= precision else {
            return nil
        }
        
        let normalizedString = fraction.isEmpty ? integer : "\(integer).\(fraction)"
        let trailingZeros = String(repeating: "0", count: precision - fraction.count)
        let combined = integer + fraction + trailingZeros
        let trimmedBaseUnits = String(combined.drop(while: { $0 == "0" }))
        let rawBaseUnitsString = trimmedBaseUnits.isEmpty ? "0" : trimmedBaseUnits
        guard compareUnsignedIntegerStrings(rawBaseUnitsString, maxRawUnitsString) != .orderedDescending else {
            return nil
        }
        return ParsedAmount(
            normalizedString: normalizedString,
            rawBaseUnitsString: rawBaseUnitsString,
        )
    }
    
    private static func compareUnsignedIntegerStrings(_ lhs: String, _ rhs: String) -> ComparisonResult {
        if lhs.count != rhs.count {
            return lhs.count < rhs.count ? .orderedAscending : .orderedDescending
        }
        if lhs == rhs {
            return .orderedSame
        }
        return lhs < rhs ? .orderedAscending : .orderedDescending
    }
    
    private static func isASCIIDigit(_ character: Character) -> Bool {
        character.isASCII && character >= "0" && character <= "9"
    }
    
}
