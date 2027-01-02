import Foundation
import CommonCrypto

public final class AESCBCCryptor {
    
    public enum Operation: Sendable {
        
        case encrypt
        case decrypt
        
        var ccOperation: CCOperation {
            switch self {
            case .encrypt:
                return CCOperation(kCCEncrypt)
            case .decrypt:
                return CCOperation(kCCDecrypt)
            }
        }
        
    }
    
    public static let ivSize = kCCBlockSizeAES128
    public static let validKeySizes = [kCCKeySizeAES128, kCCKeySizeAES192, kCCKeySizeAES256]
    
    private let cryptor: CCCryptorRef
    
    private var buffer: Data
    
    public init(
        operation: Operation,
        key: Data,
        iv: Data,
    ) throws(CryptoError) {
        guard Self.validKeySizes.contains(key.count) else {
            throw .invalidKeyLength(expected: Self.validKeySizes, actual: key.count)
        }
        guard iv.count == Self.ivSize else {
            throw .invalidIVLength(expected: Self.ivSize, actual: iv.count)
        }
        var cryptorRef: CCCryptorRef?
        let status = key.withUnsafeBytes { keyBuffer in
            iv.withUnsafeBytes { ivBuffer in
                CCCryptorCreate(
                    operation.ccOperation,
                    CCAlgorithm(kCCAlgorithmAES),
                    CCOptions(kCCOptionPKCS7Padding),
                    keyBuffer.baseAddress,
                    keyBuffer.count,
                    ivBuffer.baseAddress,
                    &cryptorRef,
                )
            }
        }
        guard status == kCCSuccess, let cryptorRef else {
            throw .cipherInitializationFailed(status)
        }
        self.cryptor = cryptorRef
        self.buffer = Data()
    }
    
    deinit {
        CCCryptorRelease(cryptor)
    }
    
    public static func encrypt(
        _ plaintext: Data,
        key: Data,
    ) throws(CryptoError) -> Data {
        let iv = try SecureRandom.bytes(count: ivSize)
        let ciphertext = try encrypt(plaintext, key: key, iv: iv)
        return iv + ciphertext
    }
    
    public static func encrypt(
        _ plaintext: Data,
        key: Data,
        iv: Data,
    ) throws(CryptoError) -> Data {
        try crypt(
            input: plaintext,
            operation: .encrypt,
            key: key,
            iv: iv,
        )
    }
    
    public static func decrypt(
        ivPrefixedCiphertext: Data,
        key: Data,
    ) throws(CryptoError) -> Data {
        guard ivPrefixedCiphertext.count > ivSize else {
            throw .invalidInput
        }
        let iv = Data(ivPrefixedCiphertext.prefix(ivSize))
        let ciphertext = Data(ivPrefixedCiphertext.dropFirst(ivSize))
        return try decrypt(ciphertext, key: key, iv: iv)
    }
    
    public static func decrypt(
        _ ciphertext: Data,
        key: Data,
        iv: Data,
    ) throws(CryptoError) -> Data {
        try crypt(
            input: ciphertext,
            operation: .decrypt,
            key: key,
            iv: iv,
        )
    }
    
    public func update(_ input: Data) throws(CryptoError) -> Data {
        let outputSize = CCCryptorGetOutputLength(cryptor, input.count, false)
        if outputSize > buffer.count {
            buffer.count = outputSize
        }
        var dataOutMoved = 0
        let status = input.withUnsafeBytes { inputBuffer in
            buffer.withUnsafeMutableBytes { outputBuffer in
                CCCryptorUpdate(
                    cryptor,
                    inputBuffer.baseAddress,
                    inputBuffer.count,
                    outputBuffer.baseAddress,
                    outputBuffer.count,
                    &dataOutMoved,
                )
            }
        }
        guard status == kCCSuccess else {
            throw .cipherUpdateFailed(status)
        }
        if dataOutMoved == 0 {
            return Data()
        } else {
            return Data(buffer.prefix(dataOutMoved))
        }
    }
    
    public func finalize() throws(CryptoError) -> Data {
        let outputSize = CCCryptorGetOutputLength(cryptor, 0, true)
        if outputSize > buffer.count {
            buffer.count = outputSize
        }
        var dataOutMoved = 0
        let status = buffer.withUnsafeMutableBytes { outputBuffer in
            CCCryptorFinal(
                cryptor,
                outputBuffer.baseAddress,
                outputBuffer.count,
                &dataOutMoved,
            )
        }
        guard status == kCCSuccess else {
            throw .cipherFinalizationFailed(status)
        }
        return Data(buffer.prefix(dataOutMoved))
    }
    
    private static func crypt(
        input: Data,
        operation: Operation,
        key: Data,
        iv: Data,
    ) throws(CryptoError) -> Data {
        let cryptor = try AESCBCCryptor(operation: operation, key: key, iv: iv)
        var output = try cryptor.update(input)
        output.append(try cryptor.finalize())
        return output
    }
    
}
