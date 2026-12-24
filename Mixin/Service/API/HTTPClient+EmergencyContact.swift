import MixinClient

extension HTTPClient {
    
    func createEmergencyContactVerification(
        identityNumber: String,
    ) async throws(HTTPClientError) -> EmergencyVerificationResponse {
        try await request(
            method: .post,
            path: "/emergency_verifications",
            body: [
                "identity_number": identityNumber,
                "purpose": "CONTACT",
            ],
            options: .default,
        )
    }
    
    func verifyEmergencyContact(
        verificationID: String,
        code: String,
        encryptedPIN: String,
    ) async throws(HTTPClientError) -> Account {
        try await request(
            method: .post,
            path: "/emergency_verifications/\(verificationID)",
            body: [
                "pin_base64": encryptedPIN,
                "code": code,
                "purpose": "CONTACT",
            ],
            options: .default,
        )
    }
    
    func emergencyContact(encryptedPIN: String) async throws(HTTPClientError) -> UserResponse {
        try await request(method: .post, path: "/emergency_contact", body: ["pin_base64": encryptedPIN])
    }
    
    func removeEmergencyContact(encryptedPIN: String) async throws(HTTPClientError) -> Account {
        try await request(method: .post, path: "/emergency_contact/delete", body: ["pin_base64": encryptedPIN])
    }
    
}
