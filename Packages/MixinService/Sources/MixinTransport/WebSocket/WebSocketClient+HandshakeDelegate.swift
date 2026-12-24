import Foundation
import MixinFoundation

extension WebSocketClient {
    
    struct CloseError: Error {
        
        let code: URLSessionWebSocketTask.CloseCode
        let reason: String?
        
        init(code: URLSessionWebSocketTask.CloseCode, reasonData: Data?) {
            self.code = code
            if let reasonData, !reasonData.isEmpty {
                self.reason = String(data: reasonData, encoding: .utf8) ?? reasonData.base64EncodedString()
            } else {
                self.reason = nil
            }
        }
        
        func log(to logger: MixinLogger) {
            var metadata = [
                "code": "\(code.rawValue)",
            ]
            if let reason {
                metadata["reason"] = reason
            }
            switch code {
            case .policyViolation, .protocolError:
                logger.error(
                    category: "WebSocketClient",
                    message: "Server closed an established connection for a policy or protocol error.",
                    metadata: metadata,
                )
            case .normalClosure, .goingAway:
                logger.info(
                    category: "WebSocketClient",
                    message: "Connection closed by remote",
                    metadata: metadata,
                )
            default:
                logger.error(
                    category: "WebSocketClient",
                    message: "Connection closed by remote",
                    metadata: metadata,
                )
            }
        }
        
    }
    
    final class HandshakeDelegate: NSObject, URLSessionWebSocketDelegate {
        
        private enum Callback: Sendable {
            case opened(URLSessionWebSocketTask)
            case failed(URLSessionWebSocketTask, any Error)
        }
        
        private let signingTime: Date
        private let subprotocolName: String
        private let events: AsyncStream<Callback>.Continuation
        
        init(
            signingTime: Date,
            subprotocolName: String,
            client: WebSocketClient,
        ) {
            self.signingTime = signingTime
            self.subprotocolName = subprotocolName
            let (stream, continuation) = AsyncStream<Callback>.makeStream()
            self.events = continuation
            super.init()
            Task { [weak client] in
                for await callback in stream {
                    switch callback {
                    case let .opened(socket):
                        await client?.didOpen(socket)
                    case let .failed(socket, error):
                        await client?.didFail(error, for: socket)
                    }
                }
            }
        }
        
        deinit {
            events.finish()
        }
        
        func urlSession(
            _ session: URLSession,
            webSocketTask: URLSessionWebSocketTask,
            didOpenWithProtocol negotiatedProtocol: String?,
        ) {
            let response = webSocketTask.response as? HTTPURLResponse
            if let negotiatedProtocol, negotiatedProtocol != subprotocolName {
                events.yield(.failed(webSocketTask, ConnectionError.unexpectedSubprotocol(negotiatedProtocol)))
            } else if let failure = TransportAuthValidator.evaluate(
                requestTime: signingTime,
                responseTime: Date(),
                xServerTime: response?.value(forHTTPHeaderField: "X-Server-Time"),
            ) {
                events.yield(.failed(webSocketTask, ConnectionError.authentication(failure)))
            } else {
                events.yield(.opened(webSocketTask))
            }
        }
        
        func urlSession(
            _ session: URLSession,
            webSocketTask: URLSessionWebSocketTask,
            didCloseWith closeCode: URLSessionWebSocketTask.CloseCode,
            reason: Data?,
        ) {
            let error = CloseError(code: closeCode, reasonData: reason)
            events.yield(.failed(webSocketTask, error))
        }
        
        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            didCompleteWithError error: (any Error)?,
        ) {
            defer {
                events.finish()
            }
            guard let socket = task as? URLSessionWebSocketTask else {
                return
            }
            let failure: any Error
            if let error = error as? URLError, error.code == .cancelled {
                failure = CancellationError()
            } else if let response = task.response as? HTTPURLResponse, response.statusCode == 401 {
                let cause = TransportAuthValidator.evaluate(
                    requestTime: signingTime,
                    responseTime: Date(),
                    xServerTime: response.value(forHTTPHeaderField: "X-Server-Time"),
                )
                failure = ConnectionError.authentication(cause ?? .invalidAuthorization)
            } else if let response = task.response as? HTTPURLResponse, response.statusCode != 101 {
                failure = ConnectionError.handshakeRejected(statusCode: response.statusCode)
            } else {
                failure = error ?? URLError(.networkConnectionLost)
            }
            events.yield(.failed(socket, failure))
        }
        
        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping @Sendable (URLRequest?) -> Void,
        ) {
            completionHandler(nil)
        }
        
    }
    
}
