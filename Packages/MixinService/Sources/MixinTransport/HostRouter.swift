import Foundation
import MixinFoundation

public actor HostRouter {
    
    public struct HostPair: Sendable, Equatable {
        public let webSocket: String
        public let http: String
    }
    
    public let pairs: [HostPair] = [
        HostPair(
            webSocket: "mixin-blaze.zeromesh.net",
            http: "mixin-api.zeromesh.net",
        ),
        HostPair(
            webSocket: "blaze.mixin.one",
            http: "api.mixin.one",
        ),
    ]
    
    private let userDefaults: AppGroupUserDefaults
    
    private var routeSubscribers: [UUID: AsyncStream<Int>.Continuation] = [:]
    private var currentIndex: Int
    
    private var currentPairIndex: Int {
        currentIndex % pairs.count
    }
    
    public init(userDefaults: AppGroupUserDefaults) {
        self.userDefaults = userDefaults
        let savedIndex = userDefaults.global[.serverIndex]
        let pairIndex = max(0, savedIndex) % pairs.count
        self.currentIndex = pairIndex
    }
    
    deinit {
        for subscriber in routeSubscribers.values {
            subscriber.finish()
        }
    }
    
    /// The current route generation, followed by actual host changes.
    func routeIndices() -> AsyncStream<Int> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<Int>.makeStream(bufferingPolicy: .bufferingNewest(1))
        setRouteSubscriber(continuation, for: id)
        continuation.yield(currentIndex)
        continuation.onTermination = { [weak self] _ in
            Task { await self?.setRouteSubscriber(nil, for: id) }
        }
        return stream
    }
    
    public var currentPair: HostPair {
        pairs[currentPairIndex]
    }
    
    public var currentRoute: (index: Int, pair: HostPair) {
        (currentIndex, currentPair)
    }
    
    public var currentHTTP: String {
        currentPair.http
    }
    
    public var currentWebSocket: String {
        currentPair.webSocket
    }
    
    @discardableResult
    public func toggle(failingIndex: Int) -> (index: Int, pair: HostPair) {
        guard failingIndex == currentIndex, currentIndex < Int.max else {
            return currentRoute
        }
        currentIndex += 1
        userDefaults.global[.serverIndex] = currentPairIndex
        for subscriber in routeSubscribers.values {
            subscriber.yield(currentIndex)
        }
        return currentRoute
    }
    
    private func setRouteSubscriber(_ subscriber: AsyncStream<Int>.Continuation?, for id: UUID) {
        routeSubscribers[id] = subscriber
    }
    
}
