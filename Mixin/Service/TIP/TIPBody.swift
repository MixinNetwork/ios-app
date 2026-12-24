import Foundation
import CryptoKit

struct TIPBody: Sendable {
    
    enum Error: Swift.Error {
        case stringEncoding
    }
    
    static var verify: TIPBody {
        get throws(Error) {
            try verify(timestamp: currentTimestamp)
        }
    }
    
    private static var currentTimestamp: UInt64 {
        UInt64(Date().timeIntervalSince1970) * UInt64(NSEC_PER_SEC)
    }
    
    let data: Data
    let timestamp: UInt64
    
    static func verify(timestamp: UInt64) throws(Error) -> TIPBody {
        let raw = "TIP:VERIFY:" + String(format: "%032lu", timestamp)
        if let data = raw.data(using: .utf8) {
            return TIPBody(data: data, timestamp: timestamp)
        } else {
            throw Error.stringEncoding
        }
    }
    
    static func registerSequencer(userID: String, publicKey: String) throws(Error) -> TIPBody {
        try hashData("SEQUENCER:REGISTER:", userID, publicKey)
    }
    
    
    static func addAddress(assetID: String, publicKey: String?, keyTag: String?, name: String?) throws(Error) -> TIPBody {
        try hashData("TIP:ADDRESS:ADD:", assetID, publicKey, keyTag, name)
    }
    
    static func removeAddress(addressID: String) throws(Error) -> TIPBody {
        try hashData("TIP:ADDRESS:REMOVE:", addressID)
    }
    
    static func deactivateUser(userID: String) throws(Error) -> TIPBody {
        try hashData("TIP:USER:DEACTIVATE:", userID)
    }
    
    static func deactivateUser(verificationID: String) throws(Error) -> TIPBody {
        try hashData("TIP:USER:DEACTIVATE:", verificationID)
    }
    
    static func createEmergencyContact(verificationID: String, code: String) throws(Error) -> TIPBody {
        try hashData("TIP:EMERGENCY:CONTACT:CREATE:", verificationID, code)
    }
    
    static func readEmergencyContact() throws(Error) -> TIPBody {
        try hashData("TIP:EMERGENCY:CONTACT:READ:0")
    }
    
    static func removeEmergencyContact() throws(Error) -> TIPBody {
        try hashData("TIP:EMERGENCY:CONTACT:REMOVE:0")
    }
    
    static func updatePhoneNumber(verificationID: String, code: String) throws(Error) -> TIPBody {
        try hashData("TIP:PHONE:NUMBER:UPDATE:", verificationID, code)
    }
    
    static func signMultisigRequest(id: String) throws(Error) -> TIPBody {
        try hashData("TIP:MULTISIG:REQUEST:SIGN:", id)
    }
    
    static func unlockMultisigRequest(id: String) throws(Error) -> TIPBody {
        try hashData("TIP:MULTISIG:REQUEST:UNLOCK:", id)
    }
    
    static func signCollectibleRequest(id: String) throws(Error) -> TIPBody {
        try hashData("TIP:COLLECTIBLE:REQUEST:SIGN:", id)
    }
    
    static func unlockCollectibleRequest(id: String) throws(Error) -> TIPBody {
        try hashData("TIP:COLLECTIBLE:REQUEST:UNLOCK:", id)
    }
    
    static func transfer(assetID: String, oppositeUserID: String, amount: String, traceID: String?, memo: String?) throws(Error) -> TIPBody {
        try hashData("TIP:TRANSFER:CREATE:", assetID, oppositeUserID, amount, traceID, memo)
    }
    
    static func createWithdrawal(addressID: String, amount: String, fee: String?, traceID: String, memo: String?) throws(Error) -> TIPBody {
        try hashData("TIP:WITHDRAWAL:CREATE:", addressID, amount, fee, traceID, memo)
    }
    
    static func createRawTransaction(assetID: String, opponentKey: String, opponentReceivers: [String], opponentThreshold: Int, amount: String, traceID: String?, memo: String?) throws(Error) -> TIPBody {
        try hashData("TIP:TRANSACTION:CREATE:", assetID, opponentKey, opponentReceivers.joined(), String(opponentThreshold), amount, traceID, memo)
    }
    
    static func authorizeRequest(authorizationId: String) throws(Error) -> TIPBody {
        try hashData("TIP:OAUTH:APPROVE:", authorizationId)
    }
    
    static func updateProvisioning(id: String, secret: String) throws(Error) -> TIPBody {
        try hashData("TIP:PROVISIONING:UPDATE:", id, secret)
    }
    
    static func exportPrivate(userID: String) throws(Error) -> TIPBody {
        try hashData("TIP:USER:EXPORT:PRIVATE:", userID)
    }
    
    static func logoutSession(sessionID: String) throws(Error) -> TIPBody {
        try hashData("TIP:SESSION:LOGOUT:", sessionID)
    }
    
    
    private static func hashData(_ arguments: String?...) throws(Error) -> TIPBody {
        let string = arguments.compactMap({ $0 }).joined()
        guard let data = string.data(using: .utf8) else {
            throw Error.stringEncoding
        }
        let hash = SHA256.hash(data: data)
        return TIPBody(data: Data(hash), timestamp: currentTimestamp)
    }
    
}
