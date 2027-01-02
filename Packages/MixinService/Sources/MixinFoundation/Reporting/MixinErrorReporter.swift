import Dispatch

public struct MixinErrorReporter: Sendable {
    
    private let delivery: @Sendable (any Error) -> Void
    private let queue = DispatchQueue(label: "one.mixin.service.error-reporting", qos: .utility)
    
    /// Delivery runs on a background queue and must work without an App Group lease.
    public init(delivery: @escaping @Sendable (any Error) -> Void) {
        self.delivery = delivery
    }
    
    public func report(error: any Error) {
        queue.async { [delivery] in
            delivery(error)
        }
    }
    
}
