import CommonCrypto
import CryptoKit
import Darwin
import Foundation
import MixinFoundation

public final class AttachmentDecryptingOutputStream: OutputStream {
    
    private let url: URL
    private let temporaryURL: URL
    private let handle: FileHandle
    private let encryptionKey: Data
    private let hmacKey: Data
    private let expectedDigest: Data
    
    private var cryptor: AESCBCCryptor?
    private var hmac: HMAC<SHA256>?
    private var sha256 = SHA256()
    private var buffer = Data()
    private var hasCiphertext = false
    private var status: Stream.Status = .notOpen
    private var internalError: (any Error)?
    
    public override var streamStatus: Stream.Status {
        status
    }
    
    public override var streamError: (any Error)? {
        internalError
    }
    
    public override var hasSpaceAvailable: Bool {
        status == .open
    }
    
    public init(
        url: URL,
        key: Data,
        digest: Data,
    ) throws(AttachmentCryptoError) {
        guard key.count == AttachmentCryptography.combinedKeyLength else {
            throw .invalidKeyLength(key.count)
        }
        guard digest.count == AttachmentCryptography.digestLength else {
            throw .invalidDigestLength(digest.count)
        }
        let fileManager = FileManager.default
        let temporaryURL = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        guard fileManager.createFile(
            atPath: temporaryURL.path,
            contents: nil,
            attributes: [.posixPermissions: 0o600],
        ) else {
            throw .ioFailed("Could not create the temporary attachment file")
        }
        do {
            self.handle = try FileHandle(forWritingTo: temporaryURL)
        } catch {
            try? fileManager.removeItem(at: temporaryURL)
            throw .ioFailed(error.localizedDescription)
        }
        self.url = url
        self.temporaryURL = temporaryURL
        self.encryptionKey = Data(key.prefix(AttachmentCryptography.aesKeyLength))
        self.hmacKey = Data(key.dropFirst(AttachmentCryptography.aesKeyLength))
        self.expectedDigest = digest
        super.init(toMemory: ())
    }
    
    deinit {
        if status != .closed && status != .error {
            try? FileManager.default.removeItem(at: temporaryURL)
        }
    }
    
    public override func open() {
        guard status == .notOpen else {
            return
        }
        status = .open
    }
    
    public override func write(
        _ buffer: UnsafePointer<UInt8>,
        maxLength len: Int,
    ) -> Int {
        guard status == .open else {
            return -1
        }
        guard len > 0 else {
            return 0
        }
        do {
            let plaintext = try decryptChunk(Data(bytes: buffer, count: len))
            try handle.write(contentsOf: plaintext)
            return len
        } catch {
            fail(error)
            return -1
        }
    }
    
    public override func close() {
        guard status != .closed && status != .error else {
            return
        }
        do {
            let finalPlaintext = try finalizeDecryption()
            try handle.write(contentsOf: finalPlaintext)
            try handle.close()
            guard rename(temporaryURL.path, url.path) == 0 else {
                throw AttachmentCryptoError.ioFailed(String(cString: strerror(errno)))
            }
            status = .closed
        } catch {
            fail(error)
        }
    }
    
    private func fail(_ error: any Error) {
        internalError = error as? AttachmentCryptoError ?? .ioFailed(error.localizedDescription)
        status = .error
        try? handle.close()
        try? FileManager.default.removeItem(at: temporaryURL)
    }
    
    private func decryptChunk(_ ciphertextChunk: Data) throws(AttachmentCryptoError) -> Data {
        guard !ciphertextChunk.isEmpty else {
            return Data()
        }
        buffer.append(ciphertextChunk)
        
        if cryptor == nil {
            guard buffer.count >= AttachmentCryptography.ivLength else {
                return Data()
            }
            let iv = Data(buffer.prefix(AttachmentCryptography.ivLength))
            buffer.removeFirst(AttachmentCryptography.ivLength)
            do {
                cryptor = try AESCBCCryptor(
                    operation: .decrypt,
                    key: encryptionKey,
                    iv: iv,
                )
            } catch {
                throw .cipherFailed(Int32(kCCParamError))
            }
            var mac = HMAC<SHA256>(key: SymmetricKey(data: hmacKey))
            mac.update(data: iv)
            hmac = mac
            sha256.update(data: iv)
        }
        
        guard let cryptor, buffer.count > AttachmentCryptography.hmacLength else {
            return Data()
        }
        let decryptLength = buffer.count - AttachmentCryptography.hmacLength
        let toDecrypt = Data(buffer.prefix(decryptLength))
        buffer.removeFirst(decryptLength)
        hasCiphertext = true
        
        hmac?.update(data: toDecrypt)
        sha256.update(data: toDecrypt)
        
        do {
            return try cryptor.update(toDecrypt)
        } catch {
            throw .cipherFailed(Int32(kCCDecodeError))
        }
    }
    
    private func finalizeDecryption() throws(AttachmentCryptoError) -> Data {
        guard let cryptor, let hmac, buffer.count == AttachmentCryptography.hmacLength else {
            throw .unexpectedEnding
        }
        guard hasCiphertext else {
            throw .unexpectedEnding
        }
        let receivedHMAC = buffer
        let computedHMAC = Data(hmac.finalize())
        guard receivedHMAC.isEqualToDataInConstantTime(computedHMAC) else {
            throw .hmacMismatch
        }
        sha256.update(data: receivedHMAC)
        let computedDigest = Data(sha256.finalize())
        guard expectedDigest.isEqualToDataInConstantTime(computedDigest) else {
            throw .digestMismatch
        }
        do {
            return try cryptor.finalize()
        } catch {
            throw .cipherFailed(Int32(kCCDecodeError))
        }
    }
    
}
