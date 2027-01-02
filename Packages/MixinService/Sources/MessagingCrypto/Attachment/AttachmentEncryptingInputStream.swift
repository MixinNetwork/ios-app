import CommonCrypto
import CryptoKit
import Foundation
import MixinFoundation
import os

/// Encrypts an attachment stream on the fly using AES-256-CBC and HMAC-SHA256.
///
/// Only synchronous pull-based reading (such as `URLSession` `httpBodyStream`) is supported.
/// `RunLoop` scheduling and `StreamDelegate` event notifications are not supported.
public final class AttachmentEncryptingInputStream: InputStream {
    
    public struct DigestReader: Sendable {
        
        private let lock: OSAllocatedUnfairLock<Data?>
        
        init(lock: OSAllocatedUnfairLock<Data?>) {
            self.lock = lock
        }
        
        public var value: Data? {
            lock.withLock { $0 }
        }
        
    }
    
    public let key: Data
    public let plaintextLength: Int
    public let contentLength: Int
    public let digestReader: DigestReader
    
    public var digest: Data? {
        digestLock.withLock { $0 }
    }
    
    private let sourceStream: InputStream
    private let cryptor: AESCBCCryptor
    private let digestLock: OSAllocatedUnfairLock<Data?>
    
    private weak var streamDelegate: (any StreamDelegate)?
    
    private var closed = false
    private var hmac: HMAC<SHA256>
    private var sha256: SHA256
    private var pendingIV: Data?
    private var readBuffer: [UInt8] = []
    private var outputBuffer = Data()
    private var internalError: (any Error)?
    private var didFinalize = false
    
    // StreamDelegate event notifications are not supported; consumers must pull via read(_:maxLength:).
    public override var delegate: (any StreamDelegate)? {
        get {
            streamDelegate
        }
        set {
            streamDelegate = newValue
        }
    }
    
    public override var streamStatus: Stream.Status {
        if closed {
            return .closed
        }
        if internalError != nil {
            return .error
        }
        if didFinalize && outputBuffer.isEmpty {
            return .atEnd
        }
        let sourceStatus = sourceStream.streamStatus
        if !outputBuffer.isEmpty || sourceStatus == .atEnd {
            return .open
        }
        return sourceStatus
    }
    
    public override var streamError: (any Error)? {
        internalError ?? sourceStream.streamError
    }
    
    public override var hasBytesAvailable: Bool {
        streamStatus == .open
    }
    
    public init(fileURL: URL) throws(AttachmentCryptoError) {
        let fileSize: Int
        do {
            let values = try fileURL.resourceValues(forKeys: [.fileSizeKey])
            guard let resolvedSize = values.fileSize, resolvedSize >= 0 else {
                throw AttachmentCryptoError.ioFailed("Unable to determine file size for \(fileURL.path)")
            }
            fileSize = resolvedSize
        } catch let error as AttachmentCryptoError {
            throw error
        } catch {
            throw .ioFailed(error.localizedDescription)
        }
        guard let stream = InputStream(url: fileURL) else {
            throw .ioFailed("Unable to open input stream for \(fileURL.path)")
        }
        let state = try Self.makeCryptoState()
        let digestLock = OSAllocatedUnfairLock<Data?>(initialState: nil)
        self.key = state.key
        self.plaintextLength = fileSize
        self.contentLength = Self.encryptedContentLength(forPlaintextLength: fileSize)
        self.digestReader = DigestReader(lock: digestLock)
        self.sourceStream = stream
        self.cryptor = state.cryptor
        self.digestLock = digestLock
        self.hmac = state.hmac
        self.sha256 = state.sha256
        self.pendingIV = state.iv
        super.init(data: Data())
    }
    
    public init(plaintext: Data) throws(AttachmentCryptoError) {
        let state = try Self.makeCryptoState()
        let digestLock = OSAllocatedUnfairLock<Data?>(initialState: nil)
        self.key = state.key
        self.plaintextLength = plaintext.count
        self.contentLength = Self.encryptedContentLength(forPlaintextLength: plaintext.count)
        self.digestReader = DigestReader(lock: digestLock)
        self.sourceStream = InputStream(data: plaintext)
        self.cryptor = state.cryptor
        self.digestLock = digestLock
        self.hmac = state.hmac
        self.sha256 = state.sha256
        self.pendingIV = state.iv
        super.init(data: Data())
    }
    
    private static func makeCryptoState() throws(AttachmentCryptoError) -> (
        key: Data,
        iv: Data,
        cryptor: AESCBCCryptor,
        hmac: HMAC<SHA256>,
        sha256: SHA256,
    ) {
        let iv: Data
        let encryptionKey: Data
        let hmacKey: Data
        do {
            iv = try SecureRandom.bytes(count: AttachmentCryptography.ivLength)
            encryptionKey = try SecureRandom.bytes(count: AttachmentCryptography.aesKeyLength)
            hmacKey = try SecureRandom.bytes(count: AttachmentCryptography.hmacKeyLength)
        } catch {
            throw .keyGenerationFailed
        }
        
        let cryptor: AESCBCCryptor
        do {
            cryptor = try AESCBCCryptor(
                operation: .encrypt,
                key: encryptionKey,
                iv: iv,
            )
        } catch {
            throw .cipherFailed(Int32(kCCParamError))
        }
        
        var hmac = HMAC<SHA256>(key: SymmetricKey(data: hmacKey))
        hmac.update(data: iv)
        var sha256 = SHA256()
        sha256.update(data: iv)
        
        return (
            key: encryptionKey + hmacKey,
            iv: iv,
            cryptor: cryptor,
            hmac: hmac,
            sha256: sha256,
        )
    }
    
    public static func encryptedContentLength(forPlaintextLength plaintextLength: Int) -> Int {
        let paddedCiphertextLength = ((plaintextLength / AttachmentCryptography.ivLength) + 1) * AttachmentCryptography.ivLength
        return AttachmentCryptography.ivLength + paddedCiphertextLength + AttachmentCryptography.hmacLength
    }
    
    public override func open() {
        guard streamStatus == .notOpen else {
            return
        }
        sourceStream.open()
    }
    
    public override func close() {
        closed = true
        sourceStream.close()
    }
    
    public override func property(forKey key: Stream.PropertyKey) -> Any? {
        sourceStream.property(forKey: key)
    }
    
    public override func setProperty(_ property: Any?, forKey key: Stream.PropertyKey) -> Bool {
        sourceStream.setProperty(property, forKey: key)
    }
    
    // RunLoop-driven scheduling is not supported; URLSession pulls ciphertext synchronously through read(_:maxLength:).
    public override func schedule(in runLoop: RunLoop, forMode mode: RunLoop.Mode) {}
    
    public override func remove(from runLoop: RunLoop, forMode mode: RunLoop.Mode) {}
    
    public override func getBuffer(
        _ buffer: UnsafeMutablePointer<UnsafeMutablePointer<UInt8>?>,
        length len: UnsafeMutablePointer<Int>,
    ) -> Bool {
        false
    }
    
    public override func read(
        _ buffer: UnsafeMutablePointer<UInt8>,
        maxLength len: Int,
    ) -> Int {
        guard len > 0 else {
            return 0
        }
        if streamStatus == .atEnd {
            return 0
        }
        guard streamStatus == .open else {
            return -1
        }
        if !outputBuffer.isEmpty {
            return drainOutputBuffer(into: buffer, maxLength: len)
        }
        
        while outputBuffer.isEmpty && !didFinalize {
            if readBuffer.count < len {
                readBuffer = [UInt8](repeating: 0, count: len)
            }
            let bytesRead = readBuffer.withUnsafeMutableBufferPointer { rawBuffer -> Int in
                guard let baseAddress = rawBuffer.baseAddress else {
                    return -1
                }
                return sourceStream.read(baseAddress, maxLength: len)
            }
            if bytesRead > 0 {
                do {
                    let encryptedChunk = try encryptChunk(Data(readBuffer.prefix(bytesRead)))
                    if !encryptedChunk.isEmpty {
                        outputBuffer.append(encryptedChunk)
                    }
                } catch {
                    internalError = error
                    return -1
                }
            } else if bytesRead == 0 {
                do {
                    let finalResult = try finalizeEncryption()
                    digestLock.withLock { $0 = finalResult.digest }
                    if !finalResult.data.isEmpty {
                        outputBuffer.append(finalResult.data)
                    }
                    didFinalize = true
                } catch {
                    internalError = error
                    return -1
                }
            } else {
                internalError = sourceStream.streamError ?? AttachmentCryptoError.ioFailed("Source stream read failed")
                return -1
            }
        }
        
        if !outputBuffer.isEmpty {
            return drainOutputBuffer(into: buffer, maxLength: len)
        }
        return 0
    }
    
    private func encryptChunk(_ plaintextChunk: Data) throws(AttachmentCryptoError) -> Data {
        var output = Data()
        if let iv = pendingIV {
            output.append(iv)
            pendingIV = nil
        }
        guard !plaintextChunk.isEmpty else {
            return output
        }
        let encrypted: Data
        do {
            encrypted = try cryptor.update(plaintextChunk)
        } catch {
            throw .cipherFailed(Int32(kCCUnspecifiedError))
        }
        if !encrypted.isEmpty {
            hmac.update(data: encrypted)
            sha256.update(data: encrypted)
            output.append(encrypted)
        }
        return output
    }
    
    private func finalizeEncryption() throws(AttachmentCryptoError) -> (data: Data, digest: Data) {
        var output = Data()
        if let iv = pendingIV {
            output.append(iv)
            pendingIV = nil
        }
        let finalCiphertext: Data
        do {
            finalCiphertext = try cryptor.finalize()
        } catch {
            throw .cipherFailed(Int32(kCCUnspecifiedError))
        }
        if !finalCiphertext.isEmpty {
            hmac.update(data: finalCiphertext)
            sha256.update(data: finalCiphertext)
            output.append(finalCiphertext)
        }
        let mac = Data(hmac.finalize())
        sha256.update(data: mac)
        output.append(mac)
        let digest = Data(sha256.finalize())
        return (data: output, digest: digest)
    }
    
    private func drainOutputBuffer(
        into destination: UnsafeMutablePointer<UInt8>,
        maxLength: Int,
    ) -> Int {
        let countToCopy = min(maxLength, outputBuffer.count)
        outputBuffer.copyBytes(to: destination, count: countToCopy)
        if countToCopy == outputBuffer.count {
            outputBuffer.removeAll(keepingCapacity: true)
        } else {
            outputBuffer = Data(outputBuffer.dropFirst(countToCopy))
        }
        return countToCopy
    }
    
}
