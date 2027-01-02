import CryptoKit
import Foundation
import MixinFoundation

public struct RequestSigner: Sendable {
    
    public struct SignedHeaders: Sendable, Equatable {
        
        public let authorization: String
        public let requestID: String
        
        public var headerFields: [String: String] {
            [
                "Authorization": authorization,
                "X-Request-Id": requestID,
            ]
        }
        
    }
    
    struct JWTClaims: Sendable, Equatable, Encodable {
        let uid: String
        let sid: String
        let iat: UInt64
        let exp: UInt64
        let jti: String
        let sig: String
        let scp: String = "FULL"
    }
    
    public let userID: String
    public let sessionID: String
    package let privateKey: Ed25519PrivateKey
    
    private let tokenLifetime: TimeInterval = 5 * .minute
    private let edDSAHeader = Data(#"{"alg":"EdDSA","typ":"JWT"}"#.utf8).base64RawURLEncodedString()
    
    public init(
        userID: String,
        sessionID: String,
        privateKey: Ed25519PrivateKey,
    ) {
        self.userID = userID
        self.sessionID = sessionID
        self.privateKey = privateKey
    }
    
    public func signHeaders(
        for request: URLRequest,
        requestID: String,
        issuedAt: Date,
    ) throws(AuthError) -> SignedHeaders {
        guard
            let url = request.url,
            let components = URLComponents(url: url, resolvingAgainstBaseURL: true),
            var uri = components.string
        else {
            throw .invalidRequestURL
        }
        if let range = components.rangeOfHost {
            uri.removeSubrange(range)
        }
        if let range = components.rangeOfScheme {
            uri.removeSubrange(range)
        }
        if uri.hasPrefix("://") {
            let start = uri.startIndex
            let end = uri.index(uri.startIndex, offsetBy: 2)
            uri.removeSubrange(start...end)
        }
        let method = request.httpMethod ?? "GET"
        let token = try signToken(
            method: method,
            pathAndQuery: uri,
            body: request.httpBody,
            requestID: requestID,
            issuedAt: issuedAt,
        )
        return SignedHeaders(
            authorization: "Bearer " + token,
            requestID: requestID,
        )
    }
    
    private func signToken(
        method: String,
        pathAndQuery: String,
        body: Data?,
        requestID: String,
        issuedAt: Date,
    ) throws(AuthError) -> String {
        let normalizedURI = pathAndQuery.hasPrefix("/") ? pathAndQuery : "/" + pathAndQuery
        var digestInput = Data(method.utf8)
        digestInput.append(contentsOf: normalizedURI.utf8)
        if let body, !body.isEmpty {
            digestInput.append(body)
        }
        let digest = SHA256.hash(data: digestInput)
        let claims = JWTClaims(
            uid: userID,
            sid: sessionID,
            iat: UInt64(issuedAt.timeIntervalSince1970),
            exp: UInt64(issuedAt.addingTimeInterval(tokenLifetime).timeIntervalSince1970),
            jti: requestID,
            sig: digest.hexEncodedString(),
        )
        let payloadData: Data
        do {
            payloadData = try JSONEncoder.default.encode(claims)
        } catch {
            throw .signingFailed
        }
        let headerAndPayload = edDSAHeader + "." + payloadData.base64RawURLEncodedString()
        let signature: Data
        do {
            signature = try privateKey.signature(for: Data(headerAndPayload.utf8))
        } catch {
            throw .signingFailed
        }
        return headerAndPayload + "." + signature.base64RawURLEncodedString()
    }
    
}
