import Foundation
import MixinFoundation

extension WebSocketClient {
    
    struct OpenConnection: Sendable {
        
        let socket: URLSessionWebSocketTask
        
        private let sender = WebSocketRequestSender()
        private let heartbeat: WebSocketHeartbeat
        private let receiver: WebSocketReceiver
        
        init(socket: URLSessionWebSocketTask, client: WebSocketClient, logger: MixinLogger) {
            self.socket = socket
            heartbeat = WebSocketHeartbeat(socket: socket) { [weak client] error in
                logger.warning(
                    category: "WebSocketClient",
                    message: "Heartbeat failed",
                    metadata: ["error": "\(error)"],
                )
                await client?.didFail(error, for: socket)
            }
            receiver = WebSocketReceiver(socket: socket, logger: logger) { [weak client] message in
                await client?.didReceive(message, from: socket)
            } onFailure: { [weak client] error in
                if socket.closeCode == .invalid {
                    await client?.didFail(error, for: socket)
                } else {
                    let closeError = CloseError(code: socket.closeCode, reasonData: socket.closeReason)
                    await client?.didFail(closeError, for: socket)
                }
            }
        }
        
        func request(_ message: BlazeMessage, timeout: Duration) async throws(RequestError) -> BlazeMessage {
            try await sender.request(message, timeout: timeout) { [socket] frame in
                try await socket.send(.data(frame))
            }
        }
        
        func receive(_ message: BlazeMessage) -> Event? {
            let matchedRequest = sender.resolve(with: message)
            return Event(inbound: message, matchedRequest: matchedRequest)
        }
        
        func close(with code: URLSessionWebSocketTask.CloseCode?) {
            sender.close()
            heartbeat.stop()
            receiver.stop()
            if let code {
                socket.cancel(with: code, reason: nil)
            } else {
                socket.cancel()
            }
        }
        
    }
    
}
