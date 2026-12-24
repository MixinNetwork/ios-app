import Foundation
#if canImport(UIKit)
import UIKit
#endif

enum WebSocketReconnectMonitor {
    
    enum Event: Sendable {
        case networkRestored
        case enteredForeground
        case hostChanged(index: Int)
    }
    
    static func observe(
        hostRouter: HostRouter,
        onEvent: @escaping @Sendable (Event) async -> Void,
    ) async {
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                let monitor = NetworkPathMonitor()
                let (availability, continuation) = AsyncStream<Bool>.makeStream()
                monitor.start { continuation.yield($0) }
                defer {
                    monitor.stop()
                    continuation.finish()
                }
                var previous: Bool?
                for await available in availability {
                    if previous == false && available {
                        await onEvent(.networkRestored)
                    }
                    previous = available
                }
            }
            group.addTask {
                for await index in await hostRouter.routeIndices() {
                    await onEvent(.hostChanged(index: index))
                }
            }
            #if canImport(UIKit)
            group.addTask {
                let foreground = UIApplication.willEnterForegroundNotification
                for await _ in NotificationCenter.default.notifications(named: foreground) {
                    await onEvent(.enteredForeground)
                }
            }
            #endif
        }
    }
    
}
