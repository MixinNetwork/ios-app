import CryptoKit
import Foundation
import MixinClient

actor BotRequestSigner {
    
    struct Signature: Sendable, Equatable {
        let timestamp: String
        let signature: String
    }
    
    private let client: MixinClient
    
    private var inFlightPublicKeyTasks: [String: Task<Result<Data, BotAPIError>, Never>] = [:]
    
    init(client: MixinClient) {
        self.client = client
    }
    
    func sign(
        appID: String,
        reloadPublicKey: Bool,
        method: String,
        path: String,
        body: Data?,
    ) async throws(BotAPIError) -> Signature {
        let appPublicKey: Data
        if !reloadPublicKey, let cached = client.userDefaults.global[.appPublicKey][appID] {
            appPublicKey = cached
        } else if !reloadPublicKey, let existingTask = inFlightPublicKeyTasks[appID] {
            let result = await existingTask.value
            guard !Task.isCancelled else {
                throw .cancelled
            }
            appPublicKey = try result.get()
        } else {
            let client = self.client
            let task = Task<Result<Data, BotAPIError>, Never> {
                let sessions: [UserSessionResponse]
                do {
                    sessions = try await client.http.fetchSessions(userIDs: [appID])
                } catch let error as MixinClientError {
                    return .failure(.client(error))
                } catch is CancellationError {
                    return .failure(.cancelled)
                } catch let error as HTTPClient.HTTPClientError {
                    if error == .cancelled {
                        return .failure(.cancelled)
                    }
                    return .failure(.client(.http(error)))
                } catch {
                    return .failure(.signingFailed(error.localizedDescription))
                }
                guard let encoded = sessions.first?.publicKey else {
                    return .failure(.missingPublicKey(appID: appID))
                }
                guard let key = Data(base64URLEncoded: encoded) else {
                    return .failure(.invalidPublicKey(appID: appID))
                }
                client.userDefaults.global.setAppPublicKey(key, for: appID)
                return .success(key)
            }
            inFlightPublicKeyTasks[appID] = task
            defer {
                inFlightPublicKeyTasks.removeValue(forKey: appID)
            }
            let result = await task.value
            guard !Task.isCancelled else {
                throw .cancelled
            }
            appPublicKey = try result.get()
        }
        
        let sharedSecret: Data
        do {
            sharedSecret = try await client.sessionKeyAgreement(with: appPublicKey)
        } catch let error as MixinClientError {
            throw .client(error)
        } catch is CancellationError {
            throw .cancelled
        } catch {
            throw .signingFailed(error.localizedDescription)
        }
        
        let timestamp = String(Int64(Date().timeIntervalSince1970))
        var message = Data((timestamp + method + path).utf8)
        if let body {
            message.append(body)
        }
        let key = SymmetricKey(data: sharedSecret)
        let mac = HMAC<SHA256>.authenticationCode(for: message, using: key)
        var rawSignature = Data(client.userID.utf8)
        rawSignature.append(contentsOf: mac)
        
        return Signature(
            timestamp: timestamp,
            signature: rawSignature.base64RawURLEncodedString(),
        )
    }
    
}
