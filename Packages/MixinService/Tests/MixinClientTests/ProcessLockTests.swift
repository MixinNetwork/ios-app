import Foundation
import os
import Testing
@testable import MixinClient
@testable import MixinFoundation

struct ProcessLockTests {
    
    private static func makeTempContainer() throws -> (AppGroupContainer, () -> Void) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("mixin-lock-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let container = AppGroupContainer(rootURL: root)
        return (container, { try? FileManager.default.removeItem(at: root) })
    }
    
    @Test func processLockSupportsConcurrentSharedAndExclusiveIsolation() async throws {
        let (container, cleanup) = try Self.makeTempContainer()
        defer { cleanup() }
        
        let lock = ProcessLock(
            fileURL: container.storageAccessLockURL,
            releaseNotification: .storageLockReleased,
        )
        
        let shared1 = try #require(try lock.tryAcquire(mode: .shared))
        let shared2 = try #require(try lock.tryAcquire(mode: .shared))
        #expect(shared1.mode == .shared)
        #expect(shared2.mode == .shared)
        
        // Exclusive must fail while any shared lock is held.
        #expect(try lock.tryAcquire(mode: .exclusive) == nil)
        
        shared1.release()
        #expect(try lock.tryAcquire(mode: .exclusive) == nil)
        
        // Waiting exclusive acquirer wakes up as soon as the final shared lock releases.
        let acquireTask = Task {
            try await lock.acquire(
                mode: .exclusive,
                timeout: .seconds(2),
                pollInterval: .milliseconds(25),
            )
        }
        try await Task.sleep(for: .milliseconds(50))
        shared2.release()
        
        let exclusive = try await acquireTask.value
        #expect(exclusive.mode == .exclusive)
        #expect(try lock.tryAcquire(mode: .shared) == nil)
        #expect(try lock.tryAcquire(mode: .exclusive) == nil)
        
        // Downgrading exclusive -> shared allows new shared readers immediately while blocking exclusive.
        try exclusive.downgradeToShared()
        #expect(exclusive.mode == .shared)
        let shared3 = try #require(try lock.tryAcquire(mode: .shared))
        #expect(try lock.tryAcquire(mode: .exclusive) == nil)
        
        shared3.release()
        exclusive.release()
        
        let finalExclusive = try #require(try lock.tryAcquire(mode: .exclusive))
        finalExclusive.release()
    }
    
    @Test func runtimeLockAllowsConcurrentSharedStorageWhileRuntimeIsBusy() throws {
        let (container, cleanup) = try Self.makeTempContainer()
        defer { cleanup() }
        
        let runtimeLock = ProcessRuntimeLock(container: container)
        let mainHandle = try #require(try runtimeLock.tryAcquire())
        defer { mainHandle.release() }
        
        #expect(mainHandle.isHeld)
        #expect(mainHandle.storageMode == .shared)
        
        // Another process cannot claim runtime ownership while main app holds it.
        #expect(try runtimeLock.tryAcquire() == nil)
        #expect(try runtimeLock.tryAcquire() == nil)
        
        // Shared storage access succeeds concurrently (foundation for main-app outbox mode).
        let sharedStorage = try #require(try runtimeLock.tryAcquireSharedStorage())
        #expect(sharedStorage.mode == .shared)
        sharedStorage.release()
    }
    
    @Test func runtimeHandleUpgradesStorageToExclusiveAndDowngradesBack() async throws {
        let (container, cleanup) = try Self.makeTempContainer()
        defer { cleanup() }
        
        let runtimeLock = ProcessRuntimeLock(container: container)
        let mainHandle = try #require(try runtimeLock.tryAcquire())
        defer { mainHandle.release() }
        
        let shareStorage = try #require(try runtimeLock.tryAcquireSharedStorage())
        let notified = OSAllocatedUnfairLock(initialState: false)
        
        let upgradeTask = Task {
            try await mainHandle.upgradeStorageToExclusive(
                timeout: .seconds(2),
                pollInterval: .milliseconds(25),
                onContention: {
                    notified.withLock { $0 = true }
                },
            )
        }
        
        try await Task.sleep(for: .milliseconds(60))
        #expect(notified.withLock { $0 })
        shareStorage.release()
        
        try await upgradeTask.value
        #expect(mainHandle.storageMode == .exclusive)
        #expect(try runtimeLock.tryAcquireSharedStorage() == nil)
        
        try mainHandle.downgradeStorageToShared()
        #expect(mainHandle.storageMode == .shared)
        
        let postDowngradeShare = try #require(try runtimeLock.tryAcquireSharedStorage())
        postDowngradeShare.release()
    }
    
    @Test func runtimeHandleRestoresSharedStorageOnUpgradeTimeout() async throws {
        let (container, cleanup) = try Self.makeTempContainer()
        defer { cleanup() }
        
        let runtimeLock = ProcessRuntimeLock(container: container)
        let mainHandle = try #require(try runtimeLock.tryAcquire())
        defer { mainHandle.release() }
        
        let shareStorage = try #require(try runtimeLock.tryAcquireSharedStorage())
        defer { shareStorage.release() }
        
        await #expect(throws: ProcessLockError.timedOut) {
            try await mainHandle.upgradeStorageToExclusive(
                timeout: .milliseconds(80),
                pollInterval: .milliseconds(20),
                onContention: {},
            )
        }
        
        #expect(mainHandle.isHeld)
        #expect(mainHandle.storageMode == .shared)
        // Runtime lock remained held throughout the failed upgrade.
        #expect(try runtimeLock.tryAcquire() == nil)
    }
    
    @Test func waitingForBusyRuntimeDoesNotWakeItself() async throws {
        let (container, cleanup) = try Self.makeTempContainer()
        defer { cleanup() }
        
        // Tests run in parallel and notifications are global, so count on names of our own.
        let storageReleased = DarwinNotificationName(rawValue: "one.mixin.tests.\(UUID().uuidString)")
        let runtimeReleased = DarwinNotificationName(rawValue: "one.mixin.tests.\(UUID().uuidString)")
        let runtimeLock = ProcessRuntimeLock(
            storageLock: ProcessLock(
                fileURL: container.storageAccessLockURL,
                releaseNotification: storageReleased,
            ),
            runtimeLock: ProcessLock(
                fileURL: container.runtimeLockURL,
                releaseNotification: runtimeReleased,
            ),
        )
        let mainHandle = try #require(try runtimeLock.tryAcquire())
        defer { mainHandle.release() }
        
        // Every failed attempt releases the shared storage lock, which posts this notification.
        let releaseCount = OSAllocatedUnfairLock(initialState: 0)
        let observer = DarwinNotificationCenter.shared.observe(storageReleased) {
            releaseCount.withLock { $0 += 1 }
        }
        defer { observer.cancel() }
        
        await #expect(throws: ProcessLockError.timedOut) {
            _ = try await runtimeLock.acquire(
                timeout: .seconds(1),
                pollInterval: .milliseconds(500),
            )
        }
        let count = releaseCount.withLock { $0 }
        #expect((1...5).contains(count), "Posted \(count) times")
    }
    
    @Test func waitingForBusyRuntimeWakesOnReleaseBeforePolling() async throws {
        let (container, cleanup) = try Self.makeTempContainer()
        defer { cleanup() }
        
        let runtimeLock = ProcessRuntimeLock(container: container)
        let mainHandle = try #require(try runtimeLock.tryAcquire())
        let acquireTask = Task {
            try await runtimeLock.acquire(
                timeout: .seconds(20),
                pollInterval: .seconds(10),
            )
        }
        try await Task.sleep(for: .milliseconds(100))
        let releasedAt = ContinuousClock.now
        mainHandle.release()
        let handle = try await acquireTask.value
        #expect(releasedAt.duration(to: .now) < .seconds(5))
        handle.release()
    }
    
}
