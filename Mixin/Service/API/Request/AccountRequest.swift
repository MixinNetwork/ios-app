import UIKit
import MixinFoundation

enum VerificationRequest {
    
    private static let generalValues = [
        "platform": "iOS",
        "platform_version": UIDevice.current.systemVersion,
        "app_version": Bundle.main.shortVersionString,
        "package_name": Bundle.main.bundleIdentifier ?? "",
    ]
    
}

extension VerificationRequest {
    
    static func session(
        phone: String,
        captchaToken: CaptchaToken?
    ) -> [String: Any] {
        var values: [String: Any] = generalValues
        values["purpose"] = VerificationPurpose.session.rawValue
        values["phone"] = phone
        if let pairs = captchaToken?.asVerificationParameters() {
            values.merge(pairs) { (current, _) in current }
        }
        return values
    }
    
    static func session(
        code: String,
        registrationID: Int,
        sessionSecret: String
    ) -> [String: Any] {
        var values: [String: Any] = generalValues
        values["purpose"] = VerificationPurpose.session.rawValue
        values["code"] = code
        values["registration_id"] = registrationID
        values["session_secret"] = sessionSecret
        return values
    }
    
}

extension VerificationRequest {
    
    static func anonymousSession(
        publicKey: Data,
        message: Data,
        signature: Data,
        captchaToken: CaptchaToken?
    ) -> [String: Any] {
        var values: [String: Any] = generalValues
        values["purpose"] = VerificationPurpose.anonymousSession.rawValue
        values["master_public_hex"] = publicKey.hexEncodedString()
        values["master_message_hex"] = message.hexEncodedString()
        values["master_signature_hex"] = signature.hexEncodedString()
        if let pairs = captchaToken?.asVerificationParameters() {
            values.merge(pairs) { (current, _) in current }
        }
        return values
    }
    
    static func anonymousSession(
        masterSignature: Data,
        registrationID: Int,
        sessionSecret: Data
    ) -> [String: Any] {
        var values: [String: Any] = generalValues
        values["purpose"] = VerificationPurpose.anonymousSession.rawValue
        values["master_signature_hex"] = masterSignature.hexEncodedString()
        values["registration_id"] = registrationID
        values["session_secret"] = sessionSecret.base64EncodedString()
        return values
    }
    
}
