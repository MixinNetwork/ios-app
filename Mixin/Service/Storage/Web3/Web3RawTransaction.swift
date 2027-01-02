import Foundation
import GRDB
import MixinFoundation
import MixinStorage

class Web3RawTransaction: Codable, @unchecked Sendable {
    
    enum State: String, Codable, Sendable {
        case notFound = "notfound"
        case pending
        case failed
        case success
    }
    
    enum CodingKeys: String, CodingKey {
        case hash = "hash"
        case chainID = "chain_id"
        case account = "account"
        case nonce = "nonce"
        case raw = "raw"
        case state = "state"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }
    
    let hash: String
    let chainID: String
    let account: String
    let nonce: String
    let raw: String
    let state: UnknownableEnum<State>
    let createdAt: String
    let updatedAt: String
    
    init(
        hash: String, chainID: String, account: String,
        nonce: String, raw: String,
        state: UnknownableEnum<Web3RawTransaction.State>,
        createdAt: String, updatedAt: String
    ) {
        self.hash = hash
        self.chainID = chainID
        self.account = account
        self.nonce = nonce
        self.raw = raw
        self.state = state
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
    
}

extension Web3RawTransaction: TableRecord, DatabaseColumnConvertible, PersistableRecord, FetchableRecord {
    
    static let databaseTableName = "raw_transactions"
    
}

extension Web3RawTransaction {
    
    static let gaslessHashPrefix = "gasless:"
    
}

extension Web3RawTransaction {
    
    private static let gaslessSponsorHashPrefix = gaslessHashPrefix + "sponsor:"
    
    var isGaslessSponsorTransaction: Bool {
        raw.hasPrefix(Self.gaslessSponsorHashPrefix)
    }
    
    static func gaslessSponsorTransaction(
        sponsorTxID: String,
        chainID: String,
        account: String,
        nonce: String,
        state: Web3RawTransaction.State,
        createdAt: String,
        updatedAt: String
    ) -> Web3RawTransaction {
        Web3RawTransaction(
            hash: sponsorTxID,
            chainID: chainID,
            account: account,
            nonce: nonce,
            raw: gaslessSponsorHashPrefix + sponsorTxID,
            state: .known(state),
            createdAt: createdAt,
            updatedAt: updatedAt,
        )
    }
    
}

extension Web3RawTransaction {
    
    private static let gaslessBroadcastHashPrefix = gaslessHashPrefix + "broadcast:"
    
    var isGaslessBroadcastTransaction: Bool {
        raw.hasPrefix(Self.gaslessBroadcastHashPrefix)
    }
    
    static func gaslessBroadcastRaw(broadcastTxHash: String) -> String {
        gaslessBroadcastHashPrefix + broadcastTxHash
    }
    
}
