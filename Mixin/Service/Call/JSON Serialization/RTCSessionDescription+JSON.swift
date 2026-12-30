import Foundation
import WebRTC
import MixinClient

extension RTCSessionDescription {
    
    private struct Payload: Codable {
        let sdp: String
        let type: String
    }
    
    private static let validTypeValues: Set<String> = {
        let types: [RTCSdpType] = [.offer, .answer, .prAnswer]
        return Set(types.map(RTCSessionDescription.string(for:)))
    }()
    
    var jsonString: String? {
        let payload = Payload(
            sdp: sdp,
            type: RTCSessionDescription.string(for: type),
        )
        guard let data = try? JSONEncoder.default.encode(payload) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }
    
    convenience init?(jsonString: String) {
        guard let data = jsonString.data(using: .utf8),
              let payload = try? JSONDecoder.default.decode(Payload.self, from: data),
              Self.validTypeValues.contains(payload.type)
        else {
            return nil
        }
        self.init(type: RTCSessionDescription.type(for: payload.type), sdp: payload.sdp)
    }
    
}
