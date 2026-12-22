import Foundation
import MixinFoundation
import MixinTransport

struct SafeMultisigResponse: Decodable {
    
    enum CodingKeys: String, CodingKey {
        case requestID = "request_id"
        case assetID = "asset_id"
        case amount
        case sendersHash = "senders_hash"
        case sendersThreshold = "senders_threshold"
        case senders
        case receivers
        case signers
        case rawTransaction = "raw_transaction"
        case views
        case revokedBy = "revoked_by"
        case safe
    }
    
    let requestID: String
    let assetID: String
    let amount: String
    let sendersHash: String
    let sendersThreshold: Int32
    let senders: [String]
    let receivers: [Receiver]
    let signers: Set<String>
    let rawTransaction: String
    let views: [String]?
    let revokedBy: String?
    let safe: Safe?
    
}

extension SafeMultisigResponse {
    
    struct Receiver: Decodable {
        
        enum CodingKeys: String, CodingKey {
            case members
            case membersHash = "members_hash"
            case threshold
        }
        
        let members: [String]
        let membersHash: String
        let threshold: Int32
        
    }
    
    struct Safe: Decodable {
        
        enum Operation: Decodable {
            
            enum CodingKeys: CodingKey {
                case transaction
                case recovery
            }
            
            case transaction(Transaction)
            case recovery(Recovery)
            
            init(from decoder: any Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                if let transaction = try container.decodeIfPresent(Transaction.self, forKey: .transaction) {
                    self = .transaction(transaction)
                } else if let recovery = try container.decodeIfPresent(Recovery.self, forKey: .recovery) {
                    self = .recovery(recovery)
                } else {
                    throw DecodingError.valueNotFound(
                        Operation.self, 
                        DecodingError.Context(
                            codingPath: decoder.codingPath,
                            debugDescription: "Empty operation"
                        )
                    )
                }
            }
            
        }
        
        struct Recovery: Decodable {
            let address: String
            let assets: [Asset]
        }
        
        struct Asset: Decodable {
            
            enum CodingKeys: String, CodingKey {
                case name = "name"
                case symbol = "symbol"
                case iconURL = "icon_url"
                case priceUsd = "price_usd"
                case amount = "amount"
            }
            
            let name: String
            let symbol: String
            let iconURL: String
            let priceUsd: String
            let amount: String
            
        }
        
        struct Transaction: Decodable {
            
            enum CodingKeys: String, CodingKey {
                case assetID = "asset_id"
                case recipients = "recipients"
                case note = "note"
            }
            
            let assetID: String
            let recipients: [Recipient]
            let note: String
            
        }
        
        struct Recipient: Decodable, Sendable {
            
            enum CodingKeys: CodingKey {
                case address
                case amount
            }
            
            let address: String
            let amount: Decimal
            
            var label: String?
            
            init(from decoder: any Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                let address = try container.decode(String.self, forKey: .address)
                let amountString = try container.decode(String.self, forKey: .amount)
                guard let amount = Decimal(string: amountString, locale: .enUSPOSIX) else {
                    throw DecodingError.dataCorruptedError(
                        forKey: .amount,
                        in: container,
                        debugDescription: "Bad amount"
                    )
                }
                self.address = address
                self.amount = amount
            }
            
        }
        
        let id: String
        let name: String
        let address: String
        let role: UnknownableEnum<SafeRole>
        let operation: Operation
        
    }
    
}
