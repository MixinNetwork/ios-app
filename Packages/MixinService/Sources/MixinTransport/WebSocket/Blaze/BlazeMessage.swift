import Foundation

public struct BlazeMessage: Sendable, Equatable, Codable {
    
    public enum Action: String, Sendable, Equatable, Codable {
        case createMessage = "CREATE_MESSAGE"
        case createSignalKeyMessage = "CREATE_SIGNAL_KEY_MESSAGES"
        case createCall = "CREATE_CALL"
        case acknowledgeMessageReceipt = "ACKNOWLEDGE_MESSAGE_RECEIPT"
        case acknowledgeMessageReceipts = "ACKNOWLEDGE_MESSAGE_RECEIPTS"
        case listPendingMessages = "LIST_PENDING_MESSAGES"
        case error = "ERROR"
        case countSignalKeys = "COUNT_SIGNAL_KEYS"
        case consumeSessionSignalKeys = "CONSUME_SESSION_SIGNAL_KEYS"
        case syncSignalKeys = "SYNC_SIGNAL_KEYS"
        case listKrakenPeers = "LIST_KRAKEN_PEERS"
        case createKraken = "CREATE_KRAKEN"
    }
    
    public enum Payload: Sendable, Equatable {
        case message(BlazeMessageData)
        case signalKeyCount(SignalKeyCountResponse)
        case signalKeys([ConsumeSignalKeyResponse])
        case krakenPeers([KrakenPeer])
        case unknown(JSONValue)
    }
    
    public let action: String
    public let params: BlazeMessageParam?
    public let data: Payload?
    public let error: APIResponseError?
    
    public internal(set) var id: String
    
    public var isReceiveMessageAction: Bool {
        switch Action(rawValue: action) {
        case .createMessage, .createCall, .createKraken, .acknowledgeMessageReceipt:
            true
        default:
            false
        }
    }
    
    public init(id: String, action: Action, params: BlazeMessageParam?) {
        self.id = id
        self.action = action.rawValue
        self.params = params
        self.data = nil
        self.error = nil
    }
    
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decodeIfPresent(String.self, forKey: .id) ?? ""
        self.action = try container.decodeIfPresent(String.self, forKey: .action) ?? ""
        self.params = try container.decodeIfPresent(BlazeMessageParam.self, forKey: .params)
        self.error = try container.decodeIfPresent(APIResponseError.self, forKey: .error)
        if error == nil  {
            switch Action(rawValue: action) {
            case .createMessage, .acknowledgeMessageReceipt, .createCall, .createKraken:
                self.data = try container.decodeIfPresent(BlazeMessageData.self, forKey: .data)
                    .map(Payload.message)
            case .countSignalKeys:
                self.data = try container.decodeIfPresent(SignalKeyCountResponse.self, forKey: .data)
                    .map(Payload.signalKeyCount)
            case .consumeSessionSignalKeys:
                self.data = try container.decodeIfPresent([ConsumeSignalKeyResponse].self, forKey: .data)
                    .map(Payload.signalKeys)
            case .listKrakenPeers:
                self.data = try container.decodeIfPresent(KrakenPeersResponse.self, forKey: .data)
                    .map { .krakenPeers($0.peers) }
            case nil:
                // Unrecognized pushes can still carry a message that needs to be acknowledged.
                if let message = try? container.decodeIfPresent(BlazeMessageData.self, forKey: .data) {
                    self.data = .message(message)
                } else {
                    self.data = try container.decodeIfPresent(JSONValue.self, forKey: .data).map(Payload.unknown)
                }
            default:
                self.data = nil
            }
        } else {
            self.data = nil
        }
    }
    
    public func encode(to encoder: any Encoder) throws {
        guard data == nil, error == nil else {
            throw EncodingError.invalidValue(
                self,
                .init(codingPath: encoder.codingPath, debugDescription: "Cannot encode a received Blaze payload."),
            )
        }
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(action, forKey: .action)
        try container.encodeIfPresent(params, forKey: .params)
    }
    
    private enum CodingKeys: String, CodingKey {
        case id
        case action
        case params
        case data
        case error
    }
    
    private struct KrakenPeersResponse: Decodable {
        
        let peers: [KrakenPeer]
        
        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.peers = try container.decodeIfPresent([KrakenPeer].self, forKey: .peers) ?? []
        }
        
        private enum CodingKeys: String, CodingKey {
            case peers
        }
        
    }
    
}
