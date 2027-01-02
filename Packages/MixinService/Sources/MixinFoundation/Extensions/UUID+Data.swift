import CryptoKit
import Foundation

extension UUID {
    
    public static let dataCount = 16
    
    public var data: Data {
        Data([
            uuid.0,  uuid.1,  uuid.2,  uuid.3,
            uuid.4,  uuid.5,  uuid.6,  uuid.7,
            uuid.8,  uuid.9,  uuid.10, uuid.11,
            uuid.12, uuid.13, uuid.14, uuid.15,
        ])
    }
    
    public init?(data: Data) {
        guard data.count == Self.dataCount else {
            return nil
        }
        let start = data.startIndex
        let bytes: uuid_t = (
            data[start],
            data[start.advanced(by: 1)],
            data[start.advanced(by: 2)],
            data[start.advanced(by: 3)],
            data[start.advanced(by: 4)],
            data[start.advanced(by: 5)],
            data[start.advanced(by: 6)],
            data[start.advanced(by: 7)],
            data[start.advanced(by: 8)],
            data[start.advanced(by: 9)],
            data[start.advanced(by: 10)],
            data[start.advanced(by: 11)],
            data[start.advanced(by: 12)],
            data[start.advanced(by: 13)],
            data[start.advanced(by: 14)],
            data[start.advanced(by: 15)],
        )
        self.init(uuid: bytes)
    }
    
    public static func isValidUUIDString(_ string: String) -> Bool {
        UUID(uuidString: string) != nil
    }
    
    public static func isValidLowercasedUUIDString(_ string: String) -> Bool {
        UUID(uuidString: string) != nil && string.allSatisfy { !$0.isUppercase }
    }
    
    public static func uniqueObjectID(_ input: String) -> UUID {
        var bytes = Array(Insecure.MD5.hash(data: Data(input.utf8)))
        bytes[6] &= 0x0f // clear version
        bytes[6] |= 0x30 // set to version 3
        bytes[8] &= 0x3f // clear variant
        bytes[8] |= 0x80 // set to IETF variant
        return UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3],
            bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11],
            bytes[12], bytes[13], bytes[14], bytes[15],
        ))
    }
    
    public static func uniqueObjectIDString(_ input: String) -> String {
        uniqueObjectID(input).uuidString.lowercased()
    }
    
    public static func uniqueObjectIDString(_ inputs: String...) -> String {
        uniqueObjectIDString(inputs.joined())
    }
    
    public static func uniqueObjectIDString(sorting inputs: [String]) -> String {
        uniqueObjectIDString(inputs.sorted().joined())
    }
    
}

extension String {
    
    // Match the UUID hash used to select avatar colors on Android.
    public func positiveHashCode() -> Int {
        guard let id = UUID(uuidString: self) else {
            return 0
        }
        let bytes = id.data
        var hash: UInt32 = 0
        for index in stride(from: 0, to: bytes.count, by: 4) {
            hash ^= bytes[index...].prefix(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        }
        return abs(Int(Int32(bitPattern: hash)))
    }
    
}
