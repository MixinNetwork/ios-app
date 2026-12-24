import CommonCrypto
import Foundation
import Security
import libsignal_protocol_c

extension SignalCryptoContext {
    
    static func makeCryptoProvider() -> signal_crypto_provider {
        signal_crypto_provider(
            random_func: randomCallback,
            hmac_sha256_init_func: hmacSHA256InitCallback,
            hmac_sha256_update_func: hmacSHA256UpdateCallback,
            hmac_sha256_final_func: hmacSHA256FinalCallback,
            hmac_sha256_cleanup_func: hmacSHA256CleanupCallback,
            sha512_digest_init_func: sha512InitCallback,
            sha512_digest_update_func: sha512UpdateCallback,
            sha512_digest_final_func: sha512FinalCallback,
            sha512_digest_cleanup_func: sha512CleanupCallback,
            encrypt_func: encryptCallback,
            decrypt_func: decryptCallback,
            user_data: nil,
        )
    }
    
    // MARK: - Random
    
    private static let randomCallback: @convention(c) (
        UnsafeMutablePointer<UInt8>?,
        Int,
        UnsafeMutableRawPointer?,
    ) -> Int32 = { data, length, _ in
        guard let data, length >= 0 else {
            return SG_ERR_INVAL
        }
        if length == 0 {
            return SG_SUCCESS
        }
        let status = SecRandomCopyBytes(kSecRandomDefault, length, data)
        return status == errSecSuccess ? SG_SUCCESS : SG_ERR_UNKNOWN
    }
    
    // MARK: - HMAC-SHA256
    
    private static let hmacSHA256InitCallback: @convention(c) (
        UnsafeMutablePointer<UnsafeMutableRawPointer?>?,
        UnsafePointer<UInt8>?,
        Int,
        UnsafeMutableRawPointer?,
    ) -> Int32 = { contextOut, key, keyLength, _ in
        guard let contextOut, let key else {
            return SG_ERR_INVAL
        }
        let ctx = UnsafeMutablePointer<CCHmacContext>.allocate(capacity: 1)
        CCHmacInit(ctx, CCHmacAlgorithm(kCCHmacAlgSHA256), key, keyLength)
        contextOut.pointee = UnsafeMutableRawPointer(ctx)
        return SG_SUCCESS
    }
    
    private static let hmacSHA256UpdateCallback: @convention(c) (
        UnsafeMutableRawPointer?,
        UnsafePointer<UInt8>?,
        Int,
        UnsafeMutableRawPointer?,
    ) -> Int32 = { context, data, dataLength, _ in
        guard let context else {
            return SG_ERR_INVAL
        }
        if let data, dataLength > 0 {
            let ctx = context.assumingMemoryBound(to: CCHmacContext.self)
            CCHmacUpdate(ctx, data, dataLength)
        }
        return SG_SUCCESS
    }
    
    private static let hmacSHA256FinalCallback: @convention(c) (
        UnsafeMutableRawPointer?,
        UnsafeMutablePointer<OpaquePointer?>?,
        UnsafeMutableRawPointer?,
    ) -> Int32 = { context, output, _ in
        guard let context, let output else {
            return SG_ERR_INVAL
        }
        let ctx = context.assumingMemoryBound(to: CCHmacContext.self)
        var mac = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        defer {
            mac.withUnsafeMutableBytes { rawBuffer in
                if let baseAddress = rawBuffer.baseAddress {
                    _ = memset_s(baseAddress, rawBuffer.count, 0, rawBuffer.count)
                }
            }
        }
        CCHmacFinal(ctx, &mac)
        let buffer = mac.withUnsafeBufferPointer { ptr in
            signal_buffer_create(ptr.baseAddress, ptr.count)
        }
        guard let buffer else {
            return SG_ERR_NOMEM
        }
        output.pointee = buffer
        return SG_SUCCESS
    }
    
    private static let hmacSHA256CleanupCallback: @convention(c) (
        UnsafeMutableRawPointer?,
        UnsafeMutableRawPointer?,
    ) -> Void = { context, _ in
        guard let context else {
            return
        }
        let ctx = context.assumingMemoryBound(to: CCHmacContext.self)
        _ = memset_s(ctx, MemoryLayout<CCHmacContext>.size, 0, MemoryLayout<CCHmacContext>.size)
        ctx.deallocate()
    }
    
    // MARK: - SHA-512
    
    private static let sha512InitCallback: @convention(c) (
        UnsafeMutablePointer<UnsafeMutableRawPointer?>?,
        UnsafeMutableRawPointer?,
    ) -> Int32 = { contextOut, _ in
        guard let contextOut else {
            return SG_ERR_INVAL
        }
        let ctx = UnsafeMutablePointer<CC_SHA512_CTX>.allocate(capacity: 1)
        CC_SHA512_Init(ctx)
        contextOut.pointee = UnsafeMutableRawPointer(ctx)
        return SG_SUCCESS
    }
    
    private static let sha512UpdateCallback: @convention(c) (
        UnsafeMutableRawPointer?,
        UnsafePointer<UInt8>?,
        Int,
        UnsafeMutableRawPointer?,
    ) -> Int32 = { context, data, dataLength, _ in
        guard let context else {
            return SG_ERR_INVAL
        }
        if let data, dataLength > 0 {
            let ctx = context.assumingMemoryBound(to: CC_SHA512_CTX.self)
            var offset = 0
            let maxChunkLength = Int(CC_LONG.max)
            while offset < dataLength {
                let chunkLength = min(dataLength - offset, maxChunkLength)
                CC_SHA512_Update(ctx, data.advanced(by: offset), CC_LONG(chunkLength))
                offset += chunkLength
            }
        }
        return SG_SUCCESS
    }
    
    private static let sha512FinalCallback: @convention(c) (
        UnsafeMutableRawPointer?,
        UnsafeMutablePointer<OpaquePointer?>?,
        UnsafeMutableRawPointer?,
    ) -> Int32 = { context, output, _ in
        guard let context, let output else {
            return SG_ERR_INVAL
        }
        let ctx = context.assumingMemoryBound(to: CC_SHA512_CTX.self)
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA512_DIGEST_LENGTH))
        defer {
            digest.withUnsafeMutableBytes { rawBuffer in
                if let baseAddress = rawBuffer.baseAddress {
                    _ = memset_s(baseAddress, rawBuffer.count, 0, rawBuffer.count)
                }
            }
        }
        CC_SHA512_Final(&digest, ctx)
        CC_SHA512_Init(ctx)
        let buffer = digest.withUnsafeBufferPointer { ptr in
            signal_buffer_create(ptr.baseAddress, ptr.count)
        }
        guard let buffer else {
            return SG_ERR_NOMEM
        }
        output.pointee = buffer
        return SG_SUCCESS
    }
    
    private static let sha512CleanupCallback: @convention(c) (
        UnsafeMutableRawPointer?,
        UnsafeMutableRawPointer?,
    ) -> Void = { context, _ in
        guard let context else {
            return
        }
        let ctx = context.assumingMemoryBound(to: CC_SHA512_CTX.self)
        _ = memset_s(ctx, MemoryLayout<CC_SHA512_CTX>.size, 0, MemoryLayout<CC_SHA512_CTX>.size)
        ctx.deallocate()
    }
    
    // MARK: - AES-CBC / AES-CTR
    
    private static let encryptCallback: @convention(c) (
        UnsafeMutablePointer<OpaquePointer?>?,
        Int32,
        UnsafePointer<UInt8>?, Int,
        UnsafePointer<UInt8>?, Int,
        UnsafePointer<UInt8>?, Int,
        UnsafeMutableRawPointer?,
    ) -> Int32 = { output, cipher, key, keyLength, iv, ivLength, plaintext, plaintextLength, _ in
        performAES(
            operation: CCOperation(kCCEncrypt),
            output: output,
            cipher: cipher,
            key: key,
            keyLength: keyLength,
            iv: iv,
            ivLength: ivLength,
            input: plaintext,
            inputLength: plaintextLength,
        )
    }
    
    private static let decryptCallback: @convention(c) (
        UnsafeMutablePointer<OpaquePointer?>?,
        Int32,
        UnsafePointer<UInt8>?, Int,
        UnsafePointer<UInt8>?, Int,
        UnsafePointer<UInt8>?, Int,
        UnsafeMutableRawPointer?,
    ) -> Int32 = { output, cipher, key, keyLength, iv, ivLength, ciphertext, ciphertextLength, _ in
        performAES(
            operation: CCOperation(kCCDecrypt),
            output: output,
            cipher: cipher,
            key: key,
            keyLength: keyLength,
            iv: iv,
            ivLength: ivLength,
            input: ciphertext,
            inputLength: ciphertextLength,
        )
    }
    
    private static func performAES(
        operation: CCOperation,
        output: UnsafeMutablePointer<OpaquePointer?>?,
        cipher: Int32,
        key: UnsafePointer<UInt8>?,
        keyLength: Int,
        iv: UnsafePointer<UInt8>?,
        ivLength: Int,
        input: UnsafePointer<UInt8>?,
        inputLength: Int,
    ) -> Int32 {
        guard let output, let key, let iv, ivLength == kCCBlockSizeAES128 else {
            return SG_ERR_INVAL
        }
        let mode: CCMode
        let padding: CCPadding
        let modeOptions: CCModeOptions
        switch cipher {
        case SG_CIPHER_AES_CBC_PKCS5:
            mode = CCMode(kCCModeCBC)
            padding = CCPadding(ccPKCS7Padding)
            modeOptions = 0
        case SG_CIPHER_AES_CTR_NOPADDING:
            mode = CCMode(kCCModeCTR)
            padding = CCPadding(ccNoPadding)
            modeOptions = CCModeOptions(kCCModeOptionCTR_BE)
        default:
            return SG_ERR_INVAL
        }
        
        var cryptor: CCCryptorRef?
        var status = CCCryptorCreateWithMode(
            operation,
            mode,
            CCAlgorithm(kCCAlgorithmAES),
            padding,
            iv,
            key,
            keyLength,
            nil,
            0,
            0,
            modeOptions,
            &cryptor,
        )
        guard status == kCCSuccess, let cryptor else {
            return signalStatus(from: status)
        }
        defer {
            CCCryptorRelease(cryptor)
        }
        
        let maxOutputLength = CCCryptorGetOutputLength(cryptor, inputLength, true)
        var buffer = [UInt8](repeating: 0, count: max(1, maxOutputLength))
        defer {
            buffer.withUnsafeMutableBytes { rawBuffer in
                if let baseAddress = rawBuffer.baseAddress {
                    _ = memset_s(baseAddress, rawBuffer.count, 0, rawBuffer.count)
                }
            }
        }
        var updateMoved = 0
        var finalMoved = 0
        
        status = buffer.withUnsafeMutableBytes { outBytes in
            guard let base = outBytes.baseAddress else {
                return CCCryptorStatus(kCCMemoryFailure)
            }
            if let input, inputLength > 0 {
                let updateStatus = CCCryptorUpdate(
                    cryptor,
                    input,
                    inputLength,
                    base,
                    maxOutputLength,
                    &updateMoved,
                )
                guard updateStatus == kCCSuccess else {
                    return updateStatus
                }
            }
            return CCCryptorFinal(
                cryptor,
                base.advanced(by: updateMoved),
                maxOutputLength - updateMoved,
                &finalMoved,
            )
        }
        guard status == kCCSuccess else {
            return signalStatus(from: status)
        }
        
        let totalLength = updateMoved + finalMoved
        let signalBuffer = buffer.withUnsafeBufferPointer { ptr in
            signal_buffer_create(ptr.baseAddress, totalLength)
        }
        guard let signalBuffer else {
            return SG_ERR_NOMEM
        }
        output.pointee = signalBuffer
        return SG_SUCCESS
    }
    
    private static func signalStatus(from status: CCCryptorStatus) -> Int32 {
        switch Int(status) {
        case kCCSuccess:
            SG_SUCCESS
        case kCCParamError, kCCBufferTooSmall:
            SG_ERR_INVAL
        case kCCMemoryFailure:
            SG_ERR_NOMEM
        default:
            SG_ERR_UNKNOWN
        }
    }
    
}
