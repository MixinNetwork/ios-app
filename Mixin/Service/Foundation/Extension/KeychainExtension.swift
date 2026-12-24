import Foundation
import MixinReporting
import LocalAuthentication
import MixinClient

extension Keychain {

    private enum PINError: Error {
        case extractEncryptedPIN
    }

    private static let secKeySize = 256
    private static let secKeyType = kSecAttrKeyTypeECSECPrimeRandom
    private static let secLabel = "one.mixin.ios.keychain.secureenclave"

    @discardableResult
    func storePIN(pin: String) -> Bool {
        let context = LAContext()
        var error: NSError?
        if context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) {
            if context.biometryType == .touchID {
                let prompt = R.string.localizable.enable_pay(R.string.localizable.touch_id())
                return storePIN(pin: pin, prompt: prompt)
            } else if context.biometryType == .faceID {
                let prompt = R.string.localizable.enable_pay(R.string.localizable.face_id())
                return storePIN(pin: pin, prompt: prompt)
            }
        }

        return false
    }
    
    func storePIN(pin: String, prompt: String) -> Bool {
        guard let privateKey = getPrivateKeyRef(prompt: prompt) ?? generateKey() else {
            return false
        }
        guard let publicKey = SecKeyCopyPublicKey(privateKey), let externalKey = SecKeyCopyExternalRepresentation(publicKey, nil) else {
            return false
        }
        guard let encryptedString = encryptPIN(pin: pin, publicKey: externalKey) else {
            return false
        }

        return storeEncryptedPIN(encryptedString)
    }

    func getPIN(prompt: String, userDefaults: UserDefaultsService) -> String? {
        guard let encryptedString = encryptedPIN(), let encryptedData = Data(base64Encoded: encryptedString) else {
            ErrorReporting.report(error: PINError.extractEncryptedPIN)
            userDefaults.wallet[.payWithBiometricAuthentication] = false
            return nil
        }
        guard let privateKey = getPrivateKeyRef(prompt: prompt), SecKeyIsAlgorithmSupported(privateKey, .decrypt, .eciesEncryptionStandardX963SHA256AESGCM) else {
            return nil
        }
        guard let decryptData = SecKeyCreateDecryptedData(privateKey, .eciesEncryptionStandardX963SHA256AESGCM, encryptedData as CFData, nil) else {
            return nil
        }
        
        return String(data: decryptData as Data, encoding: .utf8)
    }

    private func encryptPIN(pin: String, publicKey: CFData) -> String? {
        guard let pinData = pin.data(using: .utf8) else {
            return nil
        }
        let attributes = [ kSecAttrKeyType: Self.secKeyType,
                           kSecAttrKeyClass: kSecAttrKeyClassPublic,
                           kSecAttrKeySizeInBits: Self.secKeySize ] as CFDictionary
        guard let newPublicKey = SecKeyCreateWithData(publicKey, attributes, nil) else {
            return nil
        }

        guard let encryptData = SecKeyCreateEncryptedData(newPublicKey, SecKeyAlgorithm.eciesEncryptionStandardX963SHA256AESGCM, pinData as CFData, nil) else {
            return nil
        }

        return (encryptData as Data).base64EncodedString()
    }

    private func getPrivateKeyRef(prompt: String) -> SecKey? {
        let parameters = [ kSecClass: kSecClassKey,
                           kSecAttrKeyType: Self.secKeyType,
                           kSecAttrKeySizeInBits: Self.secKeySize,
                           kSecAttrLabel: Self.secLabel,
                           kSecReturnRef: kCFBooleanTrue!,
                           kSecUseOperationPrompt: prompt ] as CFDictionary
        var privateKey: AnyObject?
        guard SecItemCopyMatching(parameters, &privateKey) == errSecSuccess else {
            return nil
        }
        return privateKey as! SecKey?
    }

    private func generateKey() -> SecKey? {
        guard let aclObject = SecAccessControlCreateWithFlags(kCFAllocatorDefault, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly, [.privateKeyUsage, .touchIDAny], nil) else {
            return nil
        }

        let privateKeyParams: [CFString: Any] = [kSecAttrAccessControl: aclObject,
                                                 kSecAttrIsPermanent: kCFBooleanTrue!]

        let parameters = [ kSecAttrTokenID: kSecAttrTokenIDSecureEnclave,
                           kSecAttrKeyType: Self.secKeyType,
                           kSecAttrKeySizeInBits: Self.secKeySize,
                           kSecAttrLabel: Self.secLabel,
                           kSecPrivateKeyAttrs: privateKeyParams ] as CFDictionary
        return SecKeyCreateRandomKey(parameters, nil)
    }

}
