import Foundation
import MixinStorage
import libsignal_protocol_c

extension SignalProtocolEngine {
    
    public func containsSession(userID: String, deviceID: Int32) throws(SignalProtocolError) -> Bool {
        let record: Data
        let trustedIdentity: Data
        do {
            let address = SignalAddress(name: userID, deviceID: deviceID)
            guard let storedRecord = try context.store.loadSession(for: address),
                  let identity = try context.store.identityKey(for: userID)
            else {
                return false
            }
            record = storedRecord
            trustedIdentity = identity
        } catch {
            throw .storageFailed(error)
        }
        return try activeRemoteIdentity(in: record) == trustedIdentity
    }
    
    /// Whether the peer has a stored session, including one that needs rebuilding before sending.
    public func containsUserSession(userID: String) throws(SignalProtocolError) -> Bool {
        do {
            return try context.store.sessionExists(userID: userID)
        } catch {
            throw .storageFailed(error)
        }
    }
    
    public func processPreKeyBundle(
        _ bundle: SignalPreKeyBundle,
        for userID: String,
    ) throws(SignalProtocolError) {
        let address = SignalAddress(name: userID, deviceID: bundle.deviceID)
        try withStoreTransaction {
            context.setSendingIdentityCheck(true)
            defer {
                context.setSendingIdentityCheck(false)
            }
            do {
                try processPreKeyBundleOnce(bundle, address: address)
            } catch SignalProtocolError.untrustedIdentity where address.name != context.store.localAccountID {
                // Accept a verified remote replacement. saveIdentity archives the other devices.
                context.setSendingIdentityCheck(false)
                try processPreKeyBundleOnce(bundle, address: address)
            }
        }
    }
    
    public func encryptSessionMessage(
        plaintext: Data,
        recipientID: String,
        sessionID: String?,
        resendMessageID: String?,
    ) throws(SignalProtocolError) -> String {
        if let resendMessageID, resendMessageID.utf8.count != SignalMessageEnvelope.resendIDLength {
            throw .invalidArgument
        }
        let deviceID = Self.convertSessionIDToDeviceID(sessionID)
        let ciphertext = try encryptSessionRaw(
            plaintext: plaintext,
            recipientID: recipientID,
            deviceID: deviceID,
        )
        return SignalMessageEnvelope.encode(
            keyType: ciphertext.type.rawValue,
            cipher: ciphertext.data,
            resendMessageID: resendMessageID,
        )
    }
    
    public func deleteSessions(for userID: String) throws(SignalProtocolError) {
        try withStoreTransaction {
            _ = try context.store.deleteAllSessions(for: userID)
        }
    }
    
    nonisolated func encryptSessionRaw(
        plaintext: Data,
        recipientID: String,
        deviceID: Int32,
    ) throws(SignalProtocolError) -> CiphertextMessage {
        let address = SignalAddress(name: recipientID, deviceID: deviceID)
        return try withStoreTransaction {
            guard let record = try context.store.loadSession(for: address),
                  let remoteIdentity = try activeRemoteIdentity(in: record)
            else {
                throw SignalProtocolError.noSession
            }
            // A delayed message can promote an archived session after an identity change.
            guard try context.store.identityKey(for: recipientID) == remoteIdentity else {
                throw SignalProtocolError.untrustedIdentity
            }
            return try withSessionCipher(for: address) { cipherPtr throws(SignalProtocolError) in
                var messagePtr: OpaquePointer?
                try Self.withBytePointer(of: plaintext) { bytes, count throws(SignalProtocolError) in
                    try context.checkStoreCall {
                        session_cipher_encrypt(cipherPtr, bytes, count, &messagePtr)
                    }
                }
                guard let messagePtr else {
                    throw .unknown(SG_ERR_UNKNOWN)
                }
                defer {
                    signal_type_unref(messagePtr)
                }
                let rawType = UInt8(ciphertext_message_get_type(messagePtr))
                guard let type = CiphertextType(rawValue: rawType),
                      let serialized = ciphertext_message_get_serialized(messagePtr)
                else {
                    throw .unknown(SG_ERR_UNKNOWN)
                }
                return CiphertextMessage(type: type, data: Self.copyBuffer(serialized))
            }
        }
    }
    
    private nonisolated func activeRemoteIdentity(in record: Data) throws(SignalProtocolError) -> Data? {
        try Self.withBytePointer(of: record) { bytes, count throws(SignalProtocolError) in
            try withSignalResource(
                create: { session_record_deserialize($0, bytes, count, context.globalContext) },
                destroy: signal_type_unref,
            ) { recordPtr throws(SignalProtocolError) in
                guard let state = session_record_get_state(recordPtr),
                      session_state_has_sender_chain(state) != 0,
                      session_state_get_session_version(state) == CIPHERTEXT_CURRENT_VERSION
                else {
                    return nil
                }
                return try serializePublicKey(session_state_get_remote_identity_key(state))
            }
        }
    }
    
    private nonisolated func processPreKeyBundleOnce(
        _ bundle: SignalPreKeyBundle,
        address: SignalAddress,
    ) throws(SignalProtocolError) {
        let preKeyPtr: OpaquePointer?
        if let preKeyPublic = bundle.preKeyPublic {
            do throws(SignalProtocolError) {
                preKeyPtr = try decodePublicKey(preKeyPublic)
            } catch {
                // The one-time key is optional. Go on without an invalid one, like Android.
                guard error == .invalidKey else {
                    throw error
                }
                preKeyPtr = nil
            }
        } else {
            preKeyPtr = nil
        }
        defer {
            if let preKeyPtr {
                signal_type_unref(preKeyPtr)
            }
        }
        let signedPreKeyPtr = try decodePublicKey(bundle.signedPreKeyPublic)
        defer {
            signal_type_unref(signedPreKeyPtr)
        }
        let identityKeyPtr = try decodePublicKey(bundle.identityKeyPublic)
        defer {
            signal_type_unref(identityKeyPtr)
        }
        
        try Self.withBytePointer(of: bundle.signedPreKeySignature) { sigBytes, sigCount throws(SignalProtocolError) in
            try withSignalResource(
                create: {
                    session_pre_key_bundle_create(
                        $0,
                        bundle.registrationID,
                        bundle.deviceID,
                        bundle.preKeyID,
                        preKeyPtr,
                        bundle.signedPreKeyID,
                        signedPreKeyPtr,
                        sigBytes,
                        sigCount,
                        identityKeyPtr,
                    )
                },
                destroy: session_pre_key_bundle_destroy,
            ) { bundlePtr throws(SignalProtocolError) in
                try withCAddress(address) { cAddress throws(SignalProtocolError) in
                    try withSignalResource(
                        create: { session_builder_create($0, context.storeContext, cAddress, context.globalContext) },
                        destroy: session_builder_free,
                    ) { builderPtr throws(SignalProtocolError) in
                        try context.checkStoreCall {
                            session_builder_process_pre_key_bundle(builderPtr, bundlePtr)
                        }
                    }
                }
            }
        }
    }
    
}
