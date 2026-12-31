import Foundation
import MixinAuth
import MixinFoundation

public actor WebSocketClient {
    
    public enum State: Sendable {
        case disconnected
        case connecting
        case connected
    }
    
    public enum ConnectionError: Error {
        case unexpectedSubprotocol(String)
        case authentication(TransportAuthValidator.Failure)
        case handshakeRejected(statusCode: Int)
    }
    
    public enum FatalEvent: Sendable, Equatable {
        case requiresUpdate
        case signingFailed(AuthError)
        case handshakeFailed(TransportAuthValidator.Failure)
    }
    
    public enum Event: Sendable, Equatable {
        
        case connected(generation: UInt64)
        case disconnected
        case message(BlazeMessage)
        case fatal(FatalEvent)
        
        init?(inbound message: BlazeMessage, matchedRequest: Bool) {
            if message.error == .requiresUpdate {
                self = .fatal(.requiresUpdate)
                return
            }
            guard message.error == nil, message.data != nil else {
                return nil
            }
            // Preserve unsolicited payloads from actions introduced by newer servers.
            let unknownPush = !matchedRequest && BlazeMessage.Action(rawValue: message.action) == nil
            guard message.isReceiveMessageAction || unknownPush else {
                return nil
            }
            self = .message(message)
        }
        
    }
    
    public enum RequestError: Error, Sendable, Equatable {
        case notConnected
        case framing(BlazeFramingError)
        case response(APIResponseError)
        case sendFailed(String)
        case timedOut
        case disconnected
        case cancelled
    }
    
    private enum WakeReason: String {
        case networkRestored
        case outgoingMessage
        case enteredForeground
        case hostChanged
    }
    
    public var state: State {
        switch lifecycle?.phase {
        case .closed, nil: .disconnected
        case .waitingToReconnect, .preparing, .opening: .connecting
        case .open: .connected
        }
    }
    
    public var currentConnectionGeneration: UInt64? {
        switch lifecycle?.phase {
        case .open:
            connectionGeneration
        case .waitingToReconnect, .preparing, .opening, .closed, nil:
            nil
        }
    }
    
    package nonisolated var sessionPrivateKey: Ed25519PrivateKey {
        signer.privateKey
    }
    
    private let hostRouter: HostRouter
    private let signer: RequestSigner
    private let clientHeaders: ClientHeaders
    private let process: ProcessProfile
    private let logger: MixinLogger
    private let session: URLSession
    
    private var lifecycle: Lifecycle?
    private var stopReason: any Error = CancellationError()
    private var connectionWaiters: [UUID: CheckedContinuation<Void, any Error>] = [:]
    private var connectionGeneration: UInt64 = 0
    private var eventSubscribers: [UUID: AsyncStream<Event>.Continuation] = [:]
    
    public init(
        deviceID: String,
        hostRouter: HostRouter,
        signer: RequestSigner,
        process: ProcessProfile,
        logger: MixinLogger,
    ) {
        self.process = process
        self.hostRouter = hostRouter
        self.signer = signer
        self.clientHeaders = ClientHeaders(deviceID: deviceID)
        self.logger = logger
        
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        self.session = URLSession(configuration: configuration)
    }
    
    deinit {
        session.invalidateAndCancel()
        for subscriber in eventSubscribers.values {
            subscriber.finish()
        }
    }
    
    /// Opens the connection and keeps it open with the process's reconnect policy, until `stop()` is
    /// called, a non-retryable failure occurs, or the retry budget is exhausted.
    ///
    /// Does nothing if already started.
    public func start() {
        guard lifecycle == nil else {
            return
        }
        let id = UUID()
        let lifecycle = Lifecycle(
            id: id,
            process: process,
            phase: prepareAttempt(lifecycleID: id),
        )
        self.lifecycle = lifecycle
        if process == .mainApp {
            lifecycle.reconnectMonitor = Task { [weak self, hostRouter] in
                await WebSocketReconnectMonitor.observe(hostRouter: hostRouter) { [weak self] event in
                    await self?.perform { client in
                        guard let lifecycle = client.lifecycle, lifecycle.id == id else {
                            return
                        }
                        switch event {
                        case let .hostChanged(index):
                            lifecycle.observedRouteIndex = index
                            guard lifecycle.hostChangedSinceAttempt else {
                                return
                            }
                            client.wake(for: .hostChanged, lifecycleID: id)
                        case .networkRestored:
                            client.wake(for: .networkRestored, lifecycleID: id)
                        case .enteredForeground:
                            client.wake(for: .enteredForeground, lifecycleID: id)
                        }
                    }
                }
            }
        }
        startExtensionDeadlineIfNeeded(for: lifecycle)
    }
    
    public func stop() {
        guard let lifecycle else {
            return
        }
        endConnection(lifecycleID: lifecycle.id, error: CancellationError())
    }
    
    /// Returns once the connection is open. Cancelling the caller only cancels its wait.
    ///
    /// Throws the reason if the connection stops, or has stopped already. The reason is
    /// `CancellationError` after `stop()`, or if `start()` was never called.
    public func waitUntilConnected() async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (waiter: CheckedContinuation<Void, any Error>) in
                guard !Task.isCancelled else {
                    waiter.resume(throwing: CancellationError())
                    return
                }
                switch lifecycle?.phase {
                case .open:
                    waiter.resume()
                case .waitingToReconnect, .preparing, .opening, .closed:
                    connectionWaiters[id] = waiter
                case nil:
                    waiter.resume(throwing: stopReason)
                }
            }
        } onCancel: {
            Task {
                await self.perform { client in
                    client.connectionWaiters.removeValue(forKey: id)?.resume(throwing: CancellationError())
                }
            }
        }
    }
    
    /// Signals that a new user-initiated outgoing message is ready to send.
    ///
    /// Resets the reconnect backoff and retries immediately if waiting to reconnect.
    /// Avoid calling this from automated retry loops so server backoff is preserved.
    public func wakeForOutgoingMessage() {
        guard let lifecycle else {
            return
        }
        wake(for: .outgoingMessage, lifecycleID: lifecycle.id)
    }
    
    /// Sends a Blaze RPC message over the active WebSocket connection using a fresh outer request ID
    /// for each attempt and awaits the matching response.
    public func request(
        _ message: BlazeMessage,
        timeout: Duration,
    ) async throws(RequestError) -> BlazeMessage {
        guard !Task.isCancelled else {
            throw .cancelled
        }
        guard case let .open(connection) = lifecycle?.phase else {
            throw .notConnected
        }
        return try await connection.request(message, timeout: timeout)
    }
    
    private func teardownOpenConnection(
        for lifecycle: Lifecycle,
        closeCode: URLSessionWebSocketTask.CloseCode?,
    ) {
        guard case let .open(connection) = lifecycle.phase else {
            return
        }
        lifecycle.phase = .closed
        connection.close(with: closeCode)
        emitEvent(.disconnected)
    }
    
    private func endConnection(lifecycleID id: UUID, error: any Error) {
        guard let lifecycle, lifecycle.id == id else {
            return
        }
        teardownOpenConnection(for: lifecycle, closeCode: .normalClosure)
        self.lifecycle = nil
        lifecycle.cancelTasks()
        stopReason = error
        resumeConnectionWaiters(with: .failure(error))
        logger.info(category: "WebSocketClient", message: "Connection stopped")
    }
    
    private func resumeConnectionWaiters(with result: Result<Void, any Error>) {
        let waiters = connectionWaiters.values
        connectionWaiters.removeAll()
        for waiter in waiters {
            waiter.resume(with: result)
        }
    }
    
    private func prepareAttempt(lifecycleID id: UUID) -> Phase {
        let attemptID = UUID()
        let task = Task { [weak self, hostRouter] in
            let route = await hostRouter.currentRoute
            await self?.perform { client in
                guard !Task.isCancelled, let lifecycle = client.lifecycle, lifecycle.id == id else {
                    return
                }
                guard case let .preparing(currentAttemptID, _) = lifecycle.phase, currentAttemptID == attemptID else {
                    return
                }
                lifecycle.attemptRouteIndex = route.index
                let host = route.pair.webSocket
                guard let url = URL(string: "wss://" + host + "/") else {
                    client.endConnection(lifecycleID: lifecycle.id, error: URLError(.badURL))
                    return
                }
                let requestID = UUID().uuidString.lowercased()
                let subprotocolName = client.process.isAppExtension ? "Mixin-Notification-Extension-1" : "Mixin-Blaze-1"
                client.logger.info(
                    category: "WebSocketClient",
                    message: "Opening connection",
                    metadata: [
                        "host": host,
                        "requestID": requestID,
                        "subprotocol": subprotocolName,
                    ],
                )
                var request = URLRequest(url: url)
                request.timeoutInterval = lifecycle.policy.handshakeTimeout
                client.clientHeaders.apply(to: &request)
                request.setValue(subprotocolName, forHTTPHeaderField: "Sec-WebSocket-Protocol")
                let signingTime = Date()
                let headers: RequestSigner.SignedHeaders
                do throws(AuthError) {
                    headers = try client.signer.signHeaders(
                        for: request,
                        requestID: requestID,
                        issuedAt: signingTime,
                    )
                } catch {
                    client.emitEvent(.fatal(.signingFailed(error)))
                    client.endConnection(lifecycleID: lifecycle.id, error: error)
                    return
                }
                for (field, value) in headers.headerFields {
                    request.setValue(value, forHTTPHeaderField: field)
                }
                
                let socket = client.session.webSocketTask(with: request)
                // An oversized message would close the connection every time the server redelivers it.
                socket.maximumMessageSize = .max
                socket.delegate = HandshakeDelegate(
                    signingTime: signingTime,
                    subprotocolName: subprotocolName,
                    client: client,
                )
                lifecycle.phase = .opening(socket)
                socket.resume()
            }
        }
        return .preparing(id: attemptID, task: task)
    }
    
    func didOpen(_ socket: URLSessionWebSocketTask) {
        guard let lifecycle, case let .opening(current) = lifecycle.phase, current === socket else {
            return
        }
        lifecycle.phase = .open(OpenConnection(socket: socket, client: self, logger: logger))
        lifecycle.extensionDeadline?.cancel()
        lifecycle.extensionDeadline = nil
        lifecycle.policy.didConnect()
        connectionGeneration += 1
        logger.info(category: "WebSocketClient", message: "Connection opened")
        resumeConnectionWaiters(with: .success(()))
        emitEvent(.connected(generation: connectionGeneration))
    }
    
    func didReceive(_ message: BlazeMessage, from socket: URLSessionWebSocketTask) {
        guard case let .open(connection) = lifecycle?.phase, connection.socket === socket else {
            return
        }
        if let event = connection.receive(message) {
            emitEvent(event)
        }
    }
    
    func didFail(_ error: any Error, for socket: URLSessionWebSocketTask) {
        guard let lifecycle else {
            return
        }
        switch lifecycle.phase {
        case let .opening(current) where current === socket:
            socket.cancel()
            if case let ConnectionError.authentication(failure) = error {
                switch failure {
                case .clockSkewDetected, .internalServerError, .invalidAuthorization:
                    emitEvent(.fatal(.handshakeFailed(failure)))
                case .requestDispatchDelayed:
                    break
                }
            }
            logger.error(
                category: "WebSocketClient",
                message: "Connection opening failed",
                metadata: ["error": "\(error)"],
            )
        case let .open(connection) where connection.socket === socket:
            teardownOpenConnection(for: lifecycle, closeCode: nil)
            if let closeError = error as? CloseError {
                closeError.log(to: logger)
            } else if error is CancellationError {
                logger.info(
                    category: "WebSocketClient",
                    message: "Open connection cancelled",
                )
            } else {
                logger.error(
                    category: "WebSocketClient",
                    message: "Open connection failed",
                    metadata: [
                        "error": "\(error)",
                    ],
                )
            }
        default:
            return
        }
        reconnect(after: error, for: lifecycle)
    }
    
    private func reconnect(after error: any Error, for lifecycle: Lifecycle) {
        switch lifecycle.policy.didFail(error, hostChanged: lifecycle.hostChangedSinceAttempt) {
        case .stop:
            endConnection(lifecycleID: lifecycle.id, error: error)
        case .retryNow:
            lifecycle.phase = prepareAttempt(lifecycleID: lifecycle.id)
        case let .retryAfter(delay):
            startExtensionDeadlineIfNeeded(for: lifecycle)
            logger.info(
                category: "WebSocketClient",
                message: "Scheduling reconnect",
                metadata: ["delay": "\(delay)"],
            )
            let retryID = UUID()
            let retry = Task<Void, any Error> { [weak self, id = lifecycle.id] in
                try await Task.sleep(for: delay)
                await self?.perform { client in
                    guard let lifecycle = client.lifecycle, lifecycle.id == id, !Task.isCancelled else {
                        return
                    }
                    switch lifecycle.phase {
                    case let .waitingToReconnect(currentRetryID, _) where currentRetryID == retryID:
                        lifecycle.phase = client.prepareAttempt(lifecycleID: id)
                    case .waitingToReconnect, .preparing, .opening, .open, .closed:
                        return
                    }
                }
            }
            lifecycle.phase = .waitingToReconnect(id: retryID, task: retry)
        }
    }
    
    private func startExtensionDeadlineIfNeeded(for lifecycle: Lifecycle) {
        guard lifecycle.extensionDeadline == nil, let limit = lifecycle.policy.connectionTimeLimit else {
            return
        }
        lifecycle.extensionDeadline = Task { [weak self, id = lifecycle.id] in
            try await Task.sleep(for: limit)
            await self?.perform { client in
                guard let lifecycle = client.lifecycle, lifecycle.id == id, !Task.isCancelled else {
                    return
                }
                switch lifecycle.phase {
                case .waitingToReconnect, .preparing, .opening:
                    client.endConnection(lifecycleID: id, error: URLError(.timedOut))
                case .open, .closed:
                    return
                }
            }
        }
    }
    
    private func perform(_ body: @Sendable (isolated WebSocketClient) -> Void) {
        body(self)
    }
    
    private func wake(for reason: WakeReason, lifecycleID id: UUID) {
        guard let lifecycle, lifecycle.id == id else {
            return
        }
        let retryTask: Task<Void, any Error>?
        switch lifecycle.phase {
        case let .waitingToReconnect(_, retry):
            retryTask = retry
        case .preparing, .opening, .open, .closed:
            retryTask = nil
        }
        let decision = lifecycle.policy.didReceiveWake(isWaitingToReconnect: retryTask != nil)
        guard case .retryNow = decision, let retryTask else {
            return
        }
        logger.info(
            category: "WebSocketClient",
            message: "Waking reconnect",
            metadata: ["reason": reason.rawValue],
        )
        retryTask.cancel()
        lifecycle.phase = prepareAttempt(lifecycleID: id)
    }
    
}

extension WebSocketClient {
    
    private enum Phase {
        case waitingToReconnect(id: UUID, task: Task<Void, any Error>)
        case preparing(id: UUID, task: Task<Void, Never>)
        case opening(URLSessionWebSocketTask)
        case open(OpenConnection)
        case closed
    }
    
    private final class Lifecycle {
        
        let id: UUID
        
        var phase: Phase
        var policy: WebSocketReconnectPolicy
        var reconnectMonitor: Task<Void, Never>?
        var extensionDeadline: Task<Void, any Error>?
        var attemptRouteIndex: Int?
        var observedRouteIndex: Int?
        
        var hostChangedSinceAttempt: Bool {
            guard let observedRouteIndex, let attemptRouteIndex else {
                return false
            }
            return observedRouteIndex > attemptRouteIndex
        }
        
        init(
            id: UUID,
            process: ProcessProfile,
            phase: Phase,
        ) {
            self.id = id
            self.policy = WebSocketReconnectPolicy(process: process)
            self.phase = phase
        }
        
        deinit {
            cancelTasks()
        }
        
        func cancelTasks() {
            reconnectMonitor?.cancel()
            extensionDeadline?.cancel()
            switch phase {
            case let .waitingToReconnect(_, retry):
                retry.cancel()
            case let .preparing(_, task):
                task.cancel()
            case let .open(connection):
                connection.close(with: .normalClosure)
            case let .opening(socket):
                socket.cancel()
            case .closed:
                break
            }
            phase = .closed
        }
        
    }
    
}

extension WebSocketClient {
    
    /// Streams connection transitions, inbound Blaze messages, and fatal events
    /// in strict FIFO order across the client's connection lifecycle.
    public func events() -> AsyncStream<Event> {
        let id = UUID()
        let (stream, continuation) = AsyncStream.makeStream(of: Event.self)
        setEventSubscriber(continuation, for: id)
        continuation.onTermination = { [weak self] _ in
            Task { await self?.setEventSubscriber(nil, for: id) }
        }
        return stream
    }
    
    private func setEventSubscriber(_ subscriber: AsyncStream<Event>.Continuation?, for id: UUID) {
        eventSubscribers[id] = subscriber
    }
    
    private func emitEvent(_ event: Event) {
        for subscriber in eventSubscribers.values {
            subscriber.yield(event)
        }
    }
    
}
