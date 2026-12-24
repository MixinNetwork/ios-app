import Foundation
import MixinFoundation
import MixinStorage
import libsignal_protocol_c

extension SignalProtocolEngine {
    
    public static func initializeSignalIdentity(
        userDefaults: AppGroupUserDefaults,
    ) throws(SignalProtocolError) -> UInt32 {
        var rawGlobalContext: OpaquePointer?
        var status = signal_context_create(&rawGlobalContext, nil)
        guard status == SG_SUCCESS, let globalContext = rawGlobalContext else {
            throw SignalProtocolError(code: status)
        }
        defer {
            signal_context_destroy(globalContext)
        }
        var provider = SignalCryptoContext.makeCryptoProvider()
        status = signal_context_set_crypto_provider(globalContext, &provider)
        guard status == SG_SUCCESS else {
            throw SignalProtocolError(code: status)
        }
        
        var registrationID: UInt32 = 0
        status = signal_protocol_key_helper_generate_registration_id(
            &registrationID,
            0,
            globalContext,
        )
        guard status == SG_SUCCESS else {
            throw SignalProtocolError(code: status)
        }
        
        var keyPairPtr: OpaquePointer?
        status = signal_protocol_key_helper_generate_identity_key_pair(&keyPairPtr, globalContext)
        guard status == SG_SUCCESS, let keyPairPtr else {
            throw SignalProtocolError(code: status)
        }
        defer {
            ratchet_identity_key_pair_destroy(keyPairPtr)
        }
        
        var publicBufferPtr: OpaquePointer?
        status = ec_public_key_serialize(&publicBufferPtr, ratchet_identity_key_pair_get_public(keyPairPtr))
        guard status == SG_SUCCESS, let publicBufferPtr else {
            throw SignalProtocolError(code: status)
        }
        defer {
            signal_buffer_free(publicBufferPtr)
        }
        let publicKey = Data(
            bytes: signal_buffer_data(publicBufferPtr),
            count: signal_buffer_len(publicBufferPtr),
        )
        
        var privateBufferPtr: OpaquePointer?
        status = ec_private_key_serialize(&privateBufferPtr, ratchet_identity_key_pair_get_private(keyPairPtr))
        guard status == SG_SUCCESS, let privateBufferPtr else {
            throw SignalProtocolError(code: status)
        }
        defer {
            signal_buffer_bzero_free(privateBufferPtr)
        }
        let privateKey = Data(
            bytes: signal_buffer_data(privateBufferPtr),
            count: signal_buffer_len(privateBufferPtr),
        )
        
        userDefaults.signal.write(registrationID, for: .registrationID)
        userDefaults.signal.write(privateKey, for: .privateKey)
        userDefaults.signal.write(publicKey, for: .publicKey)
        return registrationID
    }
    
    public func generateRegistrationID(extendedRange: Bool) throws(SignalProtocolError) -> UInt32 {
        var registrationID: UInt32 = 0
        let status = signal_protocol_key_helper_generate_registration_id(
            &registrationID,
            extendedRange ? 1 : 0,
            context.globalContext,
        )
        guard status == SG_SUCCESS else {
            throw SignalProtocolError(code: status)
        }
        return registrationID
    }
    
    public func generateIdentityKeyPair() throws(SignalProtocolError) -> SignalIdentityKeyPair {
        try withSignalResource(
            create: { signal_protocol_key_helper_generate_identity_key_pair($0, context.globalContext) },
            destroy: ratchet_identity_key_pair_destroy,
        ) { keyPairPtr throws(SignalProtocolError) in
            let publicKey = try serializePublicKey(ratchet_identity_key_pair_get_public(keyPairPtr))
            guard let privateKeyPtr = ratchet_identity_key_pair_get_private(keyPairPtr) else {
                throw .invalidKey
            }
            let privateKey = try withSignalResource(
                create: { ec_private_key_serialize($0, privateKeyPtr) },
                destroy: signal_buffer_bzero_free,
                body: { Self.copyBuffer($0) },
            )
            return SignalIdentityKeyPair(publicKey: publicKey, privateKey: privateKey)
        }
    }
    
    public func generatePreKeys(
        start: UInt32,
        count: UInt32,
    ) throws(SignalProtocolError) -> [SignalGeneratedPreKey] {
        guard start >= 1 else {
            throw .invalidArgument
        }
        var head: OpaquePointer?
        let status = signal_protocol_key_helper_generate_pre_keys(
            &head,
            start,
            count,
            context.globalContext,
        )
        guard status == SG_SUCCESS else {
            throw SignalProtocolError(code: status)
        }
        defer {
            if let head {
                signal_protocol_key_helper_key_list_free(head)
            }
        }
        
        var result: [SignalGeneratedPreKey] = []
        var current = head
        while let node = current {
            guard let preKeyPtr = signal_protocol_key_helper_key_list_element(node) else {
                throw .unknown(SG_ERR_UNKNOWN)
            }
            let keyID = session_pre_key_get_id(preKeyPtr)
            let keyPairPtr = session_pre_key_get_key_pair(preKeyPtr)
            let publicKey = try serializePublicKey(ec_key_pair_get_public(keyPairPtr))
            let record = try withSignalResource(
                create: { session_pre_key_serialize($0, preKeyPtr) },
                destroy: signal_buffer_bzero_free,
                body: { Self.copyBuffer($0) },
            )
            result.append(
                SignalGeneratedPreKey(
                    id: keyID,
                    publicKey: publicKey,
                    record: record,
                ),
            )
            current = signal_protocol_key_helper_key_list_next(node)
        }
        return result
    }
    
    public func generateSignedPreKey(
        id: UInt32,
        identityKeyPair: SignalIdentityKeyPair,
        timestamp: UInt64,
    ) throws(SignalProtocolError) -> SignalGeneratedSignedPreKey {
        let publicKeyPtr = try decodePublicKey(identityKeyPair.publicKey)
        defer {
            signal_type_unref(publicKeyPtr)
        }
        let privateKeyPtr = try Self.withBytePointer(of: identityKeyPair.privateKey) { bytes, count throws(SignalProtocolError) in
            var keyPtr: OpaquePointer?
            let status = curve_decode_private_point(&keyPtr, bytes, count, context.globalContext)
            guard status == SG_SUCCESS, let keyPtr else {
                throw SignalProtocolError(code: status)
            }
            return keyPtr
        }
        defer {
            signal_type_unref(privateKeyPtr)
        }
        
        return try withSignalResource(
            create: { ratchet_identity_key_pair_create($0, publicKeyPtr, privateKeyPtr) },
            destroy: ratchet_identity_key_pair_destroy,
        ) { identityPtr throws(SignalProtocolError) in
            try withSignalResource(
                create: {
                    signal_protocol_key_helper_generate_signed_pre_key(
                        $0,
                        identityPtr,
                        id,
                        timestamp,
                        context.globalContext,
                    )
                },
                destroy: session_signed_pre_key_destroy,
            ) { signedPreKeyPtr throws(SignalProtocolError) in
                let keyPairPtr = session_signed_pre_key_get_key_pair(signedPreKeyPtr)
                let publicKey = try serializePublicKey(ec_key_pair_get_public(keyPairPtr))
                guard let signaturePtr = session_signed_pre_key_get_signature(signedPreKeyPtr) else {
                    throw .unknown(SG_ERR_UNKNOWN)
                }
                let signature = Data(
                    bytes: signaturePtr,
                    count: session_signed_pre_key_get_signature_len(signedPreKeyPtr),
                )
                let record = try withSignalResource(
                    create: { session_signed_pre_key_serialize($0, signedPreKeyPtr) },
                    destroy: signal_buffer_bzero_free,
                    body: { Self.copyBuffer($0) },
                )
                return SignalGeneratedSignedPreKey(
                    id: session_signed_pre_key_get_id(signedPreKeyPtr),
                    timestamp: session_signed_pre_key_get_timestamp(signedPreKeyPtr),
                    publicKey: publicKey,
                    signature: signature,
                    record: record,
                )
            }
        }
    }
    
}
