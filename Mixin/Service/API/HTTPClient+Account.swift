import Foundation
import MixinClient

extension HTTPClient {
    
    func updateSession(
        notificationToken: String?,
        voipToken: String?,
        deviceCheckToken: String?,
    ) async throws(HTTPClientError) -> Account {
        var body: [String: Any] = [
            "platform": "iOS",
            "platform_version": Device.current.osVersion,
            "app_version": Bundle.main.shortVersionString,
        ]
        if let packageName = Bundle.main.bundleIdentifier {
            body["package_name"] = packageName
        }
        if let notificationToken {
            body["notification_token"] = notificationToken
        }
        if let voipToken {
            body["voip_token"] = voipToken
        }
        if let deviceCheckToken {
            body["device_check_token"] = deviceCheckToken
        }
        return try await request(
            method: .post,
            path: "/session",
            body: body,
            options: .default,
        )
    }
    
    func me(
        fullName: String?,
        biography: String?,
        avatarBase64: String?,
    ) async throws(HTTPClientError) -> Account {
        var body: [String: String] = [:]
        if let fullName {
            body["full_name"] = fullName
        }
        if let biography {
            body["biography"] = biography
        }
        if let avatarBase64 {
            body["avatar_base64"] = avatarBase64
        }
        return try await request(
            method: .post,
            path: "/me",
            body: body,
            options: .default,
        )
    }
    
    func updateProfile(fullName: String?, avatarBase64: String?) async throws(HTTPClientError) -> Account {
        var body: [String: String] = [:]
        body["full_name"] = fullName
        body["avatar_base64"] = avatarBase64
        return try await request(method: .post, path: "/me", body: body)
    }
    
    func updatePreference(_ preference: AccountPreference) async throws(HTTPClientError) -> Account {
        try await request(method: .post, path: "/me/preferences", body: preference)
    }
    
    func verifyPIN(
        encryptedPIN: String,
        timestamp: UInt64,
    ) async throws(HTTPClientError) {
        let body: [String: Any] = [
            "pin_base64": encryptedPIN,
            "timestamp": timestamp,
        ]
        let _: EmptyResponse = try await request(
            method: .post,
            path: "/pin/verify",
            body: body,
            options: .default,
        )
    }
    
    func recentIncorrectPINAttempts() async throws(HTTPClientError) -> [String] {
        struct Attempt: Decodable, Sendable {
            enum CodingKeys: String, CodingKey {
                case createdAt = "created_at"
            }
            
            let createdAt: String
        }
        let attempts: [Attempt] = try await request(
            method: .get,
            path: "/logs?category=PIN_INCORRECT&limit=5",
        )
        return attempts.map(\.createdAt)
    }
    
    func accountLogs(category: AccountLog.Category, offset: String?) async throws(HTTPClientError) -> [AccountLog] {
        var parameters: [String] = category == .incorrectPIN ? ["category=PIN_INCORRECT"] : []
        if let offset {
            parameters.append("offset=\(offset)")
        }
        let path = parameters.isEmpty ? "/logs" : "/logs?" + parameters.joined(separator: "&")
        return try await request(method: .get, path: path)
    }
    
    func exportSalt(
        encryptedPIN: String,
        publicKey: String,
        signature: String,
    ) async throws(HTTPClientError) -> Account {
        let body: [String: String] = [
            "pin_base64": encryptedPIN,
            "master_public_hex": publicKey,
            "master_signature_hex": signature,
        ]
        return try await request(
            method: .post,
            path: "/me/salt_export",
            body: body,
            options: .default,
        )
    }
    
    func requestPhoneVerification(
        phone: String,
        purpose: String,
        salt: String?,
        captchaParameters: [String: String]?,
    ) async throws(HTTPClientError) -> SessionVerificationResponse {
        var body = [
            "platform": "iOS",
            "platform_version": Device.current.osVersion,
            "app_version": Bundle.main.shortVersionString,
            "package_name": Bundle.main.bundleIdentifier ?? "",
            "phone": phone,
            "purpose": purpose,
        ]
        body["salt_base64"] = salt
        if let captchaParameters {
            body.merge(captchaParameters) { current, _ in current }
        }
        return try await request(method: .post, path: "/verifications", body: body)
    }
    
    func verifyPhoneNumber(
        verificationID: String,
        purpose: String,
        code: String,
        encryptedPIN: String,
        salt: String,
    ) async throws(HTTPClientError) -> Account {
        try await request(
            method: .post,
            path: "/verifications/\(verificationID)",
            body: ["purpose": purpose, "code": code, "pin": encryptedPIN, "salt_base64": salt],
        )
    }
    
    func verifyDeactivation(verificationID: String, code: String) async throws(HTTPClientError) {
        let _: EmptyResponse = try await request(
            method: .post,
            path: "/verifications/\(verificationID)",
            body: [
                "platform": "iOS",
                "platform_version": Device.current.osVersion,
                "app_version": Bundle.main.shortVersionString,
                "package_name": Bundle.main.bundleIdentifier ?? "",
                "purpose": "DEACTIVATION",
                "code": code,
            ],
        )
    }
    
    func deactivateAccount(verificationID: String?, encryptedPIN: String) async throws(HTTPClientError) {
        var body = ["pin_base64": encryptedPIN]
        body["verification_id"] = verificationID
        let _: EmptyResponse = try await request(method: .post, path: "/me/deactivate", body: body)
    }
    
    func logout(sessionID: String, encryptedPIN: String) async throws(HTTPClientError) {
        let _: EmptyResponse = try await request(
            method: .post,
            path: "/logout",
            body: ["session_id": sessionID, "pin_base64": encryptedPIN],
        )
    }
    
    func provisionDevice(id: String, secret: String, encryptedPIN: String) async throws(HTTPClientError) {
        let _: EmptyResponse = try await request(
            method: .post,
            path: "/provisionings/\(id)",
            body: ["pin_base64": encryptedPIN, "secret": secret],
        )
    }
    
}
