import Foundation
import MixinStorage
import libsignal_protocol_c

extension SignalProtocolEngine {
    
    nonisolated func withSignalResource<T>(
        create: (UnsafeMutablePointer<OpaquePointer?>) -> Int32,
        destroy: (OpaquePointer) -> Void,
        body: (OpaquePointer) throws(SignalProtocolError) -> T,
    ) throws(SignalProtocolError) -> T {
        var resource: OpaquePointer?
        let status = create(&resource)
        guard status == SG_SUCCESS, let resource else {
            throw SignalProtocolError(code: status)
        }
        defer {
            destroy(resource)
        }
        return try body(resource)
    }
    
    nonisolated static func withBytePointer<T>(
        of data: Data,
        body: (UnsafePointer<UInt8>, Int) throws(SignalProtocolError) -> T,
    ) throws(SignalProtocolError) -> T {
        if data.isEmpty {
            var emptyByte: UInt8 = 0
            return try withUnsafePointer(to: &emptyByte) { ptr throws(SignalProtocolError) in
                try body(ptr, 0)
            }
        }
        return try data.withUnsafeBytes { rawBuffer throws(SignalProtocolError) in
            guard let baseAddress = rawBuffer.bindMemory(to: UInt8.self).baseAddress else {
                throw .invalidArgument
            }
            return try body(baseAddress, data.count)
        }
    }
    
    nonisolated func withDeserializedMessage<T>(
        _ data: Data,
        deserialize: (UnsafeMutablePointer<OpaquePointer?>?, UnsafePointer<UInt8>?, Int, OpaquePointer?) -> Int32,
        body: (OpaquePointer) throws(SignalProtocolError) -> T,
    ) throws(SignalProtocolError) -> T {
        try Self.withBytePointer(of: data) { bytes, count throws(SignalProtocolError) in
            try withSignalResource(
                create: { deserialize($0, bytes, count, context.globalContext) },
                destroy: signal_type_unref,
                body: body,
            )
        }
    }
    
    nonisolated func withCAddress<T>(
        _ address: SignalAddress,
        body: (UnsafePointer<signal_protocol_address>) throws(SignalProtocolError) -> T,
    ) throws(SignalProtocolError) -> T {
        let utf8Count = address.name.utf8.count
        return try address.name.withCString { cName throws(SignalProtocolError) in
            var cAddress = signal_protocol_address(
                name: cName,
                name_len: utf8Count,
                device_id: address.deviceID,
            )
            return try withUnsafePointer(to: &cAddress) { ptr throws(SignalProtocolError) in
                try body(ptr)
            }
        }
    }
    
    nonisolated func withCSenderKeyName<T>(
        _ name: SignalSenderKeyName,
        body: (UnsafePointer<signal_protocol_sender_key_name>) throws(SignalProtocolError) -> T,
    ) throws(SignalProtocolError) -> T {
        let groupUTF8Count = name.groupID.utf8.count
        let senderUTF8Count = name.sender.name.utf8.count
        return try name.groupID.withCString { cGroup throws(SignalProtocolError) in
            try name.sender.name.withCString { cSender throws(SignalProtocolError) in
                var cName = signal_protocol_sender_key_name(
                    group_id: cGroup,
                    group_id_len: groupUTF8Count,
                    sender: signal_protocol_address(
                        name: cSender,
                        name_len: senderUTF8Count,
                        device_id: name.sender.deviceID,
                    ),
                )
                return try withUnsafePointer(to: &cName) { ptr throws(SignalProtocolError) in
                    try body(ptr)
                }
            }
        }
    }
    
    nonisolated func withSessionCipher<T>(
        for address: SignalAddress,
        body: (OpaquePointer) throws(SignalProtocolError) -> T,
    ) throws(SignalProtocolError) -> T {
        try withCAddress(address) { cAddress throws(SignalProtocolError) in
            try withSignalResource(
                create: { session_cipher_create($0, context.storeContext, cAddress, context.globalContext) },
                destroy: session_cipher_free,
                body: body,
            )
        }
    }
    
    nonisolated func withGroupCipher<T>(
        for senderKeyName: SignalSenderKeyName,
        body: (OpaquePointer) throws(SignalProtocolError) -> T,
    ) throws(SignalProtocolError) -> T {
        try withCSenderKeyName(senderKeyName) { cName throws(SignalProtocolError) in
            try withSignalResource(
                create: { group_cipher_create($0, context.storeContext, cName, context.globalContext) },
                destroy: group_cipher_free,
                body: body,
            )
        }
    }
    
    nonisolated func withGroupSessionBuilder<T>(
        _ body: (OpaquePointer) throws(SignalProtocolError) -> T,
    ) throws(SignalProtocolError) -> T {
        try withSignalResource(
            create: { group_session_builder_create($0, context.storeContext, context.globalContext) },
            destroy: group_session_builder_free,
            body: body,
        )
    }
    
    nonisolated func decodePublicKey(_ data: Data) throws(SignalProtocolError) -> OpaquePointer {
        let globalContext = context.globalContext
        return try Self.withBytePointer(of: data) { bytes, count throws(SignalProtocolError) in
            var keyPtr: OpaquePointer?
            let status = curve_decode_point(&keyPtr, bytes, count, globalContext)
            guard status == SG_SUCCESS, let keyPtr else {
                throw SignalProtocolError(code: status)
            }
            return keyPtr
        }
    }
    
    nonisolated func serializePublicKey(_ keyPtr: OpaquePointer?) throws(SignalProtocolError) -> Data {
        guard let keyPtr else {
            throw .invalidKey
        }
        return try withSignalResource(
            create: { ec_public_key_serialize($0, keyPtr) },
            destroy: signal_buffer_free,
            body: { Self.copyBuffer($0) },
        )
    }
    
    nonisolated static func copyBuffer(_ buffer: OpaquePointer) -> Data {
        guard let ptr = signal_buffer_const_data(buffer) else {
            return Data()
        }
        let length = signal_buffer_len(buffer)
        return Data(bytes: ptr, count: length)
    }
    
}
