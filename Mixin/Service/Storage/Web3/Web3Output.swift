import Foundation
import MixinFoundation
import GRDB
import MixinClient
import MixinStorage

struct Web3Output: Sendable {
    
    enum Status: String, SQLExpressible, Sendable {
        case pending
        case unspent
        case signed
    }
    
    let id: String
    let assetID: String
    let transactionHash: String
    let outputIndex: Int
    let amount: String
    let address: String
    let pubkeyHex: String
    let pubkeyType: String
    let status: UnknownableEnum<Status>
    let createdAt: String
    let updatedAt: String
    
    let decimalAmount: Decimal
    
    init(
        id: String, assetID: String, transactionHash: String,
        outputIndex: Int, amount: String, address: String,
        pubkeyHex: String, pubkeyType: String,
        status: Web3Output.Status, createdAt: String,
        updatedAt: String
    ) {
        self.id = id
        self.assetID = assetID
        self.transactionHash = transactionHash
        self.outputIndex = outputIndex
        self.amount = amount
        self.address = address
        self.pubkeyHex = pubkeyHex
        self.pubkeyType = pubkeyType
        self.status = .known(status)
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.decimalAmount = Decimal(string: amount, locale: .enUSPOSIX) ?? 0
    }
    
}

extension Web3Output: Codable, DatabaseColumnConvertible, FetchableRecord {
    
    enum CodingKeys: String, CodingKey {
        case id = "output_id"
        case assetID = "asset_id"
        case transactionHash = "transaction_hash"
        case outputIndex = "output_index"
        case amount = "amount"
        case address = "address"
        case pubkeyHex = "pubkey_hex"
        case pubkeyType = "pubkey_type"
        case status = "status"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }
    
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let amount = try container.decode(String.self, forKey: .amount)
        self.id = try container.decode(String.self, forKey: .id)
        self.assetID = try container.decode(String.self, forKey: .assetID)
        self.transactionHash = try container.decode(String.self, forKey: .transactionHash)
        self.outputIndex = try container.decode(Int.self, forKey: .outputIndex)
        self.amount = amount
        self.address = try container.decode(String.self, forKey: .address)
        self.pubkeyHex = try container.decode(String.self, forKey: .pubkeyHex)
        self.pubkeyType = try container.decode(String.self, forKey: .pubkeyType)
        self.status = try container.decode(UnknownableEnum<Status>.self, forKey: .status)
        self.createdAt = try container.decode(String.self, forKey: .createdAt)
        self.updatedAt = try container.decode(String.self, forKey: .updatedAt)
        self.decimalAmount = Decimal(string: amount, locale: .enUSPOSIX) ?? 0
    }
    
}

extension Web3Output: TableRecord, PersistableRecord {
    
    static let databaseTableName = "outputs"
    
}

extension Web3Output {
    
    static func bitcoinOutputID<Interger: FixedWidthInteger>(txid: String, vout: Interger) -> String {
        "\(txid):\(vout)".uuidDigest()
    }
    
    static func pearlOutputID<Interger: FixedWidthInteger>(txid: String, vout: Interger) -> String {
        "\(txid):\(vout)".uuidDigest()
    }
    
}

extension Web3Output: CustomDebugStringConvertible {
    
    var debugDescription: String {
        "<Web3Output id: \(id), hash: \(transactionHash), index: \(outputIndex)>"
    }
    
}
