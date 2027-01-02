import Foundation
import MixinClient

extension HTTPClient {
    
    func multisig(id: String) async throws(HTTPClientError) -> SafeMultisigResponse {
        try await request(method: .get, path: "/safe/multisigs/\(id)")
    }
    
    func signMultisig(id: String, transaction: TransactionRequest) async throws(HTTPClientError) {
        let _: EmptyResponse = try await request(method: .post, path: "/safe/multisigs/\(id)/sign", body: transaction)
    }
    
    func revokeMultisig(id: String) async throws(HTTPClientError) {
        let _: EmptyResponse = try await request(method: .post, path: "/safe/multisigs/\(id)/revoke")
    }
    
    func ghostKeys(requests: [GhostKeyRequest]) async throws(HTTPClientError) -> [GhostKey] {
        try await request(method: .post, path: "/safe/keys", body: requests)
    }
    
    func transaction(id: String) async throws(HTTPClientError) -> TransactionResponse {
        try await request(method: .get, path: "/safe/transactions/" + id)
    }
    
    func transactions(ids: [String]) async throws(HTTPClientError) -> [TransactionResponse] {
        try await request(method: .post, path: "/safe/transactions/fetch", body: ids)
    }
    
    func requestTransaction(
        requests: [TransactionRequest],
    ) async throws(HTTPClientError) -> [RequestTransactionResponse] {
        try await request(method: .post, path: "/safe/transaction/requests", body: requests)
    }
    
    @discardableResult
    func postTransaction(
        requests: [TransactionRequest],
    ) async throws(HTTPClientError) -> [TransactionResponse] {
        try await request(method: .post, path: "/safe/transactions", body: requests)
    }
    
    /// Returns the subset already accepted when an invoice was only partially broadcast.
    func broadcast(
        requests: [TransactionRequest],
        checking requestIDs: [String],
    ) async throws -> Set<String>? {
        var attempts = 0
        while true {
            try Task.checkCancellation()
            do {
                try await postTransaction(requests: requests)
                return nil
            } catch {
                switch error {
                case .response(.internalServerError),
                     .invalidResponse,
                     .unacceptableStatusCode,
                     .transportFailed(URLError.badServerResponse.rawValue, _):
                    attempts += 1
                    guard attempts < 20 else {
                        throw error
                    }
                    do {
                        if requestIDs.count == 1, let id = requestIDs.first {
                            _ = try await transaction(id: id)
                            return nil
                        }
                        let accepted = try await transactions(ids: requestIDs)
                        let acceptedIDs = Set(accepted.map(\.requestID))
                        if acceptedIDs == Set(requestIDs) {
                            return nil
                        } else if acceptedIDs.isEmpty {
                            // Nothing accepted; retry with the exact same signed requests.
                        } else {
                            return acceptedIDs
                        }
                    } catch {
                        // Remote state is unknown; retry with the exact same signed requests.
                    }
                    try await Task.sleep(for: .milliseconds(500))
                default:
                    throw error
                }
            }
        }
    }
    
}

extension MixinClient {
    
    /// Broadcasts already-persisted raw transactions across background interruptions.
    ///
    /// If background teardown interrupts the request after local outputs are signed,
    /// `self.http` parks until foreground access resumes and verifies server state with
    /// the same request IDs before retrying the exact same signed request.
    func broadcast(
        requests: [TransactionRequest],
        checking requestIDs: [String],
    ) async throws -> Set<String>? {
        var checkServerBeforeBroadcast = false
        while true {
            try Task.checkCancellation()
            var activeHTTP: HTTPClient?
            do {
                let http = try await self.http
                activeHTTP = http
                if checkServerBeforeBroadcast {
                    if requestIDs.count == 1, let id = requestIDs.first {
                        do {
                            _ = try await http.transaction(id: id)
                            return nil
                        } catch HTTPClient.HTTPClientError.response(.notFound) {
                            // Not accepted yet; continue to broadcast the exact same signed request.
                        }
                    } else {
                        let accepted = try await http.transactions(ids: requestIDs)
                        let acceptedIDs = Set(accepted.map(\.requestID))
                        if acceptedIDs == Set(requestIDs) {
                            return nil
                        } else if !acceptedIDs.isEmpty {
                            return acceptedIDs
                        }
                    }
                }
                return try await http.broadcast(requests: requests, checking: requestIDs)
            } catch {
                if Task.isCancelled || error is CancellationError {
                    throw error
                }
                if let clientError = error as? MixinClientError {
                    switch clientError {
                    case .clientInvalidated, .requiresUpdate:
                        throw error
                    default:
                        break
                    }
                }
                let isServerBusinessError: Bool = switch error {
                case let HTTPClient.HTTPClientError.response(apiError):
                    apiError != .internalServerError
                default:
                    false
                }
                guard !isServerBusinessError,
                      MixinClientError.isLifecycleInterruption(error) || activeHTTP?.isActive == false
                else {
                    throw error
                }
                checkServerBeforeBroadcast = true
                logs.general.warning(
                    category: "Transfer",
                    message: "Broadcast interrupted by lifecycle, waiting for resume: \(error)",
                )
            }
        }
    }
    
}
