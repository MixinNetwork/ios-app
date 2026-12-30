import Foundation
import WebRTC
import MixinClient

fileprivate struct IceCandidatePayload: Codable {
    
    let sdp: String
    let sdpMLineIndex: Int32
    let sdpMid: String?
    
    init(candidate: RTCIceCandidate) {
        self.sdp = candidate.sdp
        self.sdpMLineIndex = candidate.sdpMLineIndex
        self.sdpMid = candidate.sdpMid
    }
    
}

extension RTCIceCandidate {
    
    var jsonString: String? {
        guard let data = try? JSONEncoder.default.encode(IceCandidatePayload(candidate: self)) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }
    
}

extension Array where Element == RTCIceCandidate {
    
    var jsonString: String? {
        let payloads = map(IceCandidatePayload.init(candidate:))
        guard let data = try? JSONEncoder.default.encode(payloads) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }
    
    init(jsonString: String) {
        guard let data = jsonString.data(using: .utf8),
              let payloads = try? JSONDecoder.default.decode([IceCandidatePayload].self, from: data)
        else {
            self = []
            return
        }
        self = payloads.map { payload in
            RTCIceCandidate(
                sdp: payload.sdp,
                sdpMLineIndex: payload.sdpMLineIndex,
                sdpMid: payload.sdpMid,
            )
        }
    }
    
}
