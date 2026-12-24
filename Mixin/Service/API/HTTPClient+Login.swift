import Foundation
import MixinClient

extension HTTPClient {
    
    func verifications(
        phoneNumber: String,
        captchaParameters: [String: String]?,
    ) async throws(HTTPClientError) -> SessionVerificationResponse {
        var body: [String: Any] = [
            "platform": "iOS",
            "platform_version": Device.current.osVersion,
            "app_version": Bundle.main.shortVersionString,
            "package_name": Bundle.main.bundleIdentifier ?? "",
            "purpose": "SESSION",
            "phone": phoneNumber,
        ]
        if let captchaParameters {
            for (key, value) in captchaParameters {
                body[key] = value
            }
        }
        return try await request(
            method: .post,
            path: "/verifications",
            body: body,
            options: RequestOptions(
                requiresAuthorization: false,
                requestID: .automatic,
                timeoutInterval: nil,
            ),
        )
    }
    
    func verifications(
        publicKey: Data,
        message: Data,
        signature: Data,
        captchaParameters: [String: String]?,
    ) async throws(HTTPClientError) -> SessionVerificationResponse {
        var body: [String: Any] = [
            "platform": "iOS",
            "platform_version": Device.current.osVersion,
            "app_version": Bundle.main.shortVersionString,
            "package_name": Bundle.main.bundleIdentifier ?? "",
            "purpose": "ANONYMOUS_SESSION",
            "master_public_hex": publicKey.hexEncodedString(),
            "master_message_hex": message.hexEncodedString(),
            "master_signature_hex": signature.hexEncodedString(),
        ]
        if let captchaParameters {
            for (key, value) in captchaParameters {
                body[key] = value
            }
        }
        return try await request(
            method: .post,
            path: "/verifications",
            body: body,
            options: RequestOptions(
                requiresAuthorization: false,
                requestID: .automatic,
                timeoutInterval: nil,
            ),
        )
    }
    
    func verifications(
        verificationID: String,
        code: String,
        registrationID: Int,
        sessionPublicKey: Ed25519PublicKey,
    ) async throws(HTTPClientError) -> Account {
        let body: [String: Any] = [
            "platform": "iOS",
            "platform_version": Device.current.osVersion,
            "app_version": Bundle.main.shortVersionString,
            "package_name": Bundle.main.bundleIdentifier ?? "",
            "purpose": "SESSION",
            "code": code,
            "registration_id": registrationID,
            "session_secret": sessionPublicKey.rawRepresentation.base64EncodedString(),
        ]
        return try await request(
            method: .post,
            path: "/verifications/\(verificationID)",
            body: body,
            options: RequestOptions(
                requiresAuthorization: false,
                requestID: .automatic,
                timeoutInterval: nil,
            ),
        )
    }
    
    func verifications(
        verificationID: String,
        masterSignature: Data,
        registrationID: Int,
        sessionPublicKey: Ed25519PublicKey,
    ) async throws(HTTPClientError) -> Account {
        let body: [String: Any] = [
            "platform": "iOS",
            "platform_version": Device.current.osVersion,
            "app_version": Bundle.main.shortVersionString,
            "package_name": Bundle.main.bundleIdentifier ?? "",
            "purpose": "ANONYMOUS_SESSION",
            "master_signature_hex": masterSignature.hexEncodedString(),
            "registration_id": registrationID,
            "session_secret": sessionPublicKey.rawRepresentation.base64EncodedString(),
        ]
        return try await request(
            method: .post,
            path: "/verifications/\(verificationID)",
            body: body,
            options: RequestOptions(
                requiresAuthorization: false,
                requestID: .automatic,
                timeoutInterval: nil,
            ),
        )
    }
    
    func emergencyVerifications(
        phoneNumber: String,
        identityNumber: String,
    ) async throws(HTTPClientError) -> EmergencyVerificationResponse {
        let body: [String: Any] = [
            "phone": phoneNumber,
            "identity_number": identityNumber,
            "purpose": "SESSION",
        ]
        return try await request(
            method: .post,
            path: "/emergency_verifications",
            body: body,
            options: RequestOptions(
                requiresAuthorization: false,
                requestID: .automatic,
                timeoutInterval: nil,
            ),
        )
    }
    
    func emergencyVerifications(
        id: String,
        code: String,
        sessionPublicKey: Ed25519PublicKey,
        registrationID: Int,
    ) async throws(HTTPClientError) -> Account {
        let body: [String: Any] = [
            "purpose": "SESSION",
            "platform": "iOS",
            "platform_version": Device.current.osVersion,
            "app_version": Bundle.main.shortVersionString,
            "package_name": Bundle.main.bundleIdentifier ?? "",
            "code": code,
            "session_secret": sessionPublicKey.rawRepresentation.base64EncodedString(),
            "registration_id": registrationID,
        ]
        return try await request(
            method: .post,
            path: "/emergency_verifications/\(id)",
            body: body,
            options: RequestOptions(
                requiresAuthorization: false,
                requestID: .automatic,
                timeoutInterval: nil,
            ),
        )
    }
    
}
