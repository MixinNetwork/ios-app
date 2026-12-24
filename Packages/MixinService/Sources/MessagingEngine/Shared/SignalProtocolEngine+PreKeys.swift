import Foundation
import MessagingCrypto
import MixinFoundation
import MixinStorage
import MixinTransport

extension SignalProtocolEngine {
    
    package func generateAndStoreSignalKeys(
        in signalStore: SignalStore,
        userDefaults: AccountUserDefaults,
    ) async throws -> SignalKeyUploadRequest {
        let oneTimePreKeyBatchSize: UInt32 = 700
        guard let localIdentity = try await signalStore.identities.fetch(
            address: SignalKeyStore.localIdentityAddress,
        ),
            let privateKey = localIdentity.privateKey
        else {
            throw SignalProtocolError.missingLocalIdentity
        }
        let identityKeyPair = SignalIdentityKeyPair(
            publicKey: localIdentity.publicKey,
            privateKey: privateKey,
        )
        let preKeyStart = userDefaults.crypto[.prekeyOffset]
            ?? UInt32.random(in: 1000...(UInt32.max / 2))
        let generatedPreKeys = try generatePreKeys(
            start: preKeyStart,
            count: oneTimePreKeyBatchSize,
        )
        let storedPreKeys = generatedPreKeys.map { preKey in
            SignalPreKey(preKeyID: Int(preKey.id), record: preKey.record)
        }
        try await signalStore.preKeys.save(storedPreKeys)
        userDefaults.crypto[.prekeyOffset] = max(1, preKeyStart &+ oneTimePreKeyBatchSize &+ 1)
        
        let signedPreKeyID = userDefaults.crypto[.signedPrekeyOffset]
            ?? UInt32.random(in: 1000...(UInt32.max / 2))
        let nowTimestamp = Date().timeIntervalSince1970
        let generatedSigned = try generateSignedPreKey(
            id: signedPreKeyID,
            identityKeyPair: identityKeyPair,
            timestamp: UInt64(nowTimestamp * 1000),
        )
        try await signalStore.signedPreKeys.save(
            SignalSignedPreKey(
                preKeyID: Int(generatedSigned.id),
                record: generatedSigned.record,
                timestamp: nowTimestamp,
            ),
        )
        userDefaults.crypto[.signedPrekeyOffset] = max(1, signedPreKeyID &+ 1)
        
        return SignalKeyUploadRequest(
            identityKey: identityKeyPair.publicKey.base64EncodedString(),
            signedPreKey: SignalKeyUploadRequest.SignedPreKey(
                keyID: generatedSigned.id,
                publicKey: generatedSigned.publicKey.base64EncodedString(),
                signature: generatedSigned.signature.base64EncodedString(),
            ),
            oneTimePreKeys: generatedPreKeys.map { preKey in
                SignalKeyUploadRequest.OneTimePreKey(
                    keyID: preKey.id,
                    publicKey: preKey.publicKey.base64EncodedString(),
                )
            },
        )
    }
    
}
