import Foundation
import MixinStorage
import libsignal_protocol_c

extension SignalProtocolEngine {
    
    private struct CallbackThrownError: Error {
        let underlying: any Error
    }
    
    private final class DecryptionCallbackBox {
        
        let callback: (Data) throws -> Void
        var thrownError: (any Error)?
        
        init(callback: @escaping (Data) throws -> Void) {
            self.callback = callback
        }
        
    }
    
    public func decryptMessage(
        groupID: String,
        senderID: String,
        sessionID: String?,
        category: String,
        encodedData: String,
    ) throws(SignalProtocolError) -> DecryptedSignalMessage {
        do {
            return try decryptMessageInternal(
                groupID: groupID,
                senderID: senderID,
                sessionID: sessionID,
                category: category,
                encodedData: encodedData,
                decryptionCallback: nil,
            )
        } catch let error as SignalProtocolError {
            throw error
        } catch let error as StorageError {
            throw .storageFailed(error)
        } catch {
            throw .unknown(SG_ERR_UNKNOWN)
        }
    }
    
    /// Decrypts a wire-encoded Signal message and runs `decryptionCallback` synchronously
    /// inside the active `SignalStore` write transaction before the ratchet and PreKey updates commit.
    ///
    /// Throwing from `decryptionCallback` aborts and rolls back the `SignalStore` transaction and
    /// rethrows the callback's original error. Avoid acquiring locks in the callback that could
    /// invert the `SignalStore` write lock order.
    public func decryptMessage(
        groupID: String,
        senderID: String,
        sessionID: String?,
        category: String,
        encodedData: String,
        decryptionCallback: @Sendable (DecryptedSignalMessage) throws -> Void,
    ) throws -> DecryptedSignalMessage {
        do {
            return try withoutActuallyEscaping(decryptionCallback) { escapingCallback in
                try decryptMessageInternal(
                    groupID: groupID,
                    senderID: senderID,
                    sessionID: sessionID,
                    category: category,
                    encodedData: encodedData,
                    decryptionCallback: escapingCallback,
                )
            }
        } catch let callbackError as CallbackThrownError {
            throw callbackError.underlying
        } catch let error as SignalProtocolError {
            throw error
        } catch let error as StorageError {
            throw SignalProtocolError.storageFailed(error)
        } catch {
            throw SignalProtocolError.unknown(SG_ERR_UNKNOWN)
        }
    }
    
    nonisolated func withDecryptionCallback(
        _ callback: ((Data) throws -> Void)?,
        decrypt: (UnsafeMutableRawPointer?) throws -> Data,
    ) throws -> Data {
        guard let callback else {
            return try decrypt(nil)
        }
        let box = DecryptionCallbackBox(callback: callback)
        return try withExtendedLifetime(box) {
            do {
                return try decrypt(Unmanaged.passUnretained(box).toOpaque())
            } catch {
                if let thrownError = box.thrownError {
                    throw thrownError
                }
                throw error
            }
        }
    }
    
    nonisolated static let invokeDecryptionCallback: @convention(c) (
        OpaquePointer?,
        OpaquePointer?,
        UnsafeMutableRawPointer?,
    ) -> Int32 = { _, plaintextBuffer, decryptContext in
        guard let plaintextBuffer, let decryptContext else {
            return SG_ERR_INVAL
        }
        let box = Unmanaged<DecryptionCallbackBox>.fromOpaque(decryptContext).takeUnretainedValue()
        let plaintext = copyBuffer(plaintextBuffer)
        do {
            try box.callback(plaintext)
            return SG_SUCCESS
        } catch {
            box.thrownError = error
            return SG_ERR_UNKNOWN
        }
    }
    
    private nonisolated func decryptMessageInternal(
        groupID: String,
        senderID: String,
        sessionID: String?,
        category: String,
        encodedData: String,
        decryptionCallback: ((DecryptedSignalMessage) throws -> Void)?,
    ) throws -> DecryptedSignalMessage {
        let compose = try SignalMessageEnvelope(encoded: encodedData)
        guard let ciphertextType = CiphertextType(rawValue: compose.keyType) else {
            throw SignalProtocolError.invalidPayload
        }
        let deviceID = Self.convertSessionIDToDeviceID(sessionID)
        
        return try context.store.store.withTransactionSync {
            if category == Self.signalKeyCategory {
                let distributionPlaintext = try decryptSessionRaw(
                    ciphertext: CiphertextMessage(type: ciphertextType, data: compose.cipher),
                    senderID: senderID,
                    deviceID: deviceID,
                    decryptionCallback: { plaintext in
                        try self.processSenderKeyDistributionRaw(
                            plaintext,
                            groupID: groupID,
                            senderID: senderID,
                            sessionID: sessionID,
                        )
                        if let decryptionCallback {
                            do {
                                try decryptionCallback(
                                    DecryptedSignalMessage(
                                        plaintext: plaintext,
                                        resendMessageID: compose.resendMessageID,
                                    ),
                                )
                            } catch {
                                throw CallbackThrownError(underlying: error)
                            }
                        }
                    },
                )
                return DecryptedSignalMessage(
                    plaintext: distributionPlaintext,
                    resendMessageID: compose.resendMessageID,
                )
            }
            
            let sessionCallback: ((Data) throws -> Void)?
            if let decryptionCallback {
                sessionCallback = { plaintext in
                    do {
                        try decryptionCallback(
                            DecryptedSignalMessage(
                                plaintext: plaintext,
                                resendMessageID: compose.resendMessageID,
                            ),
                        )
                    } catch {
                        throw CallbackThrownError(underlying: error)
                    }
                }
            } else {
                sessionCallback = nil
            }
            
            switch ciphertextType {
            case .preKey, .signal:
                let plaintext = try decryptSessionRaw(
                    ciphertext: CiphertextMessage(type: ciphertextType, data: compose.cipher),
                    senderID: senderID,
                    deviceID: deviceID,
                    decryptionCallback: sessionCallback,
                )
                return DecryptedSignalMessage(
                    plaintext: plaintext,
                    resendMessageID: compose.resendMessageID,
                )
            case .senderKey:
                let plaintext = try decryptGroupMessageRaw(
                    groupID: groupID,
                    senderID: senderID,
                    sessionID: sessionID,
                    ciphertext: compose.cipher,
                    decryptionCallback: sessionCallback,
                )
                return DecryptedSignalMessage(
                    plaintext: plaintext,
                    resendMessageID: compose.resendMessageID,
                )
            case .distribution:
                throw SignalProtocolError.invalidArgument
            }
        }
    }
    
    private nonisolated func decryptSessionRaw(
        ciphertext: CiphertextMessage,
        senderID: String,
        deviceID: Int32,
        decryptionCallback: ((Data) throws -> Void)?,
    ) throws -> Data {
        let address = SignalAddress(name: senderID, deviceID: deviceID)
        guard senderID != SignalKeyStore.localIdentityAddress else {
            throw SignalProtocolError.invalidArgument
        }
        let trustedIdentity = ciphertext.type == .preKey ? try context.store.identityKey(for: senderID) : nil
        return try withDecryptionCallback(decryptionCallback) { decryptContext in
            try withSessionCipher(for: address) { cipherPtr throws(SignalProtocolError) in
                if decryptContext != nil {
                    session_cipher_set_decryption_callback(cipherPtr, Self.invokeDecryptionCallback)
                }
                var plaintextBuffer: OpaquePointer?
                defer {
                    if let plaintextBuffer {
                        signal_buffer_bzero_free(plaintextBuffer)
                    }
                }
                switch ciphertext.type {
                case .preKey:
                    try withDeserializedMessage(
                        ciphertext.data,
                        deserialize: pre_key_signal_message_deserialize,
                    ) { messagePtr throws(SignalProtocolError) in
                        let incomingIdentity = try serializePublicKey(pre_key_signal_message_get_identity_key(messagePtr))
                        if let trustedIdentity, incomingIdentity != trustedIdentity {
                            guard senderID != localAccountID else {
                                throw .untrustedIdentity
                            }
                            let base = pre_key_signal_message_get_base_key(messagePtr)
                            let version = pre_key_signal_message_get_message_version(messagePtr)
                            let established = try withCAddress(address) { cAddress throws(SignalProtocolError) in
                                var record: OpaquePointer?
                                try context.checkStoreCall {
                                    signal_protocol_session_load_session(context.storeContext, &record, cAddress)
                                }
                                guard let record else {
                                    throw .unknown(SG_ERR_UNKNOWN)
                                }
                                defer {
                                    signal_type_unref(record)
                                }
                                return session_record_has_session_state(record, UInt32(version), base) != 0
                            }
                            if established {
                                // The embedded Signal message authenticates against the existing
                                // ratchet. Reprocessing its PreKey wrapper would save an old identity.
                                try context.checkStoreCall {
                                    session_cipher_decrypt_signal_message(
                                        cipherPtr,
                                        pre_key_signal_message_get_signal_message(messagePtr),
                                        decryptContext,
                                        &plaintextBuffer,
                                    )
                                }
                                return
                            }
                        }
                        try context.checkStoreCall {
                            session_cipher_decrypt_pre_key_signal_message(
                                cipherPtr,
                                messagePtr,
                                decryptContext,
                                &plaintextBuffer,
                            )
                        }
                    }
                case .signal:
                    try withDeserializedMessage(
                        ciphertext.data,
                        deserialize: signal_message_deserialize,
                    ) { messagePtr throws(SignalProtocolError) in
                        try context.checkStoreCall {
                            session_cipher_decrypt_signal_message(
                                cipherPtr,
                                messagePtr,
                                decryptContext,
                                &plaintextBuffer,
                            )
                        }
                    }
                case .senderKey, .distribution:
                    throw .invalidArgument
                }
                guard let plaintextBuffer else {
                    throw .unknown(SG_ERR_UNKNOWN)
                }
                return Self.copyBuffer(plaintextBuffer)
            }
        }
    }
    
}
