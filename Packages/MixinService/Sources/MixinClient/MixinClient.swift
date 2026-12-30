import Foundation
import GRDB
import os

public actor MixinClient: ProcessLockParticipant {
    
    public enum LifecycleEvent: Sendable, Equatable {
        case didResumeAccess
        /// Network access is stopped until `resumeFromClockSkew()` succeeds.
        case clockSkewDetected
        case invalidated(SignOutReason)
    }
    
    public enum SignOutReason: Sendable, Equatable {
        case userInitiated
        case sessionRevoked(path: String?, requestID: String?)
    }
    
    public final class SessionRevocationDeferral: Sendable {
        
        private let releaseAction: OSAllocatedUnfairLock<(@Sendable () -> Bool)?>
        
        fileprivate init(onRelease: @escaping @Sendable () -> Bool) {
            self.releaseAction = OSAllocatedUnfairLock(initialState: onRelease)
        }
        
        deinit {
            release()
        }
        
        /// Ends this deferral. Returns `true` if ending the last deferral triggered
        /// a pending session-revocation sign-out.
        @discardableResult
        public func release() -> Bool {
            let action: (@Sendable () -> Bool)? = releaseAction.withLock { current in
                let existing = current
                current = nil
                return existing
            }
            return action?() ?? false
        }
        
    }
    
    private struct SessionRevocationDeferralState {
        var activeIDs: Set<UUID> = []
        var deferredReason: SignOutReason?
        var hasPendingSignOut = false
    }
    
    public enum SecretKey: Sendable, Hashable {
        
        case tipEphemeralSeed
        case tipEncryptedPrivateKey
        case tipEncryptedSalt
        case mnemonics
        case importedWalletMnemonics
        case importedWalletPrivateKeys
        
        fileprivate var keychainKey: AppGroupKeychain.Key {
            switch self {
            case .tipEphemeralSeed:
                .ephemeralSeed
            case .tipEncryptedPrivateKey:
                .encryptedTIPPriv
            case .tipEncryptedSalt:
                .encryptedSalt
            case .mnemonics:
                .mnemonics
            case .importedWalletMnemonics:
                .encryptedImportedWalletMnemonics
            case .importedWalletPrivateKeys:
                .encryptedImportedWalletPrivateKeys
            }
        }
        
    }
    
    public struct SecretStore: Sendable {
        
        private let keychain: AppGroupKeychain
        
        fileprivate init(keychain: AppGroupKeychain) {
            self.keychain = keychain
        }
        
        public func data(for key: SecretKey) throws(AuthError) -> Data? {
            try keychain.data(for: key.keychainKey)
        }
        
        public func setData(_ data: Data, for key: SecretKey) throws(AuthError) {
            try keychain.setData(data, for: key.keychainKey)
        }
        
        public func removeData(for key: SecretKey) throws(AuthError) {
            try keychain.removeData(for: key.keychainKey)
        }
        
    }
    
    private struct ActiveRuntime {
        var runtime: SignedInRuntime
        var eventRelayTask: Task<Void, Never>?
        var openingManagedDatabases: [String: Task<ManagedDatabase, any Error>] = [:]
    }
    
    private struct ActivePendingUpgrade {
        var runtime: PendingUpgradeRuntime
        var fatalEventTask: Task<Void, Never>?
    }
    
    private enum ActivatedAccess {
        case ready(SignedInRuntime)
        case pendingUpgrade(PendingUpgradeRuntime)
    }
    
    private enum Status {
        case suspended
        case pendingUpgrade(ActivePendingUpgrade)
        case active(ActiveRuntime)
        case invalidating
        case invalidated
    }
    
    public nonisolated let userID: String
    public nonisolated let identityNumber: String
    public nonisolated let sessionID: String
    public nonisolated let logs: MixinLoggers
    public nonisolated let deviceID: String
    public nonisolated let firstLaunchDate: Date
    public nonisolated let container: AppGroupContainer
    public nonisolated let groupIconsURL: URL
    public nonisolated let attachments: AttachmentStorageLocation
    public nonisolated let userDefaults: UserDefaultsService
    public nonisolated let managedTaskQueue: ManagedTaskQueue
    
    public private(set) var account: Account {
        didSet {
            let snapshot = account
            activeAccount.withLock { $0 = snapshot }
        }
    }
    
    // UI views and transaction cells need a synchronous snapshot of the account.
    private nonisolated let activeAccount: OSAllocatedUnfairLock<Account>
    // Conversation opening reads initial state synchronously while the runtime is active.
    private nonisolated let activeUserStore = OSAllocatedUnfairLock<UserStore?>(initialState: nil)
    private nonisolated let sessionRevocationDeferralState = OSAllocatedUnfairLock(
        initialState: SessionRevocationDeferralState(),
    )
    
    public nonisolated var accountSnapshot: Account {
        activeAccount.withLock { $0 }
    }
    
    public nonisolated var fiatCurrency: FiatCurrency {
        let code = accountSnapshot.fiatCurrency
        return FiatCurrency(code: code, rates: userDefaults.global[.currencyRates])
    }
    
    /// Resolve the current transport for each request. Its lease expires on suspension or sign-out.
    /// Throws `.lifecycleInterrupted` while the clock is skewed or session revocation is deferred.
    public var http: HTTPClient {
        get async throws {
            let access = try await waitForActivatedAccess()
            try Task.checkCancellation()
            guard !isClockSkewed, !isSessionRevocationDeferredOrPending else {
                throw MixinClientError.lifecycleInterrupted
            }
            switch access {
            case let .ready(runtime):
                return runtime.http
            case let .pendingUpgrade(pending):
                return pending.http
            }
        }
    }
    
    public var connectionState: WebSocketClient.State {
        get async {
            guard case let .active(active) = status else {
                return .disconnected
            }
            return await active.runtime.webSocket.state
        }
    }
    
    private let lockManager: ProcessLockManager
    private let configuration: MixinClientConfiguration
    private let reporter: MixinErrorReporter
    private let fileLogSink: FileLogSink
    private let userDefaultsAccess: UserDefaultsAccess
    private let networkObservation: Task<Void, Never>
    
    private var status: Status = .suspended {
        didSet {
            switch status {
            case let .active(active):
                activeUserStore.withLock { $0 = active.runtime.storage.userStore }
            case .suspended, .pendingUpgrade, .invalidating, .invalidated:
                activeUserStore.withLock { $0 = nil }
            }
        }
    }
    private var hasActivatedOnce = false
    private var isClockSkewed = false
    private var wantsMessagingRunning = false
    private var messagingDemandIDs: Set<UUID> = []
    private var pendingShareObservation: DarwinNotificationToken?
    private var isEnqueuingPendingShares = false
    private var needsEnqueuePendingShares = false
    private let queuedWebRTCSignalPolicy = OSAllocatedUnfairLock<(@Sendable (MessageCategory) async -> Bool)?>(initialState: nil)
    private var inFlightStorageOps = 0
    
    private var isSessionRevocationDeferredOrPending: Bool {
        sessionRevocationDeferralState.withLock { state in
            state.deferredReason != nil || state.hasPendingSignOut
        }
    }
    
    private var shouldRunMessaging: Bool {
        !isClockSkewed
            && !isSessionRevocationDeferredOrPending
            && (wantsMessagingRunning || !messagingDemandIDs.isEmpty)
    }
    private var storageDrainWaiters: [CheckedContinuation<Void, Never>] = []
    private var readyWaiters: [UUID: CheckedContinuation<ActivatedAccess, any Error>] = [:]
    private let userUpdatesObservation: Task<Void, Never>
    private let eventSubscribers: MessagingEventSubscribers
    private var lifecycleSubscribers: [UUID: AsyncStream<LifecycleEvent>.Continuation] = [:]
    private var accountSubscribers: [UUID: AsyncStream<Account>.Continuation] = [:]
    private var signOutTask: Task<Void, any Error>?
    private var coreUpgradeTask: Task<Void, any Error>?
    private var detachedCoreUpgradeTask: Task<SignedInRuntime, any Error>?
    private var managedUpgradeTasks: [String: Task<Void, any Error>] = [:]
    private var detachedManagedUpgradeTasks: [String: Task<Void, any Error>] = [:]
    private var managedCheckTasks: [UUID: Task<Bool, any Error>] = [:]
    
    init(
        account: Account,
        deviceID: String,
        firstLaunchDate: Date,
        lockManager: ProcessLockManager,
        container: AppGroupContainer,
        configuration: MixinClientConfiguration,
        reporter: MixinErrorReporter,
    ) {
        let defaults = AppGroupUserDefaults.open(
            suiteName: MixinClientConfiguration.appGroupIdentifier,
        )
        let access = UserDefaultsAccess(defaults: defaults)
        self.userID = account.userID
        self.identityNumber = account.identityNumber
        self.sessionID = account.sessionID
        let accountDefaults = defaults.scoped(to: account.identityNumber)
        let checkingLogin = defaults.global.read(.accountVerificationIntent) != nil
            || !accountDefaults.user.read(.loginPINValidated)
        let fileLogSink = FileLogSink(
            container: container,
            profile: .mainApp,
            destination: checkingLogin ? .login : .account(account.identityNumber),
        )
        self.fileLogSink = fileLogSink
        self.logs = MixinLoggers(fileLogSink: fileLogSink)
        self.deviceID = deviceID
        self.firstLaunchDate = firstLaunchDate
        self.groupIconsURL = container.groupIconsURL(identityNumber: account.identityNumber)
        self.attachments = AttachmentStorageLocation(
            container: container,
            identityNumber: account.identityNumber,
        )
        self.userDefaults = UserDefaultsService(
            access: access,
            identityNumber: account.identityNumber,
        )
        self.account = account
        self.activeAccount = OSAllocatedUnfairLock(initialState: account)
        self.lockManager = lockManager
        self.container = container
        self.configuration = configuration
        self.reporter = reporter
        self.userDefaultsAccess = access
        
        let eventSubscribers = MessagingEventSubscribers()
        self.eventSubscribers = eventSubscribers
        // Users are saved by both the messaging engine and the app, storage reports all of them.
        self.userUpdatesObservation = Task {
            let updates = NotificationCenter.default
                .notifications(named: UserStore.Users.didUpdateNotification)
                .compactMap { $0.userInfo?[UserStore.Users.userIDsUserInfoKey] as? [String] }
            for await userIDs in updates {
                eventSubscribers.yield(.usersUpdated(userIDs: userIDs))
            }
        }
        
        let managedTaskQueue = ManagedTaskQueue(configuration: configuration.managedTasks)
        self.managedTaskQueue = managedTaskQueue
        self.networkObservation = Task {
            let monitor = NetworkPathMonitor()
            let (changes, continuation) = AsyncStream<Bool>.makeStream()
            monitor.start(onAvailabilityChange: { continuation.yield($0) })
            defer {
                monitor.stop()
                continuation.finish()
            }
            for await available in changes {
                await managedTaskQueue.setAvailability(available, for: .network)
            }
        }
    }
    
    deinit {
        networkObservation.cancel()
        userUpdatesObservation.cancel()
        userDefaultsAccess.invalidate()
        coreUpgradeTask?.cancel()
        detachedCoreUpgradeTask?.cancel()
        for task in managedUpgradeTasks.values {
            task.cancel()
        }
        for task in detachedManagedUpgradeTasks.values {
            task.cancel()
        }
        for task in managedCheckTasks.values {
            task.cancel()
        }
        switch status {
        case let .active(active):
            active.eventRelayTask?.cancel()
            for task in active.openingManagedDatabases.values {
                task.cancel()
            }
            active.runtime.lease.revoke()
            try? active.runtime.closeStorage()
            active.runtime.fileLogSink.flushSynchronously()
        case let .pendingUpgrade(pending):
            pending.fatalEventTask?.cancel()
            pending.runtime.lease.revoke()
            pending.runtime.fileLogSink.flushSynchronously()
        case .suspended, .invalidating, .invalidated:
            break
        }
        for continuation in readyWaiters.values {
            continuation.resume(throwing: MixinClientError.clientInvalidated)
        }
        for continuation in storageDrainWaiters {
            continuation.resume()
        }
        eventSubscribers.finish()
        for continuation in lifecycleSubscribers.values {
            continuation.finish()
        }
        for continuation in accountSubscribers.values {
            continuation.finish()
        }
    }
    
    // MARK: - One-line resource access
    
    public enum DiagnosticDatabase: Sendable {
        case user
        case signal
        case staging
    }
    
    public func diagnose(
        _ database: DiagnosticDatabase,
        operation: @Sendable (Database) throws -> String,
    ) async throws -> String {
        let runtime = try await waitForActiveRuntime()
        try Task.checkCancellation()
        inFlightStorageOps += 1
        defer { finishStorageOperation() }
        let storage = runtime.storage
        switch database {
#if DEBUG
        case .user:
            return try await storage.userStore.write(operation)
        case .signal:
            return try await storage.signalStore.write(operation)
        case .staging:
            return try await storage.stagingStore.database.write(operation)
#else
        case .user:
            return try await storage.userStore.read(operation)
        case .signal:
            return try await storage.signalStore.read(operation)
        case .staging:
            return try await storage.stagingStore.database.read(operation)
#endif
        }
    }
    
    public func userStore<T>(
        _ operation: @Sendable (UserStore) async throws -> sending T,
    ) async throws -> sending T {
        let runtime = try await waitForActiveRuntime()
        try Task.checkCancellation()
        inFlightStorageOps += 1
        defer {
            finishStorageOperation()
        }
        return try await operation(runtime.storage.userStore)
    }
    
    /// Each read builds fresh presentation records. Transfer the result to the caller
    /// without sharing mutable records between isolation domains.
    public func readChat<T>(
        _ operation: @Sendable (UserStore.Chat) throws -> T,
    ) async throws -> sending T {
        try await userStore { store in
            try await store.readChat(operation)
        }
    }
    
    /// Synchronously read chat presentation records from the currently active store.
    /// Throws `MixinClientError.lifecycleInterrupted` when the store is not active.
    public nonisolated func readChatSync<T>(
        _ operation: (UserStore.Chat) throws -> T,
    ) throws -> T {
        guard let store = activeUserStore.withLock({ $0 }) else {
            throw MixinClientError.lifecycleInterrupted
        }
        return try store.readChatSync(operation)
    }
    
    public func managedDatabase<T: Sendable>(
        _ descriptor: ManagedDatabaseDescriptor,
        _ operation: @Sendable (ManagedDatabase) async throws -> T,
    ) async throws -> T {
        let databaseURL = try managedDatabaseURL(for: descriptor)
        if let upgradeTask = managedUpgradeTasks[descriptor.fileName] {
            try await upgradeTask.value
        }
        let runtime = try await waitForActiveRuntime()
        try Task.checkCancellation()
        inFlightStorageOps += 1
        defer {
            finishStorageOperation()
        }
        let database: ManagedDatabase
        if let cached = runtime.managedDatabases.database(for: descriptor.fileName) {
            database = cached
        } else {
            guard case var .active(active) = status,
                  active.runtime.lease.id == runtime.lease.id,
                  runtime.lease.isActive
            else {
                throw MixinClientError.lifecycleInterrupted
            }
            if let existingTask = active.openingManagedDatabases[descriptor.fileName] {
                database = try await existingTask.value
            } else {
                let lease = runtime.lease
                let registry = runtime.managedDatabases
                let reporter = self.reporter
                let userDefaults = self.userDefaults
                let databaseLogger = self.logs.database
                let task = Task<ManagedDatabase, any Error>.detached(priority: .userInitiated) {
                    let opened: ManagedDatabase
                    do throws(StorageError) {
                        opened = try ManagedDatabase(
                            databaseURL: databaseURL,
                            descriptor: descriptor,
                            lease: lease,
                            migrationPolicy: .requireUpToDate,
                            needsRebuild: false,
                            onFatalError: { error in
                                if error.requiresDatabaseRebuild {
                                    userDefaults.user[.needsRebuildDatabase] = true
                                }
                                FatalDatabaseError.handle(error, reporter: reporter, logger: databaseLogger)
                            },
                        )
                    } catch {
                        switch error {
                        case .parentDirectoryCreationFailed, .fileCoordinationFailed, .databaseOpenFailed, .migrationFailed, .queryFailed:
                            reporter.report(error: error)
                        default:
                            break
                        }
                        throw MixinClientError(error)
                    }
                    do throws(StorageError) {
                        return try registry.store(opened, for: descriptor.fileName)
                    } catch {
                        throw MixinClientError(error)
                    }
                }
                active.openingManagedDatabases[descriptor.fileName] = task
                status = .active(active)
                defer {
                    switch status {
                    case var .active(current) where current.runtime.lease.id == runtime.lease.id:
                        current.openingManagedDatabases.removeValue(forKey: descriptor.fileName)
                        status = .active(current)
                    default:
                        break
                    }
                }
                database = try await task.value
            }
        }
        try Task.checkCancellation()
        return try await operation(database)
    }
    
    public func resetManagedDatabase(
        _ descriptor: ManagedDatabaseDescriptor,
    ) async throws {
        let databaseURL = try managedDatabaseURL(for: descriptor)
        let access = try await waitForActivatedAccess()
        try Task.checkCancellation()
        if let upgradeTask = managedUpgradeTasks[descriptor.fileName] {
            _ = await upgradeTask.result
            try Task.checkCancellation()
        }
        let exclusiveStorageID = try await lockManager.acquireExclusiveStorageAccess()
        do {
            switch access {
            case let .ready(runtime):
                while inFlightStorageOps > 0 {
                    await waitForInFlightStorageOperations()
                    try Task.checkCancellation()
                }
                guard case let .active(active) = status,
                      active.runtime.lease.id == runtime.lease.id,
                      runtime.lease.isActive
                else {
                    throw MixinClientError.lifecycleInterrupted
                }
                inFlightStorageOps += 1
                defer {
                    finishStorageOperation()
                }
                let lease = runtime.lease
                do throws(StorageError) {
                    try runtime.managedDatabases.removeAndClose(for: descriptor.fileName)
                    try ManagedDatabase.deleteFiles(at: databaseURL, lease: lease)
                    let recreated = try ManagedDatabase(
                        databaseURL: databaseURL,
                        descriptor: descriptor,
                        lease: lease,
                        migrationPolicy: .migrate,
                        needsRebuild: false,
                        onFatalError: { [userDefaults, reporter, databaseLogger = logs.database] error in
                            if error.requiresDatabaseRebuild {
                                userDefaults.user[.needsRebuildDatabase] = true
                            }
                            FatalDatabaseError.handle(error, reporter: reporter, logger: databaseLogger)
                        },
                    )
                    try recreated.close()
                } catch {
                    throw MixinClientError(error)
                }
            case let .pendingUpgrade(pending):
                guard case let .pendingUpgrade(current) = status,
                      current.runtime.lease.id == pending.lease.id,
                      pending.lease.isActive
                else {
                    throw MixinClientError.lifecycleInterrupted
                }
                do throws(StorageError) {
                    try ManagedDatabase.deleteFiles(at: databaseURL, lease: pending.lease)
                } catch {
                    throw MixinClientError(error)
                }
            }
            await lockManager.releaseExclusiveStorageAccess(id: exclusiveStorageID)
        } catch {
            await lockManager.releaseExclusiveStorageAccess(id: exclusiveStorageID)
            throw error
        }
    }
    
    public func secrets<T: Sendable>(
        _ operation: @Sendable (SecretStore) throws -> T,
    ) async throws -> T {
        let access = try await waitForActivatedAccess()
        try Task.checkCancellation()
        let keychain: AppGroupKeychain = switch access {
        case let .ready(runtime):
            runtime.keychain
        case let .pendingUpgrade(pending):
            pending.resources.keychain
        }
        return try operation(SecretStore(keychain: keychain))
    }
    
    public func encryptWithPINToken(_ plaintext: Data) async throws -> Data {
        let access = try await waitForActivatedAccess()
        try Task.checkCancellation()
        let lease: ExclusiveLease
        let pinToken: Data?
        switch access {
        case let .ready(runtime):
            lease = runtime.lease
            pinToken = runtime.pinToken
        case let .pendingUpgrade(pending):
            lease = pending.lease
            pinToken = pending.authSession.pinToken
        }
        try lease.validate()
        guard let pinToken else {
            throw AuthError.missingCredentials
        }
        return try AESCBCCryptor.encrypt(plaintext, key: pinToken)
    }
    
    public func decryptWithPINToken(_ ciphertext: Data) async throws -> Data {
        let access = try await waitForActivatedAccess()
        try Task.checkCancellation()
        let lease: ExclusiveLease
        let pinToken: Data?
        switch access {
        case let .ready(runtime):
            lease = runtime.lease
            pinToken = runtime.pinToken
        case let .pendingUpgrade(pending):
            lease = pending.lease
            pinToken = pending.authSession.pinToken
        }
        try lease.validate()
        guard let pinToken else {
            throw AuthError.missingCredentials
        }
        return try AESCBCCryptor.decrypt(ivPrefixedCiphertext: ciphertext, key: pinToken)
    }
    
    public func signTIPSecret(
        pin: Data,
        message: Data,
    ) async throws -> (publicKey: Data, signature: Data) {
        let access = try await waitForActivatedAccess()
        try Task.checkCancellation()
        let lease: ExclusiveLease
        let sessionPrivateKey: Ed25519PrivateKey
        switch access {
        case let .ready(runtime):
            lease = runtime.lease
            sessionPrivateKey = runtime.sessionPrivateKey
        case let .pendingUpgrade(pending):
            lease = pending.lease
            sessionPrivateKey = pending.authSession.sessionPrivateKey
        }
        try lease.validate()
        let seed = try SHA3.sha3_256(sessionPrivateKey.rawRepresentation + pin)
        let key = try Ed25519PrivateKey(rawRepresentation: seed)
        return (key.publicKey.rawRepresentation, try key.signature(for: message))
    }
    
    public func sessionKeyAgreement(
        with peerX25519PublicKey: Data,
    ) async throws -> Data {
        let access = try await waitForActivatedAccess()
        try Task.checkCancellation()
        let lease: ExclusiveLease
        let sessionPrivateKey: Ed25519PrivateKey
        switch access {
        case let .ready(runtime):
            lease = runtime.lease
            sessionPrivateKey = runtime.sessionPrivateKey
        case let .pendingUpgrade(pending):
            lease = pending.lease
            sessionPrivateKey = pending.authSession.sessionPrivateKey
        }
        try lease.validate()
        return try sessionPrivateKey.sharedSecret(with: peerX25519PublicKey)
    }
    
    public func reservePINIterator() async throws -> UInt64 {
        let runtime = try await waitForActiveRuntime()
        try Task.checkCancellation()
        inFlightStorageOps += 1
        defer {
            finishStorageOperation()
        }
        let minimum = runtime.userDefaults.crypto.read(.iterator)
        let iterator = try await runtime.storage.userStore.properties.reservePINIterator(minimum: minimum)
        runtime.userDefaults.crypto.write(iterator + 1, for: .iterator)
        return iterator
    }
    
    // MARK: - Explicit database upgrades
    
    public func needsDatabaseUpgrade() async throws(MixinClientError) -> Bool {
        let access: ActivatedAccess
        do {
            access = try await waitForActivatedAccess()
        } catch let error as MixinClientError {
            throw error
        } catch {
            throw .lifecycleInterrupted
        }
        guard !Task.isCancelled else {
            throw .lifecycleInterrupted
        }
        switch access {
        case .pendingUpgrade:
            return true
        case let .ready(runtime):
            let localVersion = runtime.userDefaults.user.read(.localVersion)
            let needsRebuild = runtime.userDefaults.user.read(.needsRebuildDatabase)
            return localVersion < AppGroupUserDefaults.User.currentVersion || needsRebuild
        }
    }
    
    /// Keeps the app running and the lock held if the user leaves during database upgrades.
    /// Acquire it before the first upgrade, and release it once the upgraded version is saved.
    @MainActor
    public func acquireDatabaseUpgradeKeepAlive() -> ProcessKeepAliveToken {
        lockManager.acquireKeepAliveWithBackgroundTask(.databaseUpgrade(UUID()))
    }
    
    public func upgradeDatabases() async throws(MixinClientError) {
        if let existing = coreUpgradeTask {
            do {
                try await existing.value
                return
            } catch let error as MixinClientError {
                throw error
            } catch {
                throw .lifecycleInterrupted
            }
        }
        let task = Task<Void, any Error> { [self] in
            let access = try await self.waitForActivatedAccess()
            try Task.checkCancellation()
            if case let .ready(runtime) = access {
                let localVersion = runtime.userDefaults.user.read(.localVersion)
                let needsRebuild = runtime.userDefaults.user.read(.needsRebuildDatabase)
                guard localVersion < AppGroupUserDefaults.User.currentVersion || needsRebuild else {
                    return
                }
            }
            let exclusiveStorageID = try await self.lockManager.acquireExclusiveStorageAccess()
            do {
                switch access {
                case let .ready(runtime):
                    try await self.closeStorageForUpgrade(runtime: runtime)
                case .pendingUpgrade:
                    break
                }
                
                guard case let .pendingUpgrade(activePending) = self.status,
                      activePending.runtime.lease.isActive
                else {
                    throw MixinClientError.lifecycleInterrupted
                }
                let pending = activePending.runtime
                let container = self.container
                let managedTaskQueue = self.managedTaskQueue
                let reporter = self.reporter
                let migrationTask = Task<SignedInRuntime, any Error>.detached(priority: .userInitiated) {
                    try SignedInRuntime(
                        resources: pending.resources,
                        authSession: pending.authSession,
                        fileLogSink: pending.fileLogSink,
                        container: container,
                        managedTasks: managedTaskQueue,
                        reporter: reporter,
                        migrationPolicy: .migrate,
                        existingHTTP: pending.http,
                    )
                }
                self.detachedCoreUpgradeTask = migrationTask
                defer {
                    self.detachedCoreUpgradeTask = nil
                }
                var runtime = try await migrationTask.value
                
                guard case let .pendingUpgrade(currentPending) = self.status,
                      currentPending.runtime.lease.id == pending.lease.id,
                      pending.lease.isActive
                else {
                    try? runtime.closeStorage()
                    switch self.status {
                    case .invalidating, .invalidated:
                        throw MixinClientError.clientInvalidated
                    default:
                        throw MixinClientError.lifecycleInterrupted
                    }
                }
                if currentPending.runtime.authSession.account != runtime.account {
                    runtime.authSession = currentPending.runtime.authSession
                    do {
                        try await runtime.storage.userStore.users.save(User(account: runtime.account))
                    } catch {
                        try? runtime.closeStorage()
                        if let storageError = error as? StorageError {
                            throw MixinClientError(storageError)
                        }
                        throw error
                    }
                }
                let stream = await runtime.messaging.events()
                guard case let .pendingUpgrade(latestPending) = self.status,
                      latestPending.runtime.lease.id == pending.lease.id,
                      pending.lease.isActive
                else {
                    try? runtime.closeStorage()
                    switch self.status {
                    case .invalidating, .invalidated:
                        throw MixinClientError.clientInvalidated
                    default:
                        throw MixinClientError.lifecycleInterrupted
                    }
                }
                self.account = runtime.account
                runtime.storage.signalStore.setFatalErrorHandler { [weak self] error in
                    self?.handleSignalStoreFatalError(error)
                }
                latestPending.fatalEventTask?.cancel()
                let relayTask = Task { [weak self, resources = runtime.resources] in
                    for await event in stream {
                        guard let self, !Task.isCancelled else {
                            return
                        }
                        await self.handleMessagingEvent(event, resources: resources)
                    }
                }
                self.status = .active(
                    ActiveRuntime(
                        runtime: runtime,
                        eventRelayTask: relayTask,
                    ),
                )
                await self.lockManager.releaseExclusiveStorageAccess(id: exclusiveStorageID)
                guard case let .active(active) = self.status,
                      active.runtime.lease.id == pending.lease.id,
                      active.runtime.lease.isActive
                else {
                    return
                }
                await self.managedTaskQueue.setAvailability(true, for: .database)
                self.startEnqueuingPendingShares()
                let policyLock = self.queuedWebRTCSignalPolicy
                await runtime.messaging.setQueuedWebRTCSignalPolicy { category in
                    guard let policy = policyLock.withLock({ $0 }) else {
                        return false
                    }
                    return await policy(category)
                }
                if self.shouldRunMessaging {
                    await self.startMessagingIfActive()
                }
            } catch {
                await self.lockManager.releaseExclusiveStorageAccess(id: exclusiveStorageID)
                throw error
            }
        }
        coreUpgradeTask = task
        defer {
            coreUpgradeTask = nil
        }
        do {
            try await task.value
        } catch let error as MixinClientError {
            throw error
        } catch {
            throw .lifecycleInterrupted
        }
    }
    
    /// Keeps the app running and the lock held if the user leaves during a device transfer.
    @MainActor
    public func acquireDeviceTransferKeepAlive() -> ProcessKeepAliveToken {
        lockManager.acquireKeepAliveWithBackgroundTask(.deviceTransfer(UUID()))
    }
    
    /// Replaces the user database with a backup. The databases require an upgrade afterwards.
    /// The current database is untouched if the backup can't be copied.
    public func replaceUserDatabase(withBackupAt backupURL: URL) async throws {
        let databaseURL = container.userDatabaseURL(identityNumber: identityNumber)
        let stagingURL = databaseURL.deletingLastPathComponent()
            .appendingPathComponent("mixin.restoring.db", isDirectory: false)
        defer {
            try? FileManager.default.removeItem(at: stagingURL)
        }
        try await Task.detached(priority: .userInitiated) {
            let manager = FileManager.default
            try manager.createDirectoryIfNotExists(at: stagingURL.deletingLastPathComponent())
            if manager.fileExists(atPath: stagingURL.path) {
                try manager.removeItem(at: stagingURL)
            }
            try manager.copyItem(at: backupURL, to: stagingURL)
        }.value
        
        if let coreUpgradeTask {
            _ = await coreUpgradeTask.result
        }
        let access = try await waitForActivatedAccess()
        try Task.checkCancellation()
        let exclusiveStorageID = try await lockManager.acquireExclusiveStorageAccess()
        do {
            if case let .ready(runtime) = access {
                try await closeStorageForUpgrade(runtime: runtime)
            }
            guard case let .pendingUpgrade(pending) = status, pending.runtime.lease.isActive else {
                throw MixinClientError.lifecycleInterrupted
            }
            let defaults = pending.runtime.userDefaults
            defaults.user[.needsRebuildDatabase] = true
            defaults.database[.isFTSInitialized] = false
            // Remove the WAL as well. SQLite would apply it to the backup.
            try ManagedDatabase.deleteFiles(at: databaseURL, lease: pending.runtime.lease)
            try FileManager.default.moveItem(at: stagingURL, to: databaseURL)
            await lockManager.releaseExclusiveStorageAccess(id: exclusiveStorageID)
        } catch {
            await lockManager.releaseExclusiveStorageAccess(id: exclusiveStorageID)
            throw error
        }
    }
    
    /// Closes the active storage, and leaves the client in `pendingUpgrade`. Requires exclusive storage access.
    private func closeStorageForUpgrade(runtime: SignedInRuntime) async throws {
        guard case let .active(active) = status,
              active.runtime.lease.id == runtime.lease.id,
              runtime.lease.isActive
        else {
            throw MixinClientError.lifecycleInterrupted
        }
        await managedTaskQueue.setAvailability(false, for: .database)
        await active.runtime.webSocket.stop()
        await active.runtime.messaging.teardown()
        await waitForInFlightStorageOperations()
        guard case let .active(current) = status,
              current.runtime.lease.id == runtime.lease.id,
              runtime.lease.isActive
        else {
            throw MixinClientError.lifecycleInterrupted
        }
        for openingTask in current.openingManagedDatabases.values {
            openingTask.cancel()
            _ = await openingTask.result
        }
        try? current.runtime.closeStorage()
        let pending = PendingUpgradeRuntime(
            resources: current.runtime.resources,
            authSession: current.runtime.authSession,
            userDefaults: current.runtime.userDefaults,
            http: current.runtime.http,
            fileLogSink: current.runtime.fileLogSink,
        )
        let fatalEventTask = await startPendingUpgradeFatalEventTask(for: pending)
        guard case let .active(latest) = status, latest.runtime.lease === pending.lease else {
            fatalEventTask.cancel()
            throw MixinClientError.lifecycleInterrupted
        }
        active.eventRelayTask?.cancel()
        status = .pendingUpgrade(
            ActivePendingUpgrade(
                runtime: pending,
                fatalEventTask: fatalEventTask,
            ),
        )
    }
    
    public func needsManagedDatabaseUpgrade(
        _ descriptor: ManagedDatabaseDescriptor,
    ) async throws(MixinClientError) -> Bool {
        let databaseURL = try managedDatabaseURL(for: descriptor)
        let access: ActivatedAccess
        do {
            access = try await waitForActivatedAccess()
        } catch let error as MixinClientError {
            throw error
        } catch {
            throw .lifecycleInterrupted
        }
        guard !Task.isCancelled else {
            throw .lifecycleInterrupted
        }
        let lease: ExclusiveLease
        switch access {
        case let .ready(runtime):
            if runtime.managedDatabases.database(for: descriptor.fileName) != nil {
                return false
            }
            lease = runtime.lease
        case let .pendingUpgrade(pending):
            lease = pending.lease
        }
        guard lease.isActive else {
            throw .lifecycleInterrupted
        }
        let checkID = UUID()
        let reporter = self.reporter
        let task = Task<Bool, any Error>.detached(priority: .userInitiated) {
            do throws(StorageError) {
                let database = try ManagedDatabase(
                    databaseURL: databaseURL,
                    descriptor: descriptor,
                    lease: lease,
                    migrationPolicy: .requireUpToDate,
                )
                try? database.close()
                return false
            } catch .migrationRequiredInMainApp {
                return true
            } catch {
                switch error {
                case .parentDirectoryCreationFailed, .fileCoordinationFailed, .databaseOpenFailed, .migrationFailed, .queryFailed:
                    reporter.report(error: error)
                default:
                    break
                }
                throw MixinClientError(error)
            }
        }
        managedCheckTasks[checkID] = task
        defer {
            managedCheckTasks.removeValue(forKey: checkID)
        }
        do {
            return try await withTaskCancellationHandler {
                try await task.value
            } onCancel: {
                task.cancel()
            }
        } catch let error as MixinClientError {
            throw error
        } catch {
            throw .lifecycleInterrupted
        }
    }
    
    public func upgradeManagedDatabase(
        _ descriptor: ManagedDatabaseDescriptor,
    ) async throws(MixinClientError) {
        let databaseURL = try managedDatabaseURL(for: descriptor)
        let access: ActivatedAccess
        do {
            access = try await waitForActivatedAccess()
        } catch let error as MixinClientError {
            throw error
        } catch {
            throw .lifecycleInterrupted
        }
        guard !Task.isCancelled else {
            throw .lifecycleInterrupted
        }
        let lease: ExclusiveLease
        switch access {
        case let .ready(runtime):
            if runtime.managedDatabases.database(for: descriptor.fileName) != nil {
                return
            }
            lease = runtime.lease
        case let .pendingUpgrade(pending):
            lease = pending.lease
        }
        guard lease.isActive else {
            throw .lifecycleInterrupted
        }
        if let existingTask = managedUpgradeTasks[descriptor.fileName] {
            do {
                try await existingTask.value
                return
            } catch let error as MixinClientError {
                throw error
            } catch {
                throw .lifecycleInterrupted
            }
        }
        let reporter = self.reporter
        let userDefaults = self.userDefaults
        let databaseLogger = self.logs.database
        let lockManager = self.lockManager
        let needsRebuild = userDefaults.user[.needsRebuildDatabase]
        let task = Task<Void, any Error> { [self] in
            let exclusiveStorageID = try await lockManager.acquireExclusiveStorageAccess()
            do {
                let migrationTask = Task<Void, any Error>.detached(priority: .userInitiated) {
                    let database: ManagedDatabase
                    do throws(StorageError) {
                        database = try ManagedDatabase(
                            databaseURL: databaseURL,
                            descriptor: descriptor,
                            lease: lease,
                            migrationPolicy: .migrate,
                            needsRebuild: needsRebuild,
                            onFatalError: { error in
                                if error.requiresDatabaseRebuild {
                                    userDefaults.user[.needsRebuildDatabase] = true
                                }
                                FatalDatabaseError.handle(error, reporter: reporter, logger: databaseLogger)
                            },
                        )
                    } catch {
                        switch error {
                        case .parentDirectoryCreationFailed, .fileCoordinationFailed, .databaseOpenFailed, .migrationFailed, .queryFailed:
                            reporter.report(error: error)
                        default:
                            break
                        }
                        throw MixinClientError(error)
                    }
                    do throws(StorageError) {
                        try database.close()
                    } catch {
                        throw MixinClientError(error)
                    }
                }
                self.detachedManagedUpgradeTasks[descriptor.fileName] = migrationTask
                defer {
                    self.detachedManagedUpgradeTasks.removeValue(forKey: descriptor.fileName)
                }
                try await migrationTask.value
                await lockManager.releaseExclusiveStorageAccess(id: exclusiveStorageID)
            } catch {
                await lockManager.releaseExclusiveStorageAccess(id: exclusiveStorageID)
                throw error
            }
        }
        managedUpgradeTasks[descriptor.fileName] = task
        defer {
            managedUpgradeTasks.removeValue(forKey: descriptor.fileName)
        }
        do {
            try await task.value
        } catch let error as MixinClientError {
            throw error
        } catch {
            throw .lifecycleInterrupted
        }
    }
    
    public nonisolated func finishLoginLogging() {
        fileLogSink.useAccount(identityNumber)
    }
    
    public func logFiles(conversationID: String) async throws -> [URL] {
        _ = try await waitForActiveRuntime()
        await fileLogSink.flush()
        try Task.checkCancellation()
        let directory = container.logURL(identityNumber: identityNumber)
        var domains: [MixinLogDomain] = [.general, .database, .call, .tip, .web3, .route]
        if AttachmentStorageLocation.isSafePathComponent(conversationID) {
            domains.append(.conversation(id: conversationID))
        }
        let files = domains.map { directory.appendingPathComponent($0.filename) }
            + [container.loginLogURL, container.webRTCLogURL(identityNumber: identityNumber)]
        return files.filter { FileManager.default.fileExists(atPath: $0.path) }
    }
    
    public func loginLog() async throws -> String {
        try await fileLogSink.loginLog()
    }
    
    // MARK: - Explicit MessagingEngine control
    
    public func startMessaging() async {
        switch status {
        case .invalidating, .invalidated:
            return
        case .suspended, .pendingUpgrade, .active:
            wantsMessagingRunning = true
        }
        await startMessagingIfActive()
    }
    
    public func beginCallMessaging(id: UUID) async {
        switch status {
        case .invalidating, .invalidated:
            return
        case .suspended, .pendingUpgrade, .active:
            messagingDemandIDs.insert(id)
        }
        await startMessagingIfActive()
    }
    
    public func endCallMessaging(id: UUID) async {
        messagingDemandIDs.remove(id)
        guard !shouldRunMessaging else {
            return
        }
        if case let .active(active) = status {
            let deadline = ContinuousClock.now.advanced(by: .seconds(5))
            await active.runtime.messaging.drainOutgoingForBackground(until: deadline)
        }
        guard !shouldRunMessaging else {
            return
        }
        await teardownMessagingIfActive()
    }
    
    public nonisolated func setQueuedWebRTCSignalPolicy(
        _ policy: (@Sendable (MessageCategory) async -> Bool)?,
    ) {
        queuedWebRTCSignalPolicy.withLock { $0 = policy }
    }
    
    /// Headless bounded sync for silent push: starts MessagingEngine, connects WebSocket,
    /// drains pending messages and flushes ACKs within `timeout`, then stops MessagingEngine
    /// unless foreground `wantsMessagingRunning` or a call messaging demand is active.
    public func syncPendingMessages(timeout: Duration) async throws {
        let runtime = try await waitForActiveRuntime()
        try Task.checkCancellation()
        guard !isClockSkewed, !isSessionRevocationDeferredOrPending else {
            throw MixinClientError.lifecycleInterrupted
        }
        let deadline = ContinuousClock.now.advanced(by: timeout)
        let demandID = UUID()
        messagingDemandIDs.insert(demandID)
        let result: Result<Void, MessagingEngineError>
        do {
            try await runtime.messaging.syncPendingMessages(until: deadline)
            result = .success(())
        } catch {
            result = .failure(error)
        }
        messagingDemandIDs.remove(demandID)
        // The user may have opened the app in the meantime.
        if !shouldRunMessaging {
            await teardownMessagingIfActive()
        }
        try result.get()
    }
    
    /// Headless bounded send for notification replies: makes sure MessagingEngine and WebSocket are
    /// running, waits until the enqueued message leaves `.sending` or `timeout` elapses, then stops
    /// MessagingEngine unless another messaging demand is active.
    ///
    /// Returns the last known status. `.sending` means the message stays queued for the next start,
    /// `nil` means the status is unavailable.
    public func sendEnqueuedMessage(
        id: String,
        timeout: Duration,
    ) async -> MessageStatus? {
        guard case let .active(active) = status else {
            return nil
        }
        let messages = active.runtime.storage.userStore.messages
        let deadline = ContinuousClock.now.advanced(by: timeout)
        let demandID = UUID()
        messagingDemandIDs.insert(demandID)
        await startMessagingIfActive()
        var messageStatus: MessageStatus?
        while true {
            do {
                messageStatus = try await messages.fetch(id: id).flatMap { MessageStatus(rawValue: $0.status) }
            } catch {
                messageStatus = nil
            }
            guard messageStatus == .sending, ContinuousClock.now < deadline else {
                break
            }
            do {
                try await Task.sleep(for: .milliseconds(100))
            } catch {
                break
            }
        }
        messagingDemandIDs.remove(demandID)
        if !shouldRunMessaging {
            await teardownMessagingIfActive()
        }
        return messageStatus
    }
    
    /// Keeps the app running and the database open while a message is being prepared.
    /// Acquire it as soon as the user sends, and release it once the message is enqueued.
    @MainActor
    public func acquireMessageCompositionKeepAlive() -> ProcessKeepAliveToken {
        lockManager.acquireKeepAliveWithBackgroundTask(.messageComposition(UUID()))
    }
    
    public func enqueueMessage(
        _ request: OutgoingMessageRequest,
    ) async throws -> Message {
        let runtime = try await waitForActiveRuntime()
        try Task.checkCancellation()
        inFlightStorageOps += 1
        defer {
            finishStorageOperation()
        }
        return try await runtime.messaging.enqueue(request)
    }
    
    public func withMessaging<T: Sendable>(
        _ operation: @Sendable (MessagingEngine) async throws -> T,
    ) async throws -> T {
        let runtime = try await waitForActiveRuntime()
        try Task.checkCancellation()
        return try await operation(runtime.messaging)
    }
    
    // MARK: - Persistent client-lifetime streams
    
    public func events() -> AsyncStream<MessagingEvent> {
        eventsSync()
    }
    
    /// Synchronously subscribe to events. Subscribe before `readChatSync` to not miss any changes
    /// made after the read.
    public nonisolated func eventsSync() -> AsyncStream<MessagingEvent> {
        eventSubscribers.subscribe()
    }
    
    /// Notifies event subscribers of messages inserted by the app's own transactions, bypassing the
    /// messaging engine. Call it after the transaction is committed.
    public func didInsertLocalMessages(ids: [String], conversationID: String) {
        for id in ids {
            let event: MessagingEvent = .messageInserted(
                messageID: id,
                conversationID: conversationID,
                origin: .local,
            )
            eventSubscribers.yield(event)
        }
    }
    
    /// Notifies event subscribers of an expiration loaded from the server for a conversation which is
    /// not saved locally.
    public func didResolveExpiration(conversationID: String, expireIn: Int64) {
        eventSubscribers.yield(.conversationExpireInChanged(conversationID: conversationID, expireIn: expireIn))
    }
    
    public func lifecycleEvents() -> AsyncStream<LifecycleEvent> {
        let id = UUID()
        let (stream, continuation) = AsyncStream.makeStream(of: LifecycleEvent.self)
        if case .invalidated = status {
            continuation.finish()
            return stream
        }
        lifecycleSubscribers[id] = continuation
        continuation.onTermination = { [weak self] _ in
            Task {
                await self?.removeLifecycleSubscriber(id: id)
            }
        }
        return stream
    }
    
    public func accountUpdates() -> AsyncStream<Account> {
        let id = UUID()
        let (stream, continuation) = AsyncStream.makeStream(of: Account.self)
        if case .invalidated = status {
            continuation.finish()
            return stream
        }
        accountSubscribers[id] = continuation
        continuation.onTermination = { [weak self] _ in
            Task {
                await self?.removeAccountSubscriber(id: id)
            }
        }
        continuation.yield(account)
        return stream
    }
    
    // MARK: - Account updates & exclusive sign-out
    
    @discardableResult
    public func updateAccount(_ account: Account) async throws(MixinClientError) -> Account {
        let access: ActivatedAccess
        do {
            access = try await waitForActivatedAccess()
        } catch let error as MixinClientError {
            throw error
        } catch {
            throw .lifecycleInterrupted
        }
        let updated: Account
        switch access {
        case let .ready(runtime):
            inFlightStorageOps += 1
            defer {
                finishStorageOperation()
            }
            do {
                try await runtime.authenticator.updateAccount(account)
            } catch {
                throw MixinClientError(error)
            }
            do {
                try await runtime.storage.userStore.users.save(User(account: account))
            } catch {
                throw MixinClientError(error)
            }
            if let latestSession = await runtime.authenticator.session,
               case var .active(active) = status,
               active.runtime.lease.id == runtime.lease.id
            {
                active.runtime.authSession = latestSession
                status = .active(active)
                updated = latestSession.account
            } else {
                updated = await runtime.authenticator.session?.account ?? self.account
            }
        case let .pendingUpgrade(pending):
            do {
                try await pending.resources.authenticator.updateAccount(account)
            } catch {
                throw MixinClientError(error)
            }
            if let latestSession = await pending.resources.authenticator.session,
               case var .pendingUpgrade(activePending) = status,
               activePending.runtime.lease.id == pending.lease.id
            {
                activePending.runtime.authSession = latestSession
                status = .pendingUpgrade(activePending)
                updated = latestSession.account
            } else {
                updated = await pending.resources.authenticator.session?.account ?? self.account
            }
        }
        self.account = updated
        for continuation in accountSubscribers.values {
            continuation.yield(updated)
        }
        return updated
    }
    
    @discardableResult
    public func refreshAccount() async throws(MixinClientError) -> Account {
        let fetchedAccount: Account
        do {
            fetchedAccount = try await http.safeMe()
        } catch let error as HTTPClient.HTTPClientError {
            if error == .cancelled {
                throw .lifecycleInterrupted
            }
            throw .http(error)
        } catch let error as MixinClientError {
            throw error
        } catch {
            throw .lifecycleInterrupted
        }
        return try await updateAccount(fetchedAccount)
    }
    
    /// Checks the clock with the server, and resumes network access if it's correct.
    public func resumeFromClockSkew() async throws {
        // `http` is unavailable while the clock is skewed.
        let http = switch try await waitForActivatedAccess() {
        case let .ready(runtime):
            runtime.http
        case let .pendingUpgrade(pending):
            pending.http
        }
        let account = try await http.accountVerifyingClock()
        try await updateAccount(account)
        guard isClockSkewed else {
            return
        }
        // Workers may have exited on cancelled requests. Stop the engine for a clean start.
        await teardownMessagingIfActive()
        isClockSkewed = false
        userDefaults.global[.isClockSkewed] = false
        logs.general.info(category: "MixinClient", message: "Clock skew resolved")
        if !isSessionRevocationDeferredOrPending {
            await managedTaskQueue.resume()
        }
        await startMessagingIfActive()
        emitLifecycleEvent(.didResumeAccess)
    }
    
    /// Defers backend-triggered `.sessionRevoked` sign-outs until all returned tokens are released.
    /// Persists across foreground/background suspension cycles on this client.
    /// User-initiated sign-outs are never deferred.
    public nonisolated func deferSessionRevocation() -> SessionRevocationDeferral {
        let id = UUID()
        sessionRevocationDeferralState.withLock { state in
            state.activeIDs.insert(id)
        }
        return SessionRevocationDeferral { [weak self] in
            guard let self else {
                return false
            }
            let reasonToSignOut: SignOutReason? = self.sessionRevocationDeferralState.withLock { state in
                guard state.activeIDs.remove(id) != nil else {
                    return nil
                }
                guard state.activeIDs.isEmpty, let deferredReason = state.deferredReason else {
                    return nil
                }
                state.deferredReason = nil
                state.hasPendingSignOut = true
                return deferredReason
            }
            guard let reasonToSignOut else {
                return false
            }
            Task { [weak self] in
                await self?.performDeferredSignOut(reason: reasonToSignOut)
            }
            return true
        }
    }
    
    /// Exclusive, lock-held sign-out. Guarantees persisted credentials are cleared before emitting
    /// `.invalidated(reason)`. Throws if lock acquisition or credential clearing fails so callers
    /// can report and retry.
    public func signOut(reason: SignOutReason) async throws(MixinClientError) {
        switch status {
        case .invalidating, .invalidated:
            return
        case .suspended, .pendingUpgrade, .active:
            break
        }
        if let existing = signOutTask {
            do {
                try await existing.value
                return
            } catch let error as MixinClientError {
                throw error
            } catch {
                throw .lifecycleInterrupted
            }
        }
        if case .sessionRevoked = reason,
           await recordDeferredSessionRevocationIfActive(reason: reason)
        {
            return
        }
        let metadata = Self.signOutMetadata(for: reason)
        
        // A lock timeout must still leave a diagnostic in this account, even during PIN setup.
        let accountSink = FileLogSink(
            container: container,
            profile: .mainApp,
            destination: .account(identityNumber),
        )
        let logger = MixinLogger(domain: .general, fileLogSink: accountSink)
        logger.info(category: "MixinClient", message: "Sign-out requested", metadata: metadata)
        let task = Task<Void, any Error> { [lockManager, self] in
            do {
                try await lockManager.commitSignOut(from: self, reason: reason)
            } catch {
                if case .invalidated = status {
                    // Cleanup errors have already been logged before invalidation.
                } else {
                    logger.error(category: "MixinClient", message: "Sign-out failed", metadata: metadata)
                    await accountSink.flush()
                }
                throw error
            }
        }
        signOutTask = task
        do {
            try await task.value
        } catch let error as MixinClientError {
            if case .invalidated = status {
                // Persisted credentials cleared and client invalidated; propagate secondary cleanup error.
            } else {
                signOutTask = nil
            }
            throw error
        } catch {
            if case .invalidated = status {
                // Keep invalidated state.
            } else {
                signOutTask = nil
            }
            throw .lifecycleInterrupted
        }
    }
    
    // MARK: - Internal sign-in / sign-out hooks (called inside ProcessLockManager exclusive transition)
    
    func saveSignedInAccountUserIfStorageReady(_ account: Account) async throws(MixinClientError) {
        switch status {
        case let .active(active):
            do {
                try await active.runtime.storage.userStore.users.save(User(account: account))
            } catch {
                throw MixinClientError(error)
            }
        case .pendingUpgrade:
            break
        case .suspended, .invalidating, .invalidated:
            throw .lifecycleInterrupted
        }
    }
    
    func invalidate(timeout: Duration) async {
        await deactivate(timeout: timeout)
        userDefaultsAccess.invalidate()
        status = .invalidated
        sessionRevocationDeferralState.withLock { state in
            state.deferredReason = nil
            state.hasPendingSignOut = false
        }
        messagingDemandIDs.removeAll()
        pendingShareObservation = nil
        queuedWebRTCSignalPolicy.withLock { $0 = nil }
        networkObservation.cancel()
        await managedTaskQueue.stop()
        resumeAllReadyWaiters(with: .failure(MixinClientError.clientInvalidated))
        eventSubscribers.finish()
        for continuation in lifecycleSubscribers.values {
            continuation.finish()
        }
        lifecycleSubscribers.removeAll()
        for continuation in accountSubscribers.values {
            continuation.finish()
        }
        accountSubscribers.removeAll()
    }
    
    /// Executes sign-out strictly under a held lock and active `lease`.
    /// Throws if persisted credentials cannot be cleared (leaving the client retryable, not `.invalidated`).
    /// Returns an optional secondary cleanup error if credentials cleared cleanly but local storage cleanup failed.
    func executeSignOutUnderLock(
        lease: ExclusiveLease,
        reason: SignOutReason,
    ) async throws(MixinClientError) -> MixinClientError? {
        if case .invalidated = status {
            return nil
        }
        guard lease.isActive else {
            throw .lifecycleInterrupted
        }
        
        let previousActive: ActiveRuntime?
        let previousPending: ActivePendingUpgrade?
        switch status {
        case let .active(active):
            active.eventRelayTask?.cancel()
            previousActive = active
            previousPending = nil
        case let .pendingUpgrade(pending):
            pending.fatalEventTask?.cancel()
            previousActive = nil
            previousPending = pending
        case .suspended:
            previousActive = nil
            previousPending = nil
        case .invalidating, .invalidated:
            return nil
        }
        
        let previousWantsMessaging = wantsMessagingRunning
        wantsMessagingRunning = false
        status = .invalidating
        resumeAllReadyWaiters(with: .failure(MixinClientError.clientInvalidated))
        await managedTaskQueue.setAvailability(false, for: [.database, .keychain])
        
        var firstCleanupError: MixinClientError?
        let authenticatorToSignOut: Authenticator
        
        if let active = previousActive {
            let runtime = active.runtime
            await runtime.webSocket.stop()
            await runtime.messaging.teardown()
            await waitForInFlightStorageOperations()
            await interruptAndDrainDetachedStorageTasks()
            
            do {
                try await runtime.storage.userStore.participantSessions.clearSentSenderKey(
                    sessionID: runtime.account.sessionID,
                )
                try await runtime.storage.userStore.properties.delete(
                    key: .iterator,
                )
            } catch {
                firstCleanupError = firstCleanupError ?? MixinClientError(error)
            }
            
            runtime.userDefaults.crypto.clearAll()
            
            do {
                try runtime.managedDatabases.closeAll()
            } catch {
                firstCleanupError = firstCleanupError ?? MixinClientError(error)
            }
            for task in active.openingManagedDatabases.values {
                task.cancel()
                _ = await task.result
            }
            do {
                try runtime.closeStorage()
            } catch {
                firstCleanupError = firstCleanupError ?? MixinClientError(error)
            }
            
            authenticatorToSignOut = runtime.authenticator
        } else {
            await interruptAndDrainDetachedStorageTasks()
            let resources: UnlockedResources
            if let pending = previousPending {
                resources = pending.runtime.resources
            } else {
                do {
                    resources = try UnlockedResources(lease: lease)
                } catch {
                    wantsMessagingRunning = previousWantsMessaging
                    status = .suspended
                    throw error
                }
            }
            
            do {
                let storage = try StorageCluster(
                    container: container,
                    identityNumber: identityNumber,
                    lease: lease,
                    userDefaults: resources.userDefaults.scoped(to: identityNumber),
                    migrationPolicy: .requireUpToDate,
                    // Finish signing out even if a table is lost.
                    onFatalError: nil,
                )
                do {
                    try await storage.userStore.participantSessions.clearSentSenderKey(
                        sessionID: sessionID,
                    )
                    try await storage.userStore.properties.delete(
                        key: .iterator,
                    )
                } catch {
                    firstCleanupError = firstCleanupError ?? MixinClientError(error)
                }
                do {
                    try storage.close()
                } catch {
                    firstCleanupError = firstCleanupError ?? MixinClientError(error)
                }
            } catch StorageError.migrationRequiredInMainApp {
                // The next sign-in resets the login state after the upgrade.
            } catch {
                firstCleanupError = firstCleanupError ?? MixinClientError(error)
            }
            
            resources.userDefaults.crypto.clearAll()
            
            authenticatorToSignOut = resources.authenticator
        }
        
        // Persisted credentials MUST be cleared before invalidating the client.
        do {
            try await authenticatorToSignOut.signOut()
        } catch {
            // Signal flags are cleared. Keep messaging stopped until the next launch uploads new keys.
            messagingDemandIDs.removeAll()
            status = .suspended
            throw MixinClientError(error)
        }
        
        // Keep it until the credentials are removed, a failed sign-out still needs it.
        do {
            try ManagedDatabase.deleteFiles(at: container.signalDatabaseURL, lease: lease)
        } catch {
            firstCleanupError = firstCleanupError ?? MixinClientError(error)
        }
        
        PendingShareStore(
            accountDirectoryURL: container.accountURL(identityNumber: identityNumber),
        ).removeAll()
        
        userDefaults.global.remove(.appsFlyerReferralCode)
        userDefaults.global.remove(.appsFlyerReferralCodeSavedAt)
        
        fileLogSink.useAccount(identityNumber)
        userDefaultsAccess.invalidate()
        if firstCleanupError != nil {
            logs.general.warning(category: "MixinClient", message: "Sign-out cleanup incomplete")
        }
        logs.general.info(category: "MixinClient", message: "Sign-out completed")
        await fileLogSink.flush()
        status = .invalidated
        sessionRevocationDeferralState.withLock { state in
            state.deferredReason = nil
            state.hasPendingSignOut = false
        }
        messagingDemandIDs.removeAll()
        pendingShareObservation = nil
        queuedWebRTCSignalPolicy.withLock { $0 = nil }
        networkObservation.cancel()
        await managedTaskQueue.stop()
        
        emitLifecycleEvent(.invalidated(reason))
        eventSubscribers.finish()
        for continuation in lifecycleSubscribers.values {
            continuation.finish()
        }
        lifecycleSubscribers.removeAll()
        for continuation in accountSubscribers.values {
            continuation.finish()
        }
        accountSubscribers.removeAll()
        
        return firstCleanupError
    }
    
    // MARK: - ProcessLockParticipant
    
    func activate(
        lease: ExclusiveLease,
        container: AppGroupContainer,
    ) async throws(MixinClientError) {
        switch status {
        case .invalidating, .invalidated:
            throw .clientInvalidated
        case .suspended, .pendingUpgrade, .active:
            break
        }
        let resources = try UnlockedResources(lease: lease)
        guard let authSession = await resources.authenticator.session else {
            throw .notSignedIn
        }
        guard authSession.account.userID == userID,
              authSession.account.sessionID == sessionID
        else {
            throw .auth(.sessionMismatch)
        }
        try await activate(
            resources: resources,
            authSession: authSession,
            container: container,
        )
    }
    
    func activate(
        resources: UnlockedResources,
        authSession: Authenticator.Session,
        container: AppGroupContainer,
    ) async throws(MixinClientError) {
        switch status {
        case .invalidating, .invalidated:
            throw .clientInvalidated
        case .suspended, .pendingUpgrade, .active:
            break
        }
        let isResuming = hasActivatedOnce
        // Set before the last exit, or by an extension while this client was suspended.
        if resources.userDefaults.global[.isClockSkewed] {
            isClockSkewed = true
            await managedTaskQueue.suspend()
        }
        do throws(MixinClientError) {
            let runtime = try SignedInRuntime(
                resources: resources,
                authSession: authSession,
                fileLogSink: fileLogSink,
                container: container,
                managedTasks: managedTaskQueue,
                reporter: reporter,
                migrationPolicy: .requireUpToDate,
                existingHTTP: nil,
            )
            account = runtime.account
            runtime.storage.signalStore.setFatalErrorHandler { [weak self] error in
                self?.handleSignalStoreFatalError(error)
            }
            
            let stream = await runtime.messaging.events()
            let relayTask = Task { [weak self, resources = runtime.resources] in
                for await event in stream {
                    guard let self, !Task.isCancelled else {
                        return
                    }
                    await self.handleMessagingEvent(event, resources: resources)
                }
            }
            hasActivatedOnce = true
            status = .active(
                ActiveRuntime(
                    runtime: runtime,
                    eventRelayTask: relayTask,
                ),
            )
            resumeAllReadyWaiters(with: .success(.ready(runtime)))
            await managedTaskQueue.setAvailability(true, for: [.database, .keychain])
            let policyLock = queuedWebRTCSignalPolicy
            await runtime.messaging.setQueuedWebRTCSignalPolicy { category in
                guard let policy = policyLock.withLock({ $0 }) else {
                    return false
                }
                return await policy(category)
            }
            if shouldRunMessaging {
                await startMessagingIfActive()
            }
            startEnqueuingPendingShares()
            if isResuming {
                emitLifecycleEvent(isClockSkewed ? .clockSkewDetected : .didResumeAccess)
            }
        } catch .requiresUpdate {
            await lockManager.requireUpdate()
            throw .requiresUpdate
        } catch .migrationRequiredInMainApp {
            let pending = PendingUpgradeRuntime(
                resources: resources,
                authSession: authSession,
                fileLogSink: fileLogSink,
            )
            account = pending.authSession.account
            let fatalEventTask = await startPendingUpgradeFatalEventTask(for: pending)
            hasActivatedOnce = true
            status = .pendingUpgrade(
                ActivePendingUpgrade(
                    runtime: pending,
                    fatalEventTask: fatalEventTask,
                ),
            )
            resumeAllReadyWaiters(with: .success(.pendingUpgrade(pending)))
            await managedTaskQueue.setAvailability(true, for: .keychain)
            if isResuming {
                emitLifecycleEvent(isClockSkewed ? .clockSkewDetected : .didResumeAccess)
            }
        }
    }
    
    func prepareForSuspension(deadline: ContinuousClock.Instant) async {
        // Never wait for `coreUpgradeTask` or `managedUpgradeTasks` here. They release the exclusive
        // storage access before finishing, which waits for the current lock transition to end.
        // `acquireDatabaseUpgradeKeepAlive()` defers the suspension until upgrades finish.
        guard case let .active(active) = status else {
            return
        }
        await active.runtime.messaging.drainOutgoingForBackground(until: deadline)
    }
    
    func deactivate(timeout: Duration) async {
        switch status {
        case let .active(active):
            status = .suspended
            await managedTaskQueue.setAvailability(false, for: [.database, .keychain])
            active.eventRelayTask?.cancel()
            
            let gate = await lockManager.currentSuspensionGate()
            let watchdog = Task { [weak self] in
                try await Task.sleep(for: timeout)
                gate.interrupt()
                await self?.resumeAllStorageDrainWaiters()
            }
            
            await active.runtime.webSocket.stop()
            await active.runtime.messaging.teardown()
            await waitForInFlightStorageOperations()
            active.runtime.lease.revoke()
            await interruptAndDrainDetachedStorageTasks()
            try? active.runtime.managedDatabases.closeAll()
            if !active.openingManagedDatabases.isEmpty {
                StorageCluster.postSuspendNotification()
                for task in active.openingManagedDatabases.values {
                    task.cancel()
                    _ = await task.result
                }
            }
            try? active.runtime.closeStorage()
            await active.runtime.fileLogSink.flush()
            watchdog.cancel()
            _ = await watchdog.result
        case let .pendingUpgrade(pending):
            status = .suspended
            await managedTaskQueue.setAvailability(false, for: .keychain)
            pending.fatalEventTask?.cancel()
            
            let gate = await lockManager.currentSuspensionGate()
            let watchdog = Task {
                try await Task.sleep(for: timeout)
                gate.interrupt()
            }
            
            pending.runtime.lease.revoke()
            await interruptAndDrainDetachedStorageTasks()
            await pending.runtime.fileLogSink.flush()
            watchdog.cancel()
            _ = await watchdog.result
        case .suspended, .invalidating, .invalidated:
            break
        }
    }
    
    func lockStateDidChange(_ state: ProcessLockManager.State) async {
        switch state {
        case .protectedDataUnavailable:
            resumeAllReadyWaiters(with: .failure(MixinClientError.protectedDataUnavailable))
        case let .failed(error):
            resumeAllReadyWaiters(with: .failure(error))
        case .released, .acquiring, .held, .draining, .releasing:
            break
        }
    }
    
    // MARK: - Private helpers
    
    private func startEnqueuingPendingShares() {
        if pendingShareObservation == nil {
            pendingShareObservation = DarwinNotificationCenter.shared.observe(.didStagePendingShare) { [weak self] in
                Task {
                    await self?.enqueuePendingShares()
                }
            }
        }
        // Runs outside of the current lock transition, which must not wait for storage operations.
        Task { [weak self] in
            await self?.enqueuePendingShares()
        }
    }
    
    private func enqueuePendingShares() async {
        needsEnqueuePendingShares = true
        guard !isEnqueuingPendingShares else {
            return
        }
        isEnqueuingPendingShares = true
        defer {
            isEnqueuingPendingShares = false
        }
        while needsEnqueuePendingShares {
            needsEnqueuePendingShares = false
            do {
                let shares = try await withInFlightStorageOperation { runtime in
                    try await runtime.messaging.enqueuePendingShares()
                }
                for (id, messageIDs) in shares {
                    Task { [weak self] in
                        await self?.reportPendingShareSent(id: id, messageIDs: messageIDs)
                    }
                }
            } catch {
                // Staged shares are kept for the next activation.
                if !MixinClientError.isLifecycleInterruption(error) {
                    logs.general.error(
                        category: "MixinClient",
                        message: "Failed to enqueue pending shares: \(error)",
                    )
                }
            }
        }
    }
    
    /// Tells the Share Extension when no message of the share is waiting to be sent.
    /// The extension stops waiting before this timeout.
    private func reportPendingShareSent(id: String, messageIDs: [String]) async {
        let deadline = ContinuousClock.now.advanced(by: .seconds(15))
        while ContinuousClock.now < deadline {
            do {
                let messages = try await withInFlightStorageOperation { runtime in
                    try await runtime.storage.userStore.messages.fetch(ids: messageIDs)
                }
                guard messages.contains(where: { $0.status == MessageStatus.sending.rawValue }) else {
                    DarwinNotificationCenter.shared.post(.pendingShare(id: id, status: .sent))
                    return
                }
                try await Task.sleep(for: .milliseconds(200))
            } catch {
                return
            }
        }
    }
    
    private func startMessagingIfActive() async {
        guard shouldRunMessaging, case let .active(active) = status, active.runtime.lease.isActive else {
            return
        }
        await active.runtime.messaging.start()
        guard shouldRunMessaging, case let .active(current) = status, current.runtime.lease.isActive else {
            return
        }
        await current.runtime.webSocket.start()
        // The runtime may have been stopped while its connection was starting.
        guard shouldRunMessaging,
              case let .active(latest) = status,
              latest.runtime.lease === current.runtime.lease
        else {
            await current.runtime.webSocket.stop()
            return
        }
    }
    
    private func teardownMessagingIfActive() async {
        guard case let .active(active) = status else {
            return
        }
        await active.runtime.webSocket.stop()
        await active.runtime.messaging.teardown()
        // Messaging may have been demanded again during the teardown.
        await startMessagingIfActive()
    }
    
    private nonisolated func handleSignalStoreFatalError(_ error: StorageError) {
        reporter.report(error: error)
        logs.general.error(category: "MixinClient", message: "Signal store fatal error: \(error)")
        Task { [weak self] in
            try? await self?.signOut(reason: .sessionRevoked(path: "signal_database", requestID: nil))
        }
    }
    
    private func handleMessagingEvent(_ event: MessagingEvent, resources: UnlockedResources) async {
        eventSubscribers.yield(event)
        guard case let .fatal(failure) = event else {
            return
        }
        await handleFatalEvent(failure, resources: resources)
    }
    
    func handleFatalEvent(_ event: MessagingFatalEvent, resources: UnlockedResources) async {
        switch event {
        case .http(.requiresUpdate), .webSocket(.requiresUpdate):
            if resources.recordRequiredUpdate() {
                await lockManager.requireUpdate()
            }
        case let .http(.clockSkewDetected(_, offset)),
             let .webSocket(.handshakeFailed(.clockSkewDetected(_, offset))):
            guard !isClockSkewed, resources.recordClockSkew() else {
                return
            }
            isClockSkewed = true
            logs.general.error(category: "MixinClient", message: "Clock skew detected, offset: \(offset)")
            emitLifecycleEvent(.clockSkewDetected)
            await managedTaskQueue.suspend()
            await teardownMessagingIfActive()
        case let .http(.unauthorized(path, requestID)):
            let reason: SignOutReason = .sessionRevoked(path: path, requestID: requestID)
            if !(await recordDeferredSessionRevocationIfActive(reason: reason)) {
                Task { [weak self] in
                    try? await self?.signOut(reason: reason)
                }
            }
        case .webSocket(.handshakeFailed(.invalidAuthorization)):
            let reason: SignOutReason = .sessionRevoked(path: "blaze", requestID: nil)
            if !(await recordDeferredSessionRevocationIfActive(reason: reason)) {
                Task { [weak self] in
                    try? await self?.signOut(reason: reason)
                }
            }
        case .webSocket(.signingFailed),
             .webSocket(.handshakeFailed(.requestDispatchDelayed)),
             .webSocket(.handshakeFailed(.internalServerError)):
            break
        }
    }
    
    private static func signOutMetadata(for reason: SignOutReason) -> [String: String] {
        switch reason {
        case .userInitiated:
            return ["reason": "userInitiated"]
        case let .sessionRevoked(path, requestID):
            var metadata = ["reason": "sessionRevoked"]
            if let path {
                metadata["path"] = path
            }
            if let requestID {
                metadata["requestID"] = requestID
            }
            return metadata
        }
    }
    
    private func recordDeferredSessionRevocationIfActive(
        reason: SignOutReason,
    ) async -> Bool {
        let deferral: (isActive: Bool, isFirst: Bool) = sessionRevocationDeferralState.withLock { state in
            guard !state.activeIDs.isEmpty else {
                return (false, false)
            }
            let isFirst = state.deferredReason == nil && !state.hasPendingSignOut
            state.hasPendingSignOut = false
            if state.deferredReason == nil {
                state.deferredReason = reason
            }
            return (true, isFirst)
        }
        guard deferral.isActive else {
            return false
        }
        if deferral.isFirst {
            logs.general.info(
                category: "MixinClient",
                message: "Deferring session revocation",
                metadata: Self.signOutMetadata(for: reason),
            )
            await managedTaskQueue.suspend()
            await teardownMessagingIfActive()
        }
        return true
    }
    
    private func performDeferredSignOut(reason: SignOutReason) async {
        do {
            try await signOut(reason: reason)
        } catch {
            if case .invalidated = status {
                return
            }
            let shouldResumeNetwork: Bool = sessionRevocationDeferralState.withLock { state in
                state.hasPendingSignOut = false
                if !state.activeIDs.isEmpty {
                    state.deferredReason = state.deferredReason ?? reason
                    return false
                }
                return true
            }
            if shouldResumeNetwork, !isClockSkewed {
                await managedTaskQueue.resume()
                await startMessagingIfActive()
            }
        }
    }
    
    private func managedDatabaseURL(
        for descriptor: ManagedDatabaseDescriptor,
    ) throws(MixinClientError) -> URL {
        guard !descriptor.fileName.isEmpty,
              !descriptor.fileName.contains("/"),
              descriptor.fileName != ".",
              descriptor.fileName != ".."
        else {
            throw .storage(
                .databaseOpenFailed("Invalid managed database file name: \(descriptor.fileName)"),
            )
        }
        return container
            .accountURL(identityNumber: identityNumber)
            .appendingPathComponent(descriptor.fileName, isDirectory: false)
    }
    
    private func startPendingUpgradeFatalEventTask(
        for pending: PendingUpgradeRuntime,
    ) async -> Task<Void, Never> {
        let stream = await pending.http.fatalEvents()
        return Task { [weak self, resources = pending.resources] in
            for await event in stream {
                guard let self, !Task.isCancelled else {
                    return
                }
                await self.handleFatalEvent(.http(event), resources: resources)
            }
        }
    }
    
    /// Called within a lock transition. Only wait for the detached database work. Waiting for the whole
    /// upgrade is a deadlock, because it needs another transition to release the exclusive storage access.
    private func interruptAndDrainDetachedStorageTasks() async {
        let hasDetachedTasks = detachedCoreUpgradeTask != nil
            || !detachedManagedUpgradeTasks.isEmpty
            || !managedCheckTasks.isEmpty
        guard hasDetachedTasks else {
            return
        }
        StorageCluster.postSuspendNotification()
        if let migrationTask = detachedCoreUpgradeTask {
            migrationTask.cancel()
            if case let .success(runtime) = await migrationTask.result {
                try? runtime.closeStorage()
            }
        }
        let upgradeTasks = Array(detachedManagedUpgradeTasks.values)
        for task in upgradeTasks {
            task.cancel()
            _ = await task.result
        }
        let checkTasks = Array(managedCheckTasks.values)
        for task in checkTasks {
            task.cancel()
            _ = await task.result
        }
    }
    
    private func waitForActivatedAccess() async throws -> ActivatedAccess {
        switch status {
        case let .active(active):
            return .ready(active.runtime)
        case let .pendingUpgrade(pending):
            return .pendingUpgrade(pending.runtime)
        case .invalidating, .invalidated:
            throw MixinClientError.clientInvalidated
        case .suspended:
            break
        }
        switch lockManager.currentState {
        case .protectedDataUnavailable:
            throw MixinClientError.protectedDataUnavailable
        case let .failed(error):
            throw error
        case .released, .acquiring, .held, .draining, .releasing:
            break
        }
        
        let waiterID = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                switch self.status {
                case let .active(active):
                    continuation.resume(returning: .ready(active.runtime))
                case let .pendingUpgrade(pending):
                    continuation.resume(returning: .pendingUpgrade(pending.runtime))
                case .invalidating, .invalidated:
                    continuation.resume(throwing: MixinClientError.clientInvalidated)
                case .suspended:
                    if Task.isCancelled {
                        continuation.resume(throwing: CancellationError())
                        return
                    }
                    self.readyWaiters[waiterID] = continuation
                }
            }
        } onCancel: {
            Task { [weak self] in
                await self?.resumeReadyWaiter(id: waiterID, with: .failure(CancellationError()))
            }
        }
    }
    
    func waitForActiveRuntime() async throws -> SignedInRuntime {
        switch try await waitForActivatedAccess() {
        case let .ready(runtime):
            return runtime
        case .pendingUpgrade:
            throw MixinClientError.migrationRequiredInMainApp
        }
    }
    
    func withInFlightStorageOperation<T: Sendable>(
        _ operation: @Sendable (SignedInRuntime) async throws -> T,
    ) async throws -> T {
        let runtime = try await waitForActiveRuntime()
        try Task.checkCancellation()
        inFlightStorageOps += 1
        defer {
            finishStorageOperation()
        }
        return try await operation(runtime)
    }
    
    private func finishStorageOperation() {
        inFlightStorageOps = max(0, inFlightStorageOps - 1)
        if inFlightStorageOps == 0 {
            resumeAllStorageDrainWaiters()
        }
    }
    
    private func resumeAllStorageDrainWaiters() {
        guard !storageDrainWaiters.isEmpty else {
            return
        }
        let waiters = storageDrainWaiters
        storageDrainWaiters.removeAll()
        for continuation in waiters {
            continuation.resume()
        }
    }
    
    private func waitForInFlightStorageOperations() async {
        guard inFlightStorageOps > 0 else {
            return
        }
        await withCheckedContinuation { continuation in
            if inFlightStorageOps == 0 {
                continuation.resume()
            } else {
                storageDrainWaiters.append(continuation)
            }
        }
    }
    
    private func emitLifecycleEvent(_ event: LifecycleEvent) {
        for continuation in lifecycleSubscribers.values {
            continuation.yield(event)
        }
    }
    
    private func resumeReadyWaiter(
        id: UUID,
        with result: Result<ActivatedAccess, any Error>,
    ) {
        guard let continuation = readyWaiters.removeValue(forKey: id) else {
            return
        }
        continuation.resume(with: result)
    }
    
    private func resumeAllReadyWaiters(
        with result: Result<ActivatedAccess, any Error>,
    ) {
        guard !readyWaiters.isEmpty else {
            return
        }
        let waiters = Array(readyWaiters.values)
        readyWaiters.removeAll()
        for continuation in waiters {
            continuation.resume(with: result)
        }
    }
    
    private func removeLifecycleSubscriber(id: UUID) {
        lifecycleSubscribers.removeValue(forKey: id)
    }
    
    private func removeAccountSubscriber(id: UUID) {
        accountSubscribers.removeValue(forKey: id)
    }
    
}
