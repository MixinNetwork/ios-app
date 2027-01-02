import Foundation
import os
import UIKit

public enum AppLifecycleState: Sendable, Equatable {
    case active
    case inactive
    case background
}

public enum AppLifecycleEvent: Sendable {
    case willEnterForeground
    /// The background task is begun synchronously in the notification. End it once the app is ready for suspension.
    case didEnterBackground(AppLifecycleDriver.BackgroundTaskHandle)
    case protectedDataDidBecomeAvailable
}

public final class AppLifecycleDriver: Sendable {
    
    private final class NotificationToken: @unchecked Sendable {
        
        private let observer: any NSObjectProtocol
        
        init(observer: any NSObjectProtocol) {
            self.observer = observer
        }
        
        func remove() {
            NotificationCenter.default.removeObserver(observer)
        }
        
    }
    
    public final class BackgroundTaskHandle: Sendable {
        
        private enum State {
            case invalid
            case system(UIBackgroundTaskIdentifier)
            case custom(@Sendable () -> Void)
        }
        
        private let state: OSAllocatedUnfairLock<State>
        
        /// `false` if the system didn't grant any background time, or the task has ended.
        public var isValid: Bool {
            state.withLock { current in
                switch current {
                case .invalid:
                    false
                case .system, .custom:
                    true
                }
            }
        }
        
        fileprivate init() {
            self.state = OSAllocatedUnfairLock(initialState: .invalid)
        }
        
        package init(onEnd: @escaping @Sendable () -> Void) {
            self.state = OSAllocatedUnfairLock(initialState: .custom(onEnd))
        }
        
        deinit {
            end()
        }
        
        fileprivate func begin(with newIdentifier: UIBackgroundTaskIdentifier) {
            state.withLock { current in
                current = newIdentifier == .invalid ? .invalid : .system(newIdentifier)
            }
        }
        
        public func end() {
            let current: State = state.withLock { current in
                let existing = current
                current = .invalid
                return existing
            }
            switch current {
            case .invalid:
                return
            case let .system(identifier):
                if Thread.isMainThread {
                    MainActor.assumeIsolated {
                        UIApplication.shared.endBackgroundTask(identifier)
                    }
                } else {
                    Task { @MainActor in
                        UIApplication.shared.endBackgroundTask(identifier)
                    }
                }
            case let .custom(onEnd):
                onEnd()
            }
        }
        
    }
    
    public var initialApplicationState: AppLifecycleState {
        get async {
            await MainActor.run {
                switch UIApplication.shared.applicationState {
                case .active:
                    .active
                case .inactive:
                    .inactive
                case .background:
                    .background
                @unknown default:
                    .inactive
                }
            }
        }
    }
    
    private let customBackgroundTaskStarter: (@MainActor @Sendable (String, @escaping @Sendable (BackgroundTaskHandle) -> Void) -> BackgroundTaskHandle)?
    
    public init() {
        self.customBackgroundTaskStarter = nil
    }
    
    package init(
        startBackgroundTask: @escaping @MainActor @Sendable (String, @escaping @Sendable (BackgroundTaskHandle) -> Void) -> BackgroundTaskHandle,
    ) {
        self.customBackgroundTaskStarter = startBackgroundTask
    }
    
    public func lifecycleEvents(
        onWillEnterForeground: @escaping @Sendable () -> Void,
        onDidEnterBackground: @escaping @Sendable () -> Void,
        onBackgroundTimeExpired: @escaping @Sendable () -> Void,
    ) -> AsyncStream<AppLifecycleEvent> {
        AsyncStream { continuation in
            let center = NotificationCenter.default
            let foregroundObserver = center.addObserver(
                forName: UIApplication.willEnterForegroundNotification,
                object: nil,
                queue: nil,
            ) { _ in
                onWillEnterForeground()
                continuation.yield(.willEnterForeground)
            }
            let backgroundObserver = center.addObserver(
                forName: UIApplication.didEnterBackgroundNotification,
                object: nil,
                queue: nil,
            ) { _ in
                // UIKit posts this on the main thread. The app may be suspended soon after the
                // observers return, so clear foreground demand and begin the task here instead
                // of in the event consumer.
                onDidEnterBackground()
                let backgroundTask = MainActor.assumeIsolated {
                    self.beginBackgroundTask(name: "MixinDidEnterBackground") { handle in
                        onBackgroundTimeExpired()
                        handle.end()
                    }
                }
                continuation.yield(.didEnterBackground(backgroundTask))
            }
            let protectedDataObserver = center.addObserver(
                forName: UIApplication.protectedDataDidBecomeAvailableNotification,
                object: nil,
                queue: nil,
            ) { _ in
                continuation.yield(.protectedDataDidBecomeAvailable)
            }
            let tokens = [
                NotificationToken(observer: foregroundObserver),
                NotificationToken(observer: backgroundObserver),
                NotificationToken(observer: protectedDataObserver),
            ]
            continuation.onTermination = { _ in
                for token in tokens {
                    token.remove()
                }
            }
        }
    }
    
    /// The handle must be ended soon after `expirationHandler` is called, or the system kills the app.
    @MainActor
    public func beginBackgroundTask(
        name: String,
        expirationHandler: @escaping @Sendable (BackgroundTaskHandle) -> Void,
    ) -> BackgroundTaskHandle {
        if let customBackgroundTaskStarter {
            return customBackgroundTaskStarter(name, expirationHandler)
        }
        let handle = BackgroundTaskHandle()
        let identifier = UIApplication.shared.beginBackgroundTask(withName: name) { [weak handle] in
            // The task has ended if the handle is gone
            if let handle {
                expirationHandler(handle)
            }
        }
        handle.begin(with: identifier)
        return handle
    }
    
}
