import Foundation
import MixinClient

extension HTTPClient {
    
    func tipEphemerals() async throws(HTTPClientError) -> [TIPEphemeral] {
        try await request(
            method: .get,
            path: "/tip/ephemerals",
            body: nil,
            options: .default,
        )
    }
    
    func updateTIPEphemeral(
        deviceID: String,
        base64URLEncoded ephemeral: String,
    ) async throws(HTTPClientError) {
        let parameters = [
            "device_id": deviceID,
            "seed_base64": ephemeral,
        ]
        let _: EmptyResponse = try await request(
            method: .post,
            path: "/tip/ephemerals",
            body: parameters,
            options: .default,
        )
    }
    
    func tipIdentity() async throws(HTTPClientError) -> TIPIdentity {
        try await request(
            method: .get,
            path: "/tip/identity",
            body: nil,
            options: .default,
        )
    }
    
    func readTIPSecret(request: TIPSecretReadRequest) async throws(HTTPClientError) -> TIPSecretReadResponse {
        try await self.request(
            method: .post,
            path: "/tip/secret",
            body: request,
            options: .default,
        )
    }
    
    func updateTIPSecret(request: TIPSecretUpdateRequest) async throws(HTTPClientError) {
        let _: EmptyResponse = try await self.request(
            method: .post,
            path: "/tip/secret",
            body: request,
            options: .default,
        )
    }
    
    func updatePIN(request: PINRequest) async throws(HTTPClientError) -> Account {
        try await self.request(
            method: .post,
            path: "/pin/update",
            body: request,
            options: .default,
        )
    }
    
    func registerSafe(
        publicKey: String,
        signature: String,
        pin: String,
        salt: String,
        masterPublicKey: String,
        masterSignature: String,
    ) async throws(HTTPClientError) -> Account {
        let body = [
            "public_key": publicKey,
            "signature": signature,
            "pin_base64": pin,
            "salt_base64": salt,
            "master_public_hex": masterPublicKey,
            "master_signature_hex": masterSignature,
        ]
        return try await request(
            method: .post,
            path: "/safe/users",
            body: body,
            options: .default,
        )
    }
    
    func signTIP(
        path: String,
        requestID: UUID,
        request: TIPSignRequest,
    ) async throws(HTTPClientError) -> TIPSignResponse {
        try await requestTIPNode(
            path: path,
            body: request,
            requestID: .custom(requestID),
            timeoutInterval: 15,
        )
    }
    
    func watchTIP(
        path: String,
        request: TIPWatchRequest,
        timeoutInterval: TimeInterval,
    ) async throws(HTTPClientError) -> TIPWatchResponse {
        try await requestTIPNode(
            path: path,
            body: request,
            requestID: .automatic,
            timeoutInterval: timeoutInterval,
        )
    }
    
}
