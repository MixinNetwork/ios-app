import Foundation
import CryptoKit

// - MARK: Decode
extension Data {
    
    public init?<String: StringProtocol>(hexEncodedString: String) {
        let (numberOfBytes, remainder) = hexEncodedString.count.quotientAndRemainder(dividingBy: 2)
        guard numberOfBytes > 0, remainder == 0 else {
            return nil
        }
        self.init(capacity: numberOfBytes)
        var index = hexEncodedString.startIndex
        while index < hexEncodedString.endIndex {
            let endIndex = hexEncodedString.index(index, offsetBy: 2)
            let number = hexEncodedString[index..<endIndex]
            if let byte = UInt8(number, radix: 16) {
                append(byte)
            } else {
                return nil
            }
            index = endIndex
        }
    }
    
}

// - MARK: Encode
fileprivate let hexAlphabets = "0123456789abcdef"
fileprivate let utf8HexDigits = Array(hexAlphabets.utf8)

extension ContiguousBytes {
    
    public func hexEncodedString() -> String {
        withUnsafeBytes { bytes in
            guard !bytes.isEmpty else {
                return ""
            }
            let capacity = 2 * bytes.count
            return String(
                unsafeUninitializedCapacity: capacity
            ) { buffer in
                var destination = buffer.baseAddress!
                for byte in bytes {
                    let (high, low) = byte.quotientAndRemainder(dividingBy: 16)
                    destination[0] = utf8HexDigits[Int(high)]
                    destination[1] = utf8HexDigits[Int(low)]
                    destination += 2
                }
                return capacity
            }
        }
    }
    
}
