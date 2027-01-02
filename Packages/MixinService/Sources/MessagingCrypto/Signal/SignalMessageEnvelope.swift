import Foundation
import MixinFoundation

struct SignalMessageEnvelope {
    
    static let resendIDLength = 36
    
    private static let headerLength = 8
    
    let keyType: UInt8
    let cipher: Data
    let resendMessageID: String?
    
    init(encoded: String) throws(SignalProtocolError) {
        guard let data = Data(base64URLEncoded: encoded), data.count >= Self.headerLength else {
            throw .invalidPayload
        }
        guard data[0] == SignalProtocolEngine.protocolVersion else {
            throw .invalidVersion
        }
        keyType = data[1]
        var payload = data.dropFirst(Self.headerLength)
        if data[2] == 1 {
            guard payload.count >= Self.resendIDLength,
                  let id = String(data: payload.prefix(Self.resendIDLength), encoding: .utf8)
            else {
                throw .invalidPayload
            }
            resendMessageID = id
            payload = payload.dropFirst(Self.resendIDLength)
        } else {
            resendMessageID = nil
        }
        guard !payload.isEmpty else {
            throw .invalidPayload
        }
        cipher = Data(payload)
    }
    
    static func encode(keyType: UInt8, cipher: Data, resendMessageID: String?) -> String {
        var data = Data(repeating: 0, count: headerLength)
        data[0] = SignalProtocolEngine.protocolVersion
        data[1] = keyType
        if let resendMessageID {
            data[2] = 1
            data.append(contentsOf: resendMessageID.utf8)
        }
        data.append(cipher)
        return data.base64RawURLEncodedString()
    }
    
}
