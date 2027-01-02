import Foundation

extension MixinClient {
    
    public nonisolated var webRTCLogURL: URL {
        container.webRTCLogURL(identityNumber: identityNumber)
    }
    
    public func senderKeyPublic(
        conversationID: String,
        userID: String,
        sessionID: String?,
    ) async throws(MixinClientError) -> Data? {
        do {
            return try await withInFlightStorageOperation { runtime in
                try await runtime.signalEngine.getSenderKeyPublic(
                    groupID: conversationID,
                    userID: userID,
                    sessionID: sessionID,
                )
            }
        } catch let error as MixinClientError {
            throw error
        } catch let error as SignalProtocolError {
            if MessagingEngineError.isLifecycleInterruption(error) {
                throw .lifecycleInterrupted
            }
            throw .crypto(error)
        } catch {
            throw Self.mapCallError(error)
        }
    }
    
    public func enqueueWebRTCSignal(
        _ request: WebRTCSignalRequest,
    ) async throws(MixinClientError) {
        do {
            try await withInFlightStorageOperation { runtime in
                try await runtime.messaging.enqueueWebRTCSignal(request)
            }
        } catch {
            throw Self.mapCallError(error)
        }
    }
    
    public func sendKrakenRequest(
        _ request: KrakenRequest,
        timeout: Duration,
    ) async throws(MixinClientError) -> BlazeMessageData {
        do {
            let runtime = try await waitForActiveRuntime()
            try Task.checkCancellation()
            return try await runtime.messaging.sendKrakenRequest(request, timeout: timeout)
        } catch {
            throw Self.mapCallError(error)
        }
    }
    
    public func listKrakenPeers(
        conversationID: String,
        timeout: Duration,
    ) async throws(MixinClientError) -> [KrakenPeer] {
        do {
            let runtime = try await waitForActiveRuntime()
            try Task.checkCancellation()
            return try await runtime.messaging.listKrakenPeers(
                conversationID: conversationID,
                timeout: timeout,
            )
        } catch {
            throw Self.mapCallError(error)
        }
    }
    
    public func turnServers() async throws(MixinClientError) -> [TURNServerResponse] {
        do {
            let runtime = try await waitForActiveRuntime()
            try Task.checkCancellation()
            return try await runtime.messaging.turnServers()
        } catch {
            throw Self.mapCallError(error)
        }
    }
    
    public func drainPendingCallSignals(
        callTimeout: TimeInterval,
        now: Date,
    ) async throws(MixinClientError) -> [IncomingCallSignal] {
        do {
            return try await withInFlightStorageOperation { runtime in
                try await runtime.messaging.drainPendingCallSignals(
                    callTimeout: callTimeout,
                    now: now,
                )
            }
        } catch {
            throw Self.mapCallError(error)
        }
    }
    
    @discardableResult
    public func recordCallHistoryMessage(
        _ draft: LocalCallHistoryDraft,
    ) async throws(MixinClientError) -> Message? {
        do {
            return try await withInFlightStorageOperation { runtime in
                try await runtime.messaging.recordCallHistoryMessage(draft)
            }
        } catch {
            throw Self.mapCallError(error)
        }
    }
    
    public func ensureSenderKeysDistributed(
        conversationID: String,
        deadline: ContinuousClock.Instant?,
    ) async throws(MixinClientError) {
        do {
            let runtime = try await waitForActiveRuntime()
            try Task.checkCancellation()
            try await runtime.messaging.ensureSenderKeysDistributed(
                conversationID: conversationID,
                deadline: deadline,
            )
        } catch {
            throw Self.mapCallError(error)
        }
    }
    
    public func requestResendSenderKey(
        conversationID: String,
        recipientID: String,
        messageID: String?,
        sessionID: String?,
    ) async throws(MixinClientError) {
        do {
            let runtime = try await waitForActiveRuntime()
            try Task.checkCancellation()
            try await runtime.messaging.requestResendSenderKey(
                conversationID: conversationID,
                recipientID: recipientID,
                messageID: messageID,
                sessionID: sessionID,
            )
        } catch {
            throw Self.mapCallError(error)
        }
    }
    
    private static func mapCallError(_ error: any Error) -> MixinClientError {
        if let clientError = error as? MixinClientError {
            return clientError
        }
        if let messagingError = error as? MessagingEngineError {
            return MessagingEngineError.isLifecycleInterruption(messagingError)
                ? .lifecycleInterrupted
                : .messaging(messagingError)
        }
        if let storageError = error as? StorageError {
            return MixinClientError(storageError)
        }
        if let httpError = error as? HTTPClient.HTTPClientError {
            return MessagingEngineError.isLifecycleInterruption(httpError)
                ? .lifecycleInterrupted
                : .http(httpError)
        }
        if let authError = error as? AuthError {
            return MixinClientError(authError)
        }
        if MixinClientError.isLifecycleInterruption(error) {
            return .lifecycleInterrupted
        }
        return .messaging(MessagingEngineError.map(error))
    }
    
}
