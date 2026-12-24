import Foundation
import MixinFoundation

final class WebSocketReceiver: Sendable {
    
    private let monitor: Task<Void, Never>
    
    convenience init(
        socket: URLSessionWebSocketTask,
        logger: MixinLogger,
        onMessage: @escaping @Sendable (BlazeMessage) async -> Void,
        onFailure: @escaping @Sendable (any Error) async -> Void,
    ) {
        self.init(
            receive: {
                try await socket.receive()
            },
            logger: logger,
            onMessage: onMessage,
            onFailure: onFailure,
        )
    }
    
    init(
        receive: @escaping @Sendable () async throws -> URLSessionWebSocketTask.Message,
        logger: MixinLogger,
        onMessage: @escaping @Sendable (BlazeMessage) async -> Void,
        onFailure: @escaping @Sendable (any Error) async -> Void,
    ) {
        monitor = Task {
            do {
                while !Task.isCancelled {
                    let frame = try await receive()
                    try Task.checkCancellation()
                    switch frame {
                    case let .data(data):
                        let message: BlazeMessage
                        do throws(BlazeFramingError) {
                            message = try BlazeMessageFramer.decompressAndDecode(data)
                        } catch {
                            logger.error(
                                category: "WebSocketClient",
                                message: "Failed to decode BlazeMessage frame",
                                metadata: [
                                    "bytes": "\(data.count)",
                                    "error": "\(error)",
                                ],
                            )
                            continue
                        }
                        try Task.checkCancellation()
                        await onMessage(message)
                    case let .string(text):
                        logger.warning(
                            category: "WebSocketClient",
                            message: "Ignoring unexpected text frame",
                            metadata: [
                                "bytes": "\(text.utf8.count)",
                            ],
                        )
                    @unknown default:
                        logger.warning(
                            category: "WebSocketClient",
                            message: "Ignoring unknown WebSocket frame",
                        )
                    }
                }
            } catch {
                if !Task.isCancelled {
                    await onFailure(error)
                }
            }
        }
    }
    
    deinit {
        stop()
    }
    
    func stop() {
        monitor.cancel()
    }
    
}
