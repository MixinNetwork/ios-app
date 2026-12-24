import CoreFoundation
import Foundation
import os

public struct DarwinNotificationName: RawRepresentable, Hashable, Sendable {
    
    public static let processLockReleased = DarwinNotificationName(
        rawValue: "one.mixin.service.processLockReleased",
    )
    public static let mainAppDidRequestLock = DarwinNotificationName(
        rawValue: "one.mixin.service.mainAppDidRequestLock",
    )
    public static let storageLockReleased = DarwinNotificationName(
        rawValue: "one.mixin.service.storageLockReleased",
    )
    public static let mainAppDidRequestExclusiveStorage = DarwinNotificationName(
        rawValue: "one.mixin.service.mainAppDidRequestExclusiveStorage",
    )
    public static let userDatabaseDidChange = DarwinNotificationName(
        rawValue: "one.mixin.service.userDatabaseDidChange",
    )
    public static let didStagePendingShare = DarwinNotificationName(
        rawValue: "one.mixin.service.didStagePendingShare",
    )
    
    public let rawValue: String
    
    public init(rawValue: String) {
        self.rawValue = rawValue
    }
    
}

public final class DarwinNotificationToken: Sendable {
    
    private let cancelAction: OSAllocatedUnfairLock<(@Sendable () -> Void)?>
    
    init(cancelAction: @escaping @Sendable () -> Void) {
        self.cancelAction = OSAllocatedUnfairLock(initialState: cancelAction)
    }
    
    deinit {
        cancel()
    }
    
    public func cancel() {
        let action: (@Sendable () -> Void)? = cancelAction.withLock { state in
            let current = state
            state = nil
            return current
        }
        action?()
    }
    
}

public final class DarwinNotificationCenter: Sendable {
    
    public static let shared = DarwinNotificationCenter()
    
    private let handlersByName: OSAllocatedUnfairLock<[String: [UUID: @Sendable () -> Void]]>
    
    private init() {
        self.handlersByName = OSAllocatedUnfairLock(initialState: [:])
    }
    
    public func post(_ name: DarwinNotificationName) {
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        CFNotificationCenterPostNotification(
            center,
            CFNotificationName(name.rawValue as CFString),
            nil,
            nil,
            true,
        )
    }
    
    public func observe(
        _ name: DarwinNotificationName,
        handler: @escaping @Sendable () -> Void,
    ) -> DarwinNotificationToken {
        let tokenID = UUID()
        let rawName = name.rawValue
        // Register within the lock, otherwise a concurrent removal of the last handler may
        // unregister this one from the system. Notifications are delivered by the main run loop,
        // so the callback never reenters the lock from here.
        handlersByName.withLock { table in
            var handlers = table[rawName] ?? [:]
            let wasEmpty = handlers.isEmpty
            handlers[tokenID] = handler
            table[rawName] = handlers
            guard wasEmpty else {
                return
            }
            let center = CFNotificationCenterGetDarwinNotifyCenter()
            let observer = Unmanaged.passUnretained(self).toOpaque()
            CFNotificationCenterAddObserver(
                center,
                observer,
                darwinNotificationCenterCallback,
                rawName as CFString,
                nil,
                .deliverImmediately,
            )
        }
        return DarwinNotificationToken { [weak self] in
            self?.removeObserver(name: rawName, id: tokenID)
        }
    }
    
    fileprivate func dispatch(name: String) {
        let snapshot: [@Sendable () -> Void] = handlersByName.withLock { table in
            guard let handlers = table[name] else {
                return []
            }
            return Array(handlers.values)
        }
        for handler in snapshot {
            handler()
        }
    }
    
    private func removeObserver(name: String, id: UUID) {
        // Unregister within the lock to keep the system registration consistent with the table.
        handlersByName.withLock { table in
            guard var handlers = table[name] else {
                return
            }
            handlers.removeValue(forKey: id)
            guard handlers.isEmpty else {
                table[name] = handlers
                return
            }
            table.removeValue(forKey: name)
            let center = CFNotificationCenterGetDarwinNotifyCenter()
            let observer = Unmanaged.passUnretained(self).toOpaque()
            CFNotificationCenterRemoveObserver(
                center,
                observer,
                CFNotificationName(name as CFString),
                nil,
            )
        }
    }
    
}

private func darwinNotificationCenterCallback(
    _ center: CFNotificationCenter?,
    _ observer: UnsafeMutableRawPointer?,
    _ name: CFNotificationName?,
    _ object: UnsafeRawPointer?,
    _ userInfo: CFDictionary?,
) {
    guard let observer, let cfName = name else {
        return
    }
    let notificationCenter = Unmanaged<DarwinNotificationCenter>.fromOpaque(observer).takeUnretainedValue()
    notificationCenter.dispatch(name: cfName.rawValue as String)
}
