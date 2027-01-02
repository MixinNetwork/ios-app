import Foundation
import Network
import os

public final class NetworkPathMonitor: Sendable {
    
    public struct Status: Sendable, Equatable {
        
        public let isAvailable: Bool
        public let isWiFiOrEthernet: Bool
        
        public init(isAvailable: Bool, isWiFiOrEthernet: Bool) {
            self.isAvailable = isAvailable
            self.isWiFiOrEthernet = isWiFiOrEthernet
        }
        
    }
    
    private struct State {
        var monitor: NWPathMonitor?
        var lastStatus: Status?
    }
    
    private let queue = DispatchQueue(label: "one.mixin.service.NetworkPathMonitor")
    private let state = OSAllocatedUnfairLock(initialState: State())
    
    public var currentStatus: Status? {
        state.withLock { $0.lastStatus }
    }
    
    public init() {
    }
    
    deinit {
        stop()
    }
    
    /// Reports the initial availability and each subsequent change on a serial queue.
    /// Calling start while monitoring keeps the current handler.
    public func start(
        onAvailabilityChange: @escaping @Sendable (_ isAvailable: Bool) -> Void,
    ) {
        let lastAvailability = OSAllocatedUnfairLock<Bool?>(initialState: nil)
        start { status in
            let changed = lastAvailability.withLock { previous in
                guard previous != status.isAvailable else {
                    return false
                }
                previous = status.isAvailable
                return true
            }
            if changed {
                onAvailabilityChange(status.isAvailable)
            }
        }
    }
    
    public func start(
        onStatusChange: @escaping @Sendable (_ status: Status) -> Void,
    ) {
        state.withLock { state in
            guard state.monitor == nil else {
                return
            }
            let monitor = NWPathMonitor()
            state.monitor = monitor
            monitor.pathUpdateHandler = { [weak self, weak monitor] path in
                guard let self, let monitor else {
                    return
                }
                let isAvailable = path.status == .satisfied
                let isWiFiOrEthernet = isAvailable
                    && (path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet))
                let status = Status(
                    isAvailable: isAvailable,
                    isWiFiOrEthernet: isWiFiOrEthernet,
                )
                let changed = self.state.withLock { state in
                    guard state.monitor === monitor, state.lastStatus != status else {
                        return false
                    }
                    state.lastStatus = status
                    return true
                }
                if changed {
                    onStatusChange(status)
                }
            }
            monitor.start(queue: queue)
        }
    }
    
    public func stop() {
        state.withLock { state in
            state.monitor?.cancel()
            state = State()
        }
    }
    
}
