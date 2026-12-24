import Foundation
import MixinStorage
import libsignal_protocol_c

extension SignalCryptoContext {
    
    static func registerStores(
        in storeContext: OpaquePointer,
        userData: UnsafeMutableRawPointer,
    ) throws(SignalProtocolError) {
        var sessionStore = signal_protocol_session_store(
            load_session_func: loadSessionCallback,
            get_sub_device_sessions_func: getSubDeviceSessionsCallback,
            store_session_func: storeSessionCallback,
            contains_session_func: containsSessionCallback,
            delete_session_func: deleteSessionCallback,
            delete_all_sessions_func: deleteAllSessionsCallback,
            destroy_func: nil,
            user_data: userData,
        )
        var preKeyStore = signal_protocol_pre_key_store(
            load_pre_key: loadPreKeyCallback,
            store_pre_key: storePreKeyCallback,
            contains_pre_key: containsPreKeyCallback,
            remove_pre_key: removePreKeyCallback,
            destroy_func: nil,
            user_data: userData,
        )
        var signedPreKeyStore = signal_protocol_signed_pre_key_store(
            load_signed_pre_key: loadSignedPreKeyCallback,
            store_signed_pre_key: storeSignedPreKeyCallback,
            contains_signed_pre_key: containsSignedPreKeyCallback,
            remove_signed_pre_key: removeSignedPreKeyCallback,
            destroy_func: nil,
            user_data: userData,
        )
        var identityStore = signal_protocol_identity_key_store(
            get_identity_key_pair: getIdentityKeyPairCallback,
            get_local_registration_id: getLocalRegistrationIDCallback,
            save_identity: saveIdentityCallback,
            is_trusted_identity: isTrustedIdentityCallback,
            destroy_func: nil,
            user_data: userData,
        )
        var senderKeyStore = signal_protocol_sender_key_store(
            store_sender_key: storeSenderKeyCallback,
            load_sender_key: loadSenderKeyCallback,
            destroy_func: nil,
            user_data: userData,
        )
        
        let results = [
            signal_protocol_store_context_set_session_store(storeContext, &sessionStore),
            signal_protocol_store_context_set_pre_key_store(storeContext, &preKeyStore),
            signal_protocol_store_context_set_signed_pre_key_store(storeContext, &signedPreKeyStore),
            signal_protocol_store_context_set_identity_key_store(storeContext, &identityStore),
            signal_protocol_store_context_set_sender_key_store(storeContext, &senderKeyStore),
        ]
        if let failedCode = results.first(where: { $0 != SG_SUCCESS }) {
            throw SignalProtocolError(code: failedCode)
        }
    }
    
    // MARK: - Store Bridge Helpers
    
    private static func makeAddress(from raw: UnsafePointer<signal_protocol_address>?) -> SignalAddress? {
        guard let raw, let namePtr = raw.pointee.name else {
            return nil
        }
        let nameData = Data(bytes: namePtr, count: raw.pointee.name_len)
        guard let name = String(data: nameData, encoding: .utf8) else {
            return nil
        }
        return SignalAddress(name: name, deviceID: raw.pointee.device_id)
    }
    
    private static func makeSenderKeyName(
        from raw: UnsafePointer<signal_protocol_sender_key_name>?,
    ) -> SignalSenderKeyName? {
        guard let raw, let groupPtr = raw.pointee.group_id else {
            return nil
        }
        let groupData = Data(bytes: groupPtr, count: raw.pointee.group_id_len)
        guard let groupID = String(data: groupData, encoding: .utf8) else {
            return nil
        }
        var sender = raw.pointee.sender
        guard let address = withUnsafePointer(to: &sender, { makeAddress(from: $0) }) else {
            return nil
        }
        return SignalSenderKeyName(groupID: groupID, sender: address)
    }
    
    private static func makeSignalBuffer(from data: Data) -> OpaquePointer? {
        if data.isEmpty {
            return signal_buffer_alloc(0)
        }
        return data.withUnsafeBytes { rawBuffer in
            let bytes = rawBuffer.bindMemory(to: UInt8.self).baseAddress
            return signal_buffer_create(bytes, data.count)
        }
    }
    
    private static func bridge(from userData: UnsafeMutableRawPointer?) -> CallbackBridge? {
        guard let userData else {
            return nil
        }
        return Unmanaged<CallbackBridge>.fromOpaque(userData).takeUnretainedValue()
    }
    
    private static func recordStorageError(_ error: any Error, in bridge: CallbackBridge) -> Int32 {
        bridge.lastStorageError = (error as? StorageError) ?? .queryFailed(error.localizedDescription)
        return SG_ERR_UNKNOWN
    }
    
    // MARK: - Session Store Callbacks
    
    private static let loadSessionCallback: @convention(c) (
        UnsafeMutablePointer<OpaquePointer?>?,
        UnsafeMutablePointer<OpaquePointer?>?,
        UnsafePointer<signal_protocol_address>?,
        UnsafeMutableRawPointer?,
    ) -> Int32 = { recordOut, _, addressPtr, userData in
        guard let recordOut,
              let address = makeAddress(from: addressPtr),
              let bridge = bridge(from: userData)
        else {
            return SG_ERR_INVAL
        }
        do {
            guard let data = try bridge.store.loadSession(for: address) else {
                return 0
            }
            guard let buffer = makeSignalBuffer(from: data) else {
                return SG_ERR_NOMEM
            }
            recordOut.pointee = buffer
            return 1
        } catch {
            return recordStorageError(error, in: bridge)
        }
    }
    
    private static let getSubDeviceSessionsCallback: @convention(c) (
        UnsafeMutablePointer<OpaquePointer?>?,
        UnsafePointer<CChar>?,
        Int,
        UnsafeMutableRawPointer?,
    ) -> Int32 = { sessionsOut, namePtr, nameLength, userData in
        guard let sessionsOut, let namePtr, let bridge = bridge(from: userData) else {
            return SG_ERR_INVAL
        }
        let nameData = Data(bytes: namePtr, count: nameLength)
        guard let name = String(data: nameData, encoding: .utf8) else {
            return SG_ERR_INVAL
        }
        let devices: [Int32]
        do {
            devices = try bridge.store.subDeviceSessions(for: name)
        } catch {
            return recordStorageError(error, in: bridge)
        }
        guard let list = signal_int_list_alloc() else {
            return SG_ERR_NOMEM
        }
        for device in devices {
            if signal_int_list_push_back(list, device) != SG_SUCCESS {
                signal_int_list_free(list)
                return SG_ERR_NOMEM
            }
        }
        sessionsOut.pointee = list
        return Int32(devices.count)
    }
    
    private static let storeSessionCallback: @convention(c) (
        UnsafePointer<signal_protocol_address>?,
        UnsafeMutablePointer<UInt8>?,
        Int,
        UnsafeMutablePointer<UInt8>?,
        Int,
        UnsafeMutableRawPointer?,
    ) -> Int32 = { addressPtr, recordPtr, recordLength, _, _, userData in
        guard let address = makeAddress(from: addressPtr),
              let recordPtr,
              let bridge = bridge(from: userData)
        else {
            return SG_ERR_INVAL
        }
        let record = Data(bytes: recordPtr, count: recordLength)
        do {
            try bridge.store.storeSession(record, for: address)
            return SG_SUCCESS
        } catch {
            return recordStorageError(error, in: bridge)
        }
    }
    
    private static let containsSessionCallback: @convention(c) (
        UnsafePointer<signal_protocol_address>?,
        UnsafeMutableRawPointer?,
    ) -> Int32 = { addressPtr, userData in
        guard let address = makeAddress(from: addressPtr),
              let bridge = bridge(from: userData)
        else {
            return SG_ERR_INVAL
        }
        do {
            return try bridge.store.sessionExists(address: address) ? 1 : 0
        } catch {
            return recordStorageError(error, in: bridge)
        }
    }
    
    private static let deleteSessionCallback: @convention(c) (
        UnsafePointer<signal_protocol_address>?,
        UnsafeMutableRawPointer?,
    ) -> Int32 = { addressPtr, userData in
        guard let address = makeAddress(from: addressPtr),
              let bridge = bridge(from: userData)
        else {
            return SG_ERR_INVAL
        }
        do {
            return try bridge.store.deleteSession(for: address) ? 1 : 0
        } catch {
            return recordStorageError(error, in: bridge)
        }
    }
    
    private static let deleteAllSessionsCallback: @convention(c) (
        UnsafePointer<CChar>?,
        Int,
        UnsafeMutableRawPointer?,
    ) -> Int32 = { namePtr, nameLength, userData in
        guard let namePtr, let bridge = bridge(from: userData) else {
            return SG_ERR_INVAL
        }
        let nameData = Data(bytes: namePtr, count: nameLength)
        guard let name = String(data: nameData, encoding: .utf8) else {
            return SG_ERR_INVAL
        }
        do {
            return Int32(try bridge.store.deleteAllSessions(for: name))
        } catch {
            return recordStorageError(error, in: bridge)
        }
    }
    
    // MARK: - PreKey Store Callbacks
    
    private static let loadPreKeyCallback: @convention(c) (
        UnsafeMutablePointer<OpaquePointer?>?,
        UInt32,
        UnsafeMutableRawPointer?,
    ) -> Int32 = { recordOut, preKeyID, userData in
        guard let recordOut, let bridge = bridge(from: userData) else {
            return SG_ERR_INVAL
        }
        do {
            guard let data = try bridge.store.loadPreKey(id: preKeyID) else {
                return SG_ERR_INVALID_KEY_ID
            }
            guard let buffer = makeSignalBuffer(from: data) else {
                return SG_ERR_NOMEM
            }
            recordOut.pointee = buffer
            return SG_SUCCESS
        } catch {
            return recordStorageError(error, in: bridge)
        }
    }
    
    private static let storePreKeyCallback: @convention(c) (
        UInt32,
        UnsafeMutablePointer<UInt8>?,
        Int,
        UnsafeMutableRawPointer?,
    ) -> Int32 = { preKeyID, recordPtr, recordLength, userData in
        guard let recordPtr, let bridge = bridge(from: userData) else {
            return SG_ERR_INVAL
        }
        let record = Data(bytes: recordPtr, count: recordLength)
        do {
            try bridge.store.storePreKey(record, id: preKeyID)
            return SG_SUCCESS
        } catch {
            return recordStorageError(error, in: bridge)
        }
    }
    
    private static let containsPreKeyCallback: @convention(c) (
        UInt32,
        UnsafeMutableRawPointer?,
    ) -> Int32 = { preKeyID, userData in
        guard let bridge = bridge(from: userData) else {
            return SG_ERR_INVAL
        }
        do {
            return try bridge.store.preKeyExists(id: preKeyID) ? 1 : 0
        } catch {
            return recordStorageError(error, in: bridge)
        }
    }
    
    private static let removePreKeyCallback: @convention(c) (
        UInt32,
        UnsafeMutableRawPointer?,
    ) -> Int32 = { preKeyID, userData in
        guard let bridge = bridge(from: userData) else {
            return SG_ERR_INVAL
        }
        do {
            try bridge.store.removePreKey(id: preKeyID)
            return SG_SUCCESS
        } catch {
            return recordStorageError(error, in: bridge)
        }
    }
    
    // MARK: - Signed PreKey Store Callbacks
    
    private static let loadSignedPreKeyCallback: @convention(c) (
        UnsafeMutablePointer<OpaquePointer?>?,
        UInt32,
        UnsafeMutableRawPointer?,
    ) -> Int32 = { recordOut, signedPreKeyID, userData in
        guard let recordOut, let bridge = bridge(from: userData) else {
            return SG_ERR_INVAL
        }
        do {
            guard let data = try bridge.store.loadSignedPreKey(id: signedPreKeyID) else {
                return SG_ERR_INVALID_KEY_ID
            }
            guard let buffer = makeSignalBuffer(from: data) else {
                return SG_ERR_NOMEM
            }
            recordOut.pointee = buffer
            return SG_SUCCESS
        } catch {
            return recordStorageError(error, in: bridge)
        }
    }
    
    private static let storeSignedPreKeyCallback: @convention(c) (
        UInt32,
        UnsafeMutablePointer<UInt8>?,
        Int,
        UnsafeMutableRawPointer?,
    ) -> Int32 = { signedPreKeyID, recordPtr, recordLength, userData in
        guard let recordPtr, let bridge = bridge(from: userData) else {
            return SG_ERR_INVAL
        }
        let record = Data(bytes: recordPtr, count: recordLength)
        do {
            try bridge.store.storeSignedPreKey(record, id: signedPreKeyID)
            return SG_SUCCESS
        } catch {
            return recordStorageError(error, in: bridge)
        }
    }
    
    private static let containsSignedPreKeyCallback: @convention(c) (
        UInt32,
        UnsafeMutableRawPointer?,
    ) -> Int32 = { signedPreKeyID, userData in
        guard let bridge = bridge(from: userData) else {
            return SG_ERR_INVAL
        }
        do {
            return try bridge.store.signedPreKeyExists(id: signedPreKeyID) ? 1 : 0
        } catch {
            return recordStorageError(error, in: bridge)
        }
    }
    
    private static let removeSignedPreKeyCallback: @convention(c) (
        UInt32,
        UnsafeMutableRawPointer?,
    ) -> Int32 = { signedPreKeyID, userData in
        guard let bridge = bridge(from: userData) else {
            return SG_ERR_INVAL
        }
        do {
            try bridge.store.removeSignedPreKey(id: signedPreKeyID)
            return SG_SUCCESS
        } catch {
            return recordStorageError(error, in: bridge)
        }
    }
    
    // MARK: - Identity Key Store Callbacks
    
    private static let getIdentityKeyPairCallback: @convention(c) (
        UnsafeMutablePointer<OpaquePointer?>?,
        UnsafeMutablePointer<OpaquePointer?>?,
        UnsafeMutableRawPointer?,
    ) -> Int32 = { publicOut, privateOut, userData in
        guard let publicOut, let privateOut, let bridge = bridge(from: userData) else {
            return SG_ERR_INVAL
        }
        let pair: SignalIdentityKeyPair
        do {
            guard let loaded = try bridge.store.localIdentityKeyPair() else {
                return SignalProtocolError.missingLocalIdentityCode
            }
            pair = loaded
        } catch {
            return recordStorageError(error, in: bridge)
        }
        guard let publicBuffer = makeSignalBuffer(from: pair.publicKey) else {
            return SG_ERR_NOMEM
        }
        guard let privateBuffer = makeSignalBuffer(from: pair.privateKey) else {
            signal_buffer_free(publicBuffer)
            return SG_ERR_NOMEM
        }
        publicOut.pointee = publicBuffer
        privateOut.pointee = privateBuffer
        return SG_SUCCESS
    }
    
    private static let getLocalRegistrationIDCallback: @convention(c) (
        UnsafeMutableRawPointer?,
        UnsafeMutablePointer<UInt32>?,
    ) -> Int32 = { userData, registrationIDOut in
        guard let registrationIDOut, let bridge = bridge(from: userData) else {
            return SG_ERR_INVAL
        }
        do {
            guard let registrationID = try bridge.store.localRegistrationID() else {
                return SignalProtocolError.missingLocalIdentityCode
            }
            registrationIDOut.pointee = registrationID
            return SG_SUCCESS
        } catch {
            return recordStorageError(error, in: bridge)
        }
    }
    
    private static let saveIdentityCallback: @convention(c) (
        UnsafePointer<signal_protocol_address>?,
        UnsafeMutablePointer<UInt8>?,
        Int,
        UnsafeMutableRawPointer?,
    ) -> Int32 = { addressPtr, keyPtr, keyLength, userData in
        guard let address = makeAddress(from: addressPtr),
              let bridge = bridge(from: userData)
        else {
            return SG_ERR_INVAL
        }
        do {
            guard let keyPtr, keyLength > 0 else {
                try bridge.store.deleteIdentity(for: address.name)
                return SG_SUCCESS
            }
            let keyData = Data(bytes: keyPtr, count: keyLength)
            let didReplaceExisting = try bridge.store.saveIdentity(keyData, for: address)
            if didReplaceExisting {
                let sessions = try bridge.store.allSessions(for: address.name)
                for session in sessions where session.deviceID != address.deviceID {
                    var recordPtr: OpaquePointer?
                    let deserializeStatus = session.record.withUnsafeBytes { rawBuffer in
                        let bytes = rawBuffer.bindMemory(to: UInt8.self).baseAddress
                        return session_record_deserialize(
                            &recordPtr,
                            bytes,
                            session.record.count,
                            bridge.globalContext,
                        )
                    }
                    guard deserializeStatus == SG_SUCCESS, let recordPtr else {
                        throw StorageError.queryFailed(
                            "Failed to deserialize sibling session (\(deserializeStatus))",
                        )
                    }
                    defer {
                        signal_type_unref(recordPtr)
                    }
                    let archiveStatus = session_record_archive_current_state(recordPtr)
                    guard archiveStatus == SG_SUCCESS else {
                        throw StorageError.queryFailed(
                            "Failed to archive sibling session (\(archiveStatus))",
                        )
                    }
                    var bufferPtr: OpaquePointer?
                    let serializeStatus = session_record_serialize(&bufferPtr, recordPtr)
                    guard serializeStatus == SG_SUCCESS, let bufferPtr else {
                        throw StorageError.queryFailed(
                            "Failed to serialize sibling session (\(serializeStatus))",
                        )
                    }
                    defer {
                        signal_buffer_free(bufferPtr)
                    }
                    guard let dataPtr = signal_buffer_const_data(bufferPtr) else {
                        throw StorageError.queryFailed("Missing serialized sibling session")
                    }
                    let archivedData = Data(bytes: dataPtr, count: signal_buffer_len(bufferPtr))
                    try bridge.store.storeSession(
                        archivedData,
                        for: SignalAddress(name: address.name, deviceID: session.deviceID),
                    )
                }
            }
            return SG_SUCCESS
        } catch {
            return recordStorageError(error, in: bridge)
        }
    }
    
    private static let isTrustedIdentityCallback: @convention(c) (
        UnsafePointer<signal_protocol_address>?,
        UnsafeMutablePointer<UInt8>?,
        Int,
        UnsafeMutableRawPointer?,
    ) -> Int32 = { addressPtr, keyPtr, keyLength, userData in
        guard let address = makeAddress(from: addressPtr),
              let keyPtr,
              let bridge = bridge(from: userData)
        else {
            return SG_ERR_INVAL
        }
        let keyData = Data(bytes: keyPtr, count: keyLength)
        do {
            return try bridge.store.isTrustedIdentity(
                keyData,
                for: address,
                isSending: bridge.isSendingIdentityCheck,
            ) ? 1 : 0
        } catch {
            return recordStorageError(error, in: bridge)
        }
    }
    
    // MARK: - Sender Key Store Callbacks
    
    private static let storeSenderKeyCallback: @convention(c) (
        UnsafePointer<signal_protocol_sender_key_name>?,
        UnsafeMutablePointer<UInt8>?,
        Int,
        UnsafeMutablePointer<UInt8>?,
        Int,
        UnsafeMutableRawPointer?,
    ) -> Int32 = { namePtr, recordPtr, recordLength, _, _, userData in
        guard let senderKeyName = makeSenderKeyName(from: namePtr),
              let recordPtr,
              let bridge = bridge(from: userData)
        else {
            return SG_ERR_INVAL
        }
        let record = Data(bytes: recordPtr, count: recordLength)
        do {
            try bridge.store.storeSenderKey(record, for: senderKeyName)
            return SG_SUCCESS
        } catch {
            return recordStorageError(error, in: bridge)
        }
    }
    
    private static let loadSenderKeyCallback: @convention(c) (
        UnsafeMutablePointer<OpaquePointer?>?,
        UnsafeMutablePointer<OpaquePointer?>?,
        UnsafePointer<signal_protocol_sender_key_name>?,
        UnsafeMutableRawPointer?,
    ) -> Int32 = { recordOut, _, namePtr, userData in
        guard let recordOut,
              let senderKeyName = makeSenderKeyName(from: namePtr),
              let bridge = bridge(from: userData)
        else {
            return SG_ERR_INVAL
        }
        do {
            guard let data = try bridge.store.loadSenderKey(for: senderKeyName) else {
                return 0
            }
            guard let buffer = makeSignalBuffer(from: data) else {
                return SG_ERR_NOMEM
            }
            recordOut.pointee = buffer
            return 1
        } catch {
            return recordStorageError(error, in: bridge)
        }
    }
    
}
