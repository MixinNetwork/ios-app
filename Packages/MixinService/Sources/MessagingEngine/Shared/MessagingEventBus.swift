import Foundation
import MixinTransport

actor MessagingEventBus {
    
    private let httpClient: HTTPClient
    
    private var subscribers: [UUID: AsyncStream<MessagingEvent>.Continuation] = [:]
    
    init(httpClient: HTTPClient) {
        self.httpClient = httpClient
    }
    
    deinit {
        for subscriber in subscribers.values {
            subscriber.finish()
        }
    }
    
    func events() async -> AsyncStream<MessagingEvent> {
        let id = UUID()
        let (stream, continuation) = AsyncStream.makeStream(of: MessagingEvent.self)
        subscribers[id] = continuation
        let fatalEvents = await httpClient.fatalEvents()
        let fatalEventTask = Task {
            for await event in fatalEvents {
                continuation.yield(.fatal(.http(event)))
            }
        }
        continuation.onTermination = { [weak self] _ in
            fatalEventTask.cancel()
            Task {
                await self?.removeSubscriber(id: id)
            }
        }
        return stream
    }
    
    func emit(_ event: MessagingEvent) {
        for subscriber in subscribers.values {
            subscriber.yield(event)
        }
    }
    
    private func removeSubscriber(id: UUID) {
        subscribers.removeValue(forKey: id)
    }
    
}
