import Foundation
import GRDB
import os
import Testing
import UIKit
@testable import MixinAuth
@testable import MixinClient
@testable import MixinFoundation
@testable import MixinStorage

// Suspension interrupts every open database in the process. Nest in the serialized suite,
// so that it doesn't break other database tests running in parallel.
extension ManagedDatabaseTests {
    
    /// Leaving the app during a database upgrade must neither deadlock nor keep the process lock.
    struct DatabaseUpgradeSuspensionTests {
    
        private struct Environment {
            let container: AppGroupContainer
            let userDefaults: AppGroupUserDefaults
            let account: Account
            let session: Authenticator.Session
            let lockManager: ProcessLockManager
            let client: MixinClient
            let cleanup: @Sendable () -> Void
        }
    
        private static func makeEnvironment(
            backgroundGracePeriod: Duration,
            lifecycleDriver: AppLifecycleDriver,
        ) async throws -> Environment {
            let root = FileManager.default.temporaryDirectory
                .appendingPathComponent("mixin-upgrade-tests-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let container = AppGroupContainer(rootURL: root)
            let suiteName = "mixin-upgrade-tests-\(UUID().uuidString)"
            let userDefaults = AppGroupUserDefaults.open(suiteName: suiteName)
            let account = try JSONDecoder().decode(Account.self, from: Data("""
            {"user_id": "user", "session_id": "session", "identity_number": "7000"}
            """.utf8))
            let configuration = MixinClientConfiguration(
                lockAcquisitionTimeout: .seconds(1),
                lockPollInterval: .milliseconds(10),
                backgroundGracePeriod: backgroundGracePeriod,
                backgroundDrainTimeout: .seconds(1),
                teardownTimeout: .seconds(1),
                managedTasks: .standard,
            )
            let reporter = MixinErrorReporter { _ in }
            let lockManager = ProcessLockManager(
                container: container,
                configuration: configuration,
                lifecycleDriver: lifecycleDriver,
                reporter: reporter,
            )
            _ = lockManager.acquireKeepAlive(.foreground)
            await postEnterForeground()
            try await lockManager.waitUntilHeld(timeout: .seconds(5))
    
            let lease = ExclusiveLease(id: UUID(), profile: .mainApp, storageMode: .exclusive)
            let keychain = AppGroupKeychain(accessGroup: nil, lease: lease)
            let session = Authenticator.Session(
                account: account,
                sessionPrivateKey: try Ed25519PrivateKey(),
                pinToken: nil,
            )
            let resources = UnlockedResources(
                lease: lease,
                userDefaults: userDefaults,
                keychain: keychain,
                hostRouter: HostRouter(userDefaults: userDefaults),
                authenticator: Authenticator(userDefaults: userDefaults, keychain: keychain, session: session),
                deviceID: UUID().uuidString.lowercased(),
            )
            let client = MixinClient(
                account: account,
                deviceID: resources.deviceID,
                firstLaunchDate: Date(),
                lockManager: lockManager,
                container: container,
                configuration: configuration,
                reporter: reporter,
            )
            // No database exists, it becomes pending upgrade
            try await client.activate(resources: resources, authSession: session, container: container)
            await lockManager.setParticipant(client)
            return Environment(
                container: container,
                userDefaults: userDefaults,
                account: account,
                session: session,
                lockManager: lockManager,
                client: client,
            ) {
                UserDefaults.standard.removePersistentDomain(forName: suiteName)
                try? FileManager.default.removeItem(at: root)
            }
        }
    
        private static func makeSlowDescriptor(
            didStart: OSAllocatedUnfairLock<Bool>,
        ) -> ManagedDatabaseDescriptor {
            let base = ManagedDatabaseTests.testDescriptor
            return ManagedDatabaseDescriptor(
                label: base.label,
                fileName: base.fileName,
                foreignKeysEnabled: base.foreignKeysEnabled,
                makeMigrator: {
                    var migrator = DatabaseMigrator()
                    migrator.registerMigration("create_items") { db in
                        didStart.withLock { $0 = true }
                        Thread.sleep(forTimeInterval: 2)
                        try db.execute(sql: "CREATE TABLE items (id TEXT NOT NULL PRIMARY KEY, name TEXT NOT NULL)")
                        try db.execute(sql: "CREATE INDEX index_items_name ON items(name)")
                    }
                    return migrator
                },
                prepareDatabase: nil,
            )
        }
    
        @MainActor
        private static func postEnterForeground() {
            NotificationCenter.default.post(name: UIApplication.willEnterForegroundNotification, object: nil)
        }
    
        @MainActor
        private static func postEnterBackground() {
            NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        }
    
        private static func wait(
            for duration: Duration = .seconds(8),
            until condition: @Sendable () -> Bool,
        ) async throws -> Bool {
            let deadline = ContinuousClock.now.advanced(by: duration)
            while ContinuousClock.now < deadline {
                if condition() {
                    return true
                }
                try await Task.sleep(for: .milliseconds(20))
            }
            return condition()
        }
    
        @Test func releasesLockWhenLeavingDuringManagedUpgrade() async throws {
            let environment = try await Self.makeEnvironment(
                backgroundGracePeriod: .zero,
                lifecycleDriver: AppLifecycleDriver(),
            )
            defer { environment.cleanup() }
            let didStart = OSAllocatedUnfairLock(initialState: false)
            let didFinish = OSAllocatedUnfairLock(initialState: false)
            let descriptor = Self.makeSlowDescriptor(didStart: didStart)
            Task {
                try? await environment.client.upgradeManagedDatabase(descriptor)
                didFinish.withLock { $0 = true }
            }
            try #require(try await Self.wait { didStart.withLock { $0 } })
    
            await Self.postEnterBackground()
            #expect(try await Self.wait { environment.lockManager.currentState == .released })
            #expect(try await Self.wait { didFinish.withLock { $0 } })
        }
    
        @Test func keepAliveHoldsLockUntilUpgradeFinishes() async throws {
            let environment = try await Self.makeEnvironment(
                backgroundGracePeriod: .zero,
                lifecycleDriver: AppLifecycleDriver(),
            )
            defer { environment.cleanup() }
            let didStart = OSAllocatedUnfairLock(initialState: false)
            let descriptor = Self.makeSlowDescriptor(didStart: didStart)
            let keepAlive = await environment.client.acquireDatabaseUpgradeKeepAlive()
            let upgrade = Task {
                try await environment.client.upgradeManagedDatabase(descriptor)
            }
            try #require(try await Self.wait { didStart.withLock { $0 } })
    
            await Self.postEnterBackground()
            try await upgrade.value
            guard case .held = environment.lockManager.currentState else {
                Issue.record("Lock is not held: \(environment.lockManager.currentState)")
                return
            }
            #expect(try await !environment.client.needsManagedDatabaseUpgrade(descriptor))
    
            keepAlive.release()
            #expect(try await Self.wait { environment.lockManager.currentState == .released })
        }
    
        @Test func backgroundGracePeriodDebouncesQuickReturnAndReleasesAfterExpiry() async throws {
            let driver = AppLifecycleDriver { _, _ in
                AppLifecycleDriver.BackgroundTaskHandle(onEnd: {})
            }
            let environment = try await Self.makeEnvironment(
                backgroundGracePeriod: .milliseconds(300),
                lifecycleDriver: driver,
            )
            defer { environment.cleanup() }
            try await environment.client.upgradeDatabases()
            let http = try await environment.client.http
            guard case let .held(initialLeaseID) = environment.lockManager.currentState else {
                Issue.record("Lock is not held: \(environment.lockManager.currentState)")
                return
            }
    
            await Self.postEnterBackground()
            #expect(try await Self.wait { environment.lockManager.currentState == .draining })
            #expect(http.isActive)
    
            await Self.postEnterForeground()
            #expect(try await Self.wait { environment.lockManager.currentState == .held(leaseID: initialLeaseID) })
            #expect(http.isActive)
    
            await Self.postEnterBackground()
            #expect(try await Self.wait { environment.lockManager.currentState == .draining })
            #expect(try await Self.wait { environment.lockManager.currentState == .released })
            #expect(!http.isActive)
        }
    
        @Test func suspendedDatabaseCallParksUntilLockReacquired() async throws {
            let environment = try await Self.makeEnvironment(
                backgroundGracePeriod: .zero,
                lifecycleDriver: AppLifecycleDriver(),
            )
            defer { environment.cleanup() }
            try await environment.client.upgradeDatabases()
    
            await Self.postEnterBackground()
            #expect(try await Self.wait { environment.lockManager.currentState == .released })
    
            let completed = OSAllocatedUnfairLock(initialState: false)
            let parkedRead = Task {
                let value = try await environment.client.userStore { store in
                    try await store.read { _ in 42 }
                }
                completed.withLock { $0 = true }
                return value
            }
            let cancelledRead = Task {
                try await environment.client.userStore { store in
                    try await store.read { _ in 1 }
                }
            }
    
            try await Task.sleep(for: .milliseconds(100))
            #expect(!completed.withLock { $0 })
    
            cancelledRead.cancel()
            await #expect(throws: CancellationError.self) {
                try await cancelledRead.value
            }
            #expect(!completed.withLock { $0 })
    
            let lease = ExclusiveLease(id: UUID(), profile: .mainApp, storageMode: .shared)
            let keychain = AppGroupKeychain(accessGroup: nil, lease: lease)
            let resources = UnlockedResources(
                lease: lease,
                userDefaults: environment.userDefaults,
                keychain: keychain,
                hostRouter: HostRouter(userDefaults: environment.userDefaults),
                authenticator: Authenticator(
                    userDefaults: environment.userDefaults,
                    keychain: keychain,
                    session: environment.session,
                ),
                deviceID: environment.client.deviceID,
            )
            try await environment.client.activate(
                resources: resources,
                authSession: environment.session,
                container: environment.container,
            )
            let result = try await parkedRead.value
            #expect(result == 42)
            #expect(completed.withLock { $0 })
            await environment.client.deactivate(timeout: .seconds(1))
            lease.revoke()
        }
    
    }
    
}
