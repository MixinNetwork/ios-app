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
    
    @Test func readWriteLockSupportsConcurrentSharedAndExclusiveIsolation() async throws {
        let (container, cleanup) = try Self.makeTempContainer()
        defer { cleanup() }
        
        let lock = ProcessReadWriteLock(storageAccessIn: container)
        
        let shared1 = try #require(try lock.tryAcquire(mode: .shared, owner: .mainApp))
        let shared2 = try #require(try lock.tryAcquire(mode: .shared, owner: .shareExtension))
        #expect(shared1.mode == .shared)
        #expect(shared2.mode == .shared)
        
        // Exclusive must fail while any shared lock is held.
        #expect(try lock.tryAcquire(mode: .exclusive, owner: .mainApp) == nil)
        
        shared1.release()
        #expect(try lock.tryAcquire(mode: .exclusive, owner: .mainApp) == nil)
        
        // Waiting exclusive acquirer wakes up as soon as the final shared lock releases.
        let acquireTask = Task {
            try await lock.acquire(
                mode: .exclusive,
                owner: .mainApp,
                timeout: .seconds(2),
                pollInterval: .milliseconds(25),
            )
        }
        try await Task.sleep(for: .milliseconds(50))
        shared2.release()
        
        let exclusive = try await acquireTask.value
        #expect(exclusive.mode == .exclusive)
        #expect(try lock.tryAcquire(mode: .shared, owner: .shareExtension) == nil)
        #expect(try lock.tryAcquire(mode: .exclusive, owner: .mainApp) == nil)
        
        // Downgrading exclusive -> shared allows new shared readers immediately while blocking exclusive.
        try exclusive.downgradeToShared()
        #expect(exclusive.mode == .shared)
        let shared3 = try #require(try lock.tryAcquire(mode: .shared, owner: .shareExtension))
        #expect(try lock.tryAcquire(mode: .exclusive, owner: .mainApp) == nil)
        
        shared3.release()
        exclusive.release()
        
        let finalExclusive = try #require(try lock.tryAcquire(mode: .exclusive, owner: .mainApp))
        finalExclusive.release()
    }
    
    @Test func runtimeLockAllowsConcurrentSharedStorageWhileRuntimeIsBusy() throws {
        let (container, cleanup) = try Self.makeTempContainer()
        defer { cleanup() }
        
        let runtimeLock = ProcessRuntimeLock(container: container)
        let mainHandle = try #require(try runtimeLock.tryAcquire(owner: .mainApp))
        defer { mainHandle.release() }
        
        #expect(mainHandle.isHeld)
        #expect(mainHandle.storageMode == .shared)
        
        // Another process cannot claim runtime ownership while main app holds it.
        #expect(try runtimeLock.tryAcquire(owner: .shareExtension) == nil)
        #expect(try runtimeLock.tryAcquire(owner: .notificationService) == nil)
        
        // Shared storage access succeeds concurrently (foundation for main-app outbox mode).
        let sharedStorage = try #require(try runtimeLock.tryAcquireSharedStorage(owner: .shareExtension))
        #expect(sharedStorage.mode == .shared)
        sharedStorage.release()
    }
    
    @Test func runtimeHandleUpgradesStorageToExclusiveAndDowngradesBack() async throws {
        let (container, cleanup) = try Self.makeTempContainer()
        defer { cleanup() }
        
        let runtimeLock = ProcessRuntimeLock(container: container)
        let mainHandle = try #require(try runtimeLock.tryAcquire(owner: .mainApp))
        defer { mainHandle.release() }
        
        let shareStorage = try #require(try runtimeLock.tryAcquireSharedStorage(owner: .shareExtension))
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
        #expect(try runtimeLock.tryAcquireSharedStorage(owner: .shareExtension) == nil)
        
        try mainHandle.downgradeStorageToShared()
        #expect(mainHandle.storageMode == .shared)
        
        let postDowngradeShare = try #require(try runtimeLock.tryAcquireSharedStorage(owner: .shareExtension))
        postDowngradeShare.release()
    }
    
    @Test func runtimeHandleRestoresSharedStorageOnUpgradeTimeout() async throws {
        let (container, cleanup) = try Self.makeTempContainer()
        defer { cleanup() }
        
        let runtimeLock = ProcessRuntimeLock(container: container)
        let mainHandle = try #require(try runtimeLock.tryAcquire(owner: .mainApp))
        defer { mainHandle.release() }
        
        let shareStorage = try #require(try runtimeLock.tryAcquireSharedStorage(owner: .shareExtension))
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
        #expect(try runtimeLock.tryAcquire(owner: .notificationService) == nil)
    }
    
}
