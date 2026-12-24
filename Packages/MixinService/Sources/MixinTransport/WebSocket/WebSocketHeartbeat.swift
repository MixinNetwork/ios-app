import Foundation

final class WebSocketHeartbeat: Sendable {
    
    private let monitor: Task<Void, Never>
    
    init(
        socket: URLSessionWebSocketTask,
        onFailure: @escaping @Sendable (any Error) async -> Void,
    ) {
        let interval: Duration = .seconds(15)
        monitor = Task {
            let clock = ContinuousClock()
            var nextPing = clock.now + interval
            do {
                while !Task.isCancelled {
                    try await clock.sleep(until: nextPing)
                    try Task.checkCancellation()
                    nextPing = clock.now + interval
                    
                    let (pongs, pong) = AsyncThrowingStream<Void, any Error>.makeStream()
                    let timeout = Task { [nextPing] in
                        try await clock.sleep(until: nextPing)
                        pong.finish(throwing: URLError(.timedOut))
                    }
                    defer { timeout.cancel() }
                    
                    socket.sendPing { error in
                        if let error {
                            pong.finish(throwing: error)
                        } else {
                            pong.yield(())
                            pong.finish()
                        }
                    }
                    var iterator = pongs.makeAsyncIterator()
                    guard try await iterator.next() != nil else {
                        return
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
