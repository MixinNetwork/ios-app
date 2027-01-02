import Foundation
import MixinStorage
import libsignal_protocol_c

extension SignalProtocolEngine {
    
    public func processSenderKeyDistribution(
        _ distributionData: Data,
        groupID: String,
        senderID: String,
        sessionID: String?,
    ) throws(SignalProtocolError) {
        try withStoreTransaction {
            try processSenderKeyDistributionRaw(
                distributionData,
                groupID: groupID,
                senderID: senderID,
                sessionID: sessionID,
            )
        }
    }
    
    public func encryptSenderKey(
        groupID: String,
        recipientID: String,
        sessionID: String?,
    ) throws(SignalProtocolError) -> String {
        let deviceID = Self.convertSessionIDToDeviceID(sessionID)
        let ciphertext = try withStoreTransaction {
            let distribution = try getSenderKeyDistribution(groupID: groupID)
            return try encryptSessionRaw(
                plaintext: distribution.data,
                recipientID: recipientID,
                deviceID: deviceID,
            )
        }
        return SignalMessageEnvelope.encode(
            keyType: ciphertext.type.rawValue,
            cipher: ciphertext.data,
            resendMessageID: nil,
        )
    }
    
    public func ensureSenderKeyExists(groupID: String) throws(SignalProtocolError) {
        _ = try getSenderKeyDistribution(groupID: groupID)
    }
    
    public func encryptGroupMessage(
        groupID: String,
        plaintext: Data,
    ) throws(SignalProtocolError) -> String {
        let senderKeyName = SignalSenderKeyName(
            groupID: groupID,
            sender: SignalAddress(name: localAccountID, deviceID: Self.defaultDeviceID),
        )
        let cipherData: Data? = try withStoreTransaction {
            do {
                return try withGroupCipher(for: senderKeyName) { cipherPtr throws(SignalProtocolError) in
                    var messagePtr: OpaquePointer?
                    try Self.withBytePointer(of: plaintext) { bytes, count throws(SignalProtocolError) in
                        try context.checkStoreCall {
                            group_cipher_encrypt(cipherPtr, bytes, count, &messagePtr)
                        }
                    }
                    guard let messagePtr else {
                        throw .unknown(SG_ERR_UNKNOWN)
                    }
                    defer {
                        signal_type_unref(messagePtr)
                    }
                    guard let serialized = ciphertext_message_get_serialized(messagePtr) else {
                        throw .unknown(SG_ERR_UNKNOWN)
                    }
                    return Self.copyBuffer(serialized)
                }
            } catch SignalProtocolError.invalidKey {
                try context.store.removeSenderKey(for: senderKeyName)
                return nil
            }
        }
        guard let cipherData else {
            throw .invalidKey
        }
        return SignalMessageEnvelope.encode(
            keyType: CiphertextType.senderKey.rawValue,
            cipher: cipherData,
            resendMessageID: nil,
        )
    }
    
    public func decryptGroupMessage(
        groupID: String,
        senderID: String,
        sessionID: String?,
        ciphertext: Data,
    ) throws(SignalProtocolError) -> Data {
        try withStoreTransaction {
            try decryptGroupMessageRaw(
                groupID: groupID,
                senderID: senderID,
                sessionID: sessionID,
                ciphertext: ciphertext,
                decryptionCallback: nil,
            )
        }
    }
    
    public func getSenderKeyPublic(
        groupID: String,
        userID: String,
        sessionID: String?,
    ) throws(SignalProtocolError) -> Data? {
        let senderKeyName = SignalSenderKeyName(
            groupID: groupID,
            sender: SignalAddress(
                name: userID,
                deviceID: Self.convertSessionIDToDeviceID(sessionID),
            ),
        )
        return try withCSenderKeyName(senderKeyName) { cName throws(SignalProtocolError) in
            try withGroupSessionBuilder { builderPtr throws(SignalProtocolError) in
                var keyPtr: OpaquePointer?
                do throws(SignalProtocolError) {
                    try context.checkStoreCall {
                        get_sender_key_public(builderPtr, &keyPtr, cName)
                    }
                } catch {
                    guard error != .invalidKeyID else {
                        return nil
                    }
                    throw error
                }
                guard let keyPtr else {
                    throw .unknown(SG_ERR_UNKNOWN)
                }
                defer {
                    signal_type_unref(keyPtr)
                }
                return try serializePublicKey(keyPtr)
            }
        }
    }
    
    public func clearSenderKey(
        groupID: String,
        senderID: String,
        deviceID: Int32,
    ) throws(SignalProtocolError) {
        try withStoreTransaction {
            try context.store.removeSenderKey(
                for: SignalSenderKeyName(
                    groupID: groupID,
                    sender: SignalAddress(name: senderID, deviceID: deviceID),
                ),
            )
        }
    }
    
    nonisolated func processSenderKeyDistributionRaw(
        _ distributionData: Data,
        groupID: String,
        senderID: String,
        sessionID: String?,
    ) throws(SignalProtocolError) {
        let deviceID = Self.convertSessionIDToDeviceID(sessionID)
        let senderKeyName = SignalSenderKeyName(
            groupID: groupID,
            sender: SignalAddress(name: senderID, deviceID: deviceID),
        )
        try withCSenderKeyName(senderKeyName) { cName throws(SignalProtocolError) in
            try withDeserializedMessage(
                distributionData,
                deserialize: sender_key_distribution_message_deserialize,
            ) { messagePtr throws(SignalProtocolError) in
                // Always install the distributed state, even for a known key ID, so that a resent key
                // repairs this chain when it has diverged from the sender's.
                try withGroupSessionBuilder { builderPtr throws(SignalProtocolError) in
                    try context.checkStoreCall {
                        group_session_builder_process_session(builderPtr, cName, messagePtr)
                    }
                }
            }
        }
    }
    
    nonisolated func decryptGroupMessageRaw(
        groupID: String,
        senderID: String,
        sessionID: String?,
        ciphertext: Data,
        decryptionCallback: ((Data) throws -> Void)?,
    ) throws -> Data {
        let deviceID = Self.convertSessionIDToDeviceID(sessionID)
        let senderKeyName = SignalSenderKeyName(
            groupID: groupID,
            sender: SignalAddress(name: senderID, deviceID: deviceID),
        )
        return try withDecryptionCallback(decryptionCallback) { decryptContext in
            try withGroupCipher(for: senderKeyName) { cipherPtr throws(SignalProtocolError) in
                try withDeserializedMessage(
                    ciphertext,
                    deserialize: sender_key_message_deserialize,
                ) { messagePtr throws(SignalProtocolError) in
                    if decryptContext != nil {
                        group_cipher_set_decryption_callback(cipherPtr, Self.invokeDecryptionCallback)
                    }
                    var plaintextBuffer: OpaquePointer?
                    try context.checkStoreCall {
                        group_cipher_decrypt(
                            cipherPtr,
                            messagePtr,
                            decryptContext,
                            &plaintextBuffer,
                        )
                    }
                    guard let plaintextBuffer else {
                        throw .unknown(SG_ERR_UNKNOWN)
                    }
                    defer {
                        signal_buffer_bzero_free(plaintextBuffer)
                    }
                    return Self.copyBuffer(plaintextBuffer)
                }
            }
        }
    }
    
    private nonisolated func getSenderKeyDistribution(groupID: String) throws(SignalProtocolError) -> CiphertextMessage {
        let senderKeyName = SignalSenderKeyName(
            groupID: groupID,
            sender: SignalAddress(name: localAccountID, deviceID: Self.defaultDeviceID),
        )
        return try withStoreTransaction {
            try withCSenderKeyName(senderKeyName) { cName throws(SignalProtocolError) in
                try withGroupSessionBuilder { builderPtr throws(SignalProtocolError) in
                    var messagePtr: OpaquePointer?
                    try context.checkStoreCall {
                        group_session_builder_create_session(builderPtr, &messagePtr, cName)
                    }
                    guard let messagePtr else {
                        throw .unknown(SG_ERR_UNKNOWN)
                    }
                    defer {
                        sender_key_distribution_message_destroy(messagePtr)
                    }
                    guard let serialized = ciphertext_message_get_serialized(messagePtr) else {
                        throw .unknown(SG_ERR_UNKNOWN)
                    }
                    return CiphertextMessage(type: .distribution, data: Self.copyBuffer(serialized))
                }
            }
        }
    }
    
}
