import Foundation
import os

public enum ProcessKeepAliveReason: Hashable, Sendable {
    case foreground
    case activeCall(UUID)
    case silentPush(UUID)
    case notificationReply(UUID)
    case voipPush(UUID)
    case messageComposition(UUID)
    case databaseUpgrade(UUID)
    case deviceTransfer(UUID)
}

public final class ProcessKeepAliveToken: Sendable {
    
    public let reason: ProcessKeepAliveReason
    
    private let releaseAction: OSAllocatedUnfairLock<(@Sendable () -> Void)?>
    
    init(
        reason: ProcessKeepAliveReason,
        onRelease: @escaping @Sendable () -> Void,
    ) {
        self.reason = reason
        self.releaseAction = OSAllocatedUnfairLock(initialState: onRelease)
    }
    
    deinit {
        release()
    }
    
    public func release() {
        let action: (@Sendable () -> Void)? = releaseAction.withLock { current in
            let existing = current
            current = nil
            return existing
        }
        action?()
    }
    
}

protocol ProcessLockParticipant: AnyObject, Sendable {
    func activate(lease: ExclusiveLease, container: AppGroupContainer) async throws(MixinClientError)
    func prepareForSuspension(deadline: ContinuousClock.Instant) async
    func deactivate(timeout: Duration) async
    func invalidate(timeout: Duration) async
    func lockStateDidChange(_ state: ProcessLockManager.State) async
}

public actor ProcessLockManager {
    
    public enum State: Equatable, Sendable {
        case released
        case acquiring
        case held(leaseID: UUID)
        case draining
        case releasing
        case protectedDataUnavailable
        case failed(MixinClientError)
    }
    
    public enum InitialClient: Sendable {
        case onboarding(OnboardingClient)
        case signedIn(MixinClient)
    }
    
    public struct LaunchMetadata: Sendable, Equatable {
        public let firstLaunchDate: Date
        public let isFirstLaunch: Bool
    }
    
    private enum InternalDemand: Hashable, Sendable {
        case publicReason(ProcessKeepAliveReason)
        case exclusiveOperation(UUID)
    }
    
    private struct HeldLock {
        let handle: ProcessRuntimeLockHandle
        var lease: ExclusiveLease
        let generation: UInt64
    }
    
    private struct ActiveWait {
        let cancelOnNewDemand: Bool
        let cancel: @Sendable () -> Void
    }
    
    private struct PendingReconcile {
        var requested: UInt64 = 0
        var completed: UInt64 = 0
        
        var isPending: Bool {
            requested != completed
        }
    }
    
    public nonisolated var currentState: State {
        publishedState.withLock { $0 }
    }
    
    nonisolated var hasPendingActivation: Bool {
        let hasDemands = activeDemands.withLock { !$0.isEmpty }
        let isPending = pendingReconcile.withLock { $0.isPending }
        return hasDemands && isPending
    }
    
    public nonisolated var launchMetadata: LaunchMetadata? {
        cachedLaunchMetadata.withLock { $0 }
    }
    
    public var state: State {
        publishedState.withLock { $0 }
    }
    
    private let configuration: MixinClientConfiguration
    private let container: AppGroupContainer
    private let lifecycleDriver: AppLifecycleDriver
    private let reporter: MixinErrorReporter
    private let suspensionGate = SuspensionGate()
    private let publishedState = OSAllocatedUnfairLock<State>(initialState: .released)
    private let cachedLaunchMetadata = OSAllocatedUnfairLock<LaunchMetadata?>(initialState: nil)
    private let activeDemands = OSAllocatedUnfairLock<[UUID: InternalDemand]>(initialState: [:])
    private let foregroundTokenID = UUID()
    private let initialLifecycleTask = OSAllocatedUnfairLock<Task<Void, Never>?>(initialState: nil)
    private let lifecycleObservationTask = OSAllocatedUnfairLock<Task<Void, Never>?>(initialState: nil)
    private let cancellableWaitTask = OSAllocatedUnfairLock<ActiveWait?>(initialState: nil)
    private let pendingReconcile = OSAllocatedUnfairLock<PendingReconcile>(initialState: PendingReconcile())
    private let backgroundGraceDeadline = OSAllocatedUnfairLock<ContinuousClock.Instant?>(initialState: nil)
    
    private var requiresUpdate = false
    private var heldLock: HeldLock?
    private var exclusiveStorageHolderIDs: Set<UUID> = []
    private var participant: (any ProcessLockParticipant)?
    private var lifecycleGeneration: UInt64 = 0
    private var transitionQueue: [CheckedContinuation<Void, Never>] = []
    private var reconcileScheduled = false
    private var stateSubscribers: [UUID: AsyncStream<State>.Continuation] = [:]
    private var heldWaiters: [UUID: CheckedContinuation<Void, any Error>] = [:]
    private var releaseWaiters: [UUID: CheckedContinuation<Void, Never>] = [:]
    private var releaseOrDemandWaiters: [UUID: CheckedContinuation<Void, Never>] = [:]
    
    public init(reporter: MixinErrorReporter) throws(MixinClientError) {
        try self.init(
            configuration: .mainApp(),
            lifecycleDriver: AppLifecycleDriver(),
            reporter: reporter,
        )
    }
    
    public init(
        configuration: MixinClientConfiguration,
        reporter: MixinErrorReporter,
    ) throws(MixinClientError) {
        try self.init(
            configuration: configuration,
            lifecycleDriver: AppLifecycleDriver(),
            reporter: reporter,
        )
    }
    
    public init(
        configuration: MixinClientConfiguration,
        lifecycleDriver: AppLifecycleDriver,
        reporter: MixinErrorReporter,
    ) throws(MixinClientError) {
        let container = try configuration.resolveContainer()
        self.init(
            container: container,
            configuration: configuration,
            lifecycleDriver: lifecycleDriver,
            reporter: reporter,
        )
    }
    
    init(
        container: AppGroupContainer,
        configuration: MixinClientConfiguration,
        lifecycleDriver: AppLifecycleDriver,
        reporter: MixinErrorReporter,
    ) {
        self.container = container
        self.configuration = configuration
        self.lifecycleDriver = lifecycleDriver
        self.reporter = reporter
        
        let events = lifecycleDriver.lifecycleEvents(
            onWillEnterForeground: { [weak self] in
                self?.setForegroundDemandSync(active: true)
            },
            onDidEnterBackground: { [weak self] in
                self?.setForegroundDemandSync(active: false)
            },
            onBackgroundTimeExpired: { [weak self] in
                self?.interruptForSuspensionIfNotDemanded()
            },
        )
        let bootstrapTask = Task<Void, Never> { [weak self] in
            let initialState = await lifecycleDriver.initialApplicationState
            if initialState != .background {
                self?.setForegroundDemandSync(active: true)
                await self?.scheduleReconcile()
            }
        }
        initialLifecycleTask.withLock { $0 = bootstrapTask }
        let observeTask = Task<Void, Never> { [weak self] in
            await bootstrapTask.value
            for await event in events {
                guard let self, !Task.isCancelled else {
                    return
                }
                switch event {
                case .willEnterForeground:
                    self.setForegroundDemandSync(active: true)
                    await self.scheduleReconcile()
                case let .didEnterBackground(backgroundTask):
                    self.setForegroundDemandSync(active: false)
                    await self.scheduleReconcile()
                    // Don't block the following events, returning to foreground cancels the release.
                    self.endBackgroundTaskAfterRelease(backgroundTask)
                case .protectedDataDidBecomeAvailable:
                    if self.currentState == .protectedDataUnavailable {
                        await self.scheduleReconcile()
                    }
                }
            }
        }
        lifecycleObservationTask.withLock { $0 = observeTask }
    }
    
    deinit {
        initialLifecycleTask.withLock { task in
            task?.cancel()
            task = nil
        }
        lifecycleObservationTask.withLock { task in
            task?.cancel()
            task = nil
        }
        let cancelWait: (@Sendable () -> Void)? = cancellableWaitTask.withLock { current in
            let existing = current
            current = nil
            return existing?.cancel
        }
        cancelWait?()
        suspensionGate.interrupt()
        if let heldLock {
            heldLock.lease.revoke()
            heldLock.handle.release()
        }
        for continuation in stateSubscribers.values {
            continuation.finish()
        }
        for continuation in heldWaiters.values {
            continuation.resume(throwing: MixinClientError.lifecycleInterrupted)
        }
        for continuation in releaseWaiters.values {
            continuation.resume()
        }
        for continuation in releaseOrDemandWaiters.values {
            continuation.resume()
        }
    }
    
    /// Yields the current state immediately, followed by subsequent changes.
    public func states() -> AsyncStream<State> {
        let id = UUID()
        let (stream, continuation) = AsyncStream.makeStream(of: State.self)
        stateSubscribers[id] = continuation
        continuation.onTermination = { [weak self] _ in
            Task {
                await self?.removeStateSubscriber(id: id)
            }
        }
        continuation.yield(state)
        return stream
    }
    
    /// Synchronously registers a keep-alive demand (safe inside PushKit callbacks).
    /// It doesn't request background time. Only use it when the system already keeps the app running,
    /// e.g. during a call or before calling a push completion handler.
    public nonisolated func acquireKeepAlive(
        _ reason: ProcessKeepAliveReason,
    ) -> ProcessKeepAliveToken {
        let id = UUID()
        activeDemands.withLock { demands in
            demands[id] = .publicReason(reason)
        }
        markReconcilePending()
        cancelActiveWaitTask(dueToNewDemand: true)
        Task { [weak self] in
            await self?.scheduleReconcile()
        }
        return ProcessKeepAliveToken(reason: reason) { [weak self] in
            guard let self else {
                return
            }
            let becameEmpty: Bool = self.activeDemands.withLock { demands in
                guard demands.removeValue(forKey: id) != nil else {
                    return false
                }
                return demands.isEmpty
            }
            if becameEmpty {
                self.cancelActiveWaitTask(dueToNewDemand: false)
            }
            Task { [weak self] in
                await self?.scheduleReconcile()
            }
        }
    }
    
    /// Registers a keep-alive demand backed by a background task, for short work started by the user.
    /// The demand is dropped when the token is released, or the background time runs out.
    @MainActor
    public func acquireKeepAliveWithBackgroundTask(
        _ reason: ProcessKeepAliveReason,
    ) -> ProcessKeepAliveToken {
        acquireKeepAliveWithBackgroundTask(reason: reason, demand: .publicReason(reason))
    }
    
    /// Waits until a genuinely active process lock and lease are held.
    public func waitUntilHeld(
        timeout: Duration?,
    ) async throws(MixinClientError) {
        if let bootstrap = initialLifecycleTask.withLock({ $0 }) {
            await bootstrap.value
        }
        if requiresUpdate {
            throw .requiresUpdate
        }
        if isHeldAndUsable {
            return
        }
        if case .protectedDataUnavailable = state {
            throw .protectedDataUnavailable
        }
        let hasDemands = activeDemands.withLock { !$0.isEmpty }
        guard hasDemands else {
            throw .clientInactive
        }
        let isRetryingFromFailure: Bool
        switch state {
        case .failed:
            isRetryingFromFailure = true
        default:
            isRetryingFromFailure = false
        }
        scheduleReconcile()
        if isHeldAndUsable {
            return
        }
        if case .protectedDataUnavailable = state {
            throw .protectedDataUnavailable
        }
        if !isRetryingFromFailure, case let .failed(error) = state {
            throw error
        }
        
        let waiterID = UUID()
        let timeoutTask: Task<Void, Never>?
        if let timeout {
            timeoutTask = Task { [weak self] in
                do {
                    try await Task.sleep(for: timeout)
                } catch {
                    return
                }
                await self?.resumeHeldWaiter(
                    id: waiterID,
                    with: .failure(MixinClientError.processLock(.timedOut)),
                )
            }
        } else {
            timeoutTask = nil
        }
        defer {
            timeoutTask?.cancel()
        }
        
        do {
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    if self.isHeldAndUsable {
                        continuation.resume()
                        return
                    }
                    if case .protectedDataUnavailable = self.state {
                        continuation.resume(throwing: MixinClientError.protectedDataUnavailable)
                        return
                    }
                    if !isRetryingFromFailure, case let .failed(error) = self.state {
                        continuation.resume(throwing: error)
                        return
                    }
                    if Task.isCancelled {
                        continuation.resume(throwing: CancellationError())
                        return
                    }
                    self.heldWaiters[waiterID] = continuation
                }
            } onCancel: {
                Task { [weak self] in
                    await self?.resumeHeldWaiter(id: waiterID, with: .failure(CancellationError()))
                }
            }
        } catch let error as MixinClientError {
            throw error
        } catch is CancellationError {
            throw .lifecycleInterrupted
        } catch {
            throw .lifecycleInterrupted
        }
    }
    
    /// Suspends until the process lock is completely released and no transition is in progress.
    public func waitUntilReleased() async {
        if heldLock == nil, transitionQueue.isEmpty, !reconcileScheduled {
            return
        }
        let waiterID = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if self.heldLock == nil, self.transitionQueue.isEmpty, !self.reconcileScheduled {
                    continuation.resume()
                    return
                }
                self.releaseWaiters[waiterID] = continuation
            }
        } onCancel: {
            Task { [weak self] in
                await self?.resumeReleaseWaiter(id: waiterID)
            }
        }
    }
    
    /// Suspends until the process lock is completely released or another keep-alive demand takes ownership.
    /// Safe for silent push completion handlers so foreground/call activation never blocks completion.
    public func waitUntilReleasedOrDemanded() async {
        if activeDemands.withLock({ !$0.isEmpty }) {
            return
        }
        if heldLock == nil, transitionQueue.isEmpty, !reconcileScheduled {
            return
        }
        if heldLock != nil {
            scheduleReconcile()
        }
        let waiterID = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if self.activeDemands.withLock({ !$0.isEmpty }) {
                    continuation.resume()
                    return
                }
                if self.heldLock == nil, self.transitionQueue.isEmpty, !self.reconcileScheduled {
                    continuation.resume()
                    return
                }
                self.releaseOrDemandWaiters[waiterID] = continuation
            }
        } onCancel: {
            Task { [weak self] in
                await self?.resumeReleaseOrDemandWaiter(id: waiterID)
            }
        }
    }
    
    /// Single-flight initial client creation: concurrent callers always receive the same client instance.
    public func openInitialClient() async throws(MixinClientError) -> InitialClient {
        while true {
            try await waitUntilHeld(timeout: nil)
            let outcome: InitialClient? = try await runExclusiveTransition { () async throws(MixinClientError) -> InitialClient? in
                if let existing = participant as? MixinClient {
                    return .signedIn(existing)
                }
                if let existing = participant as? OnboardingClient {
                    return .onboarding(existing)
                }
                guard let current = heldLock,
                      current.lease.isActive,
                      !suspensionGate.isInterrupted
                else {
                    return nil
                }
                let resources = try UnlockedResources(lease: current.lease)
                if let error = resources.authenticator.restorationError {
                    reporter.report(error: error)
                }
                let authSession = await resources.authenticator.session
                let launchMetadata = try resolveLaunchMetadataIfNeeded(
                    resources: resources,
                    isSignedIn: authSession != nil,
                )
                if let authSession {
                    let client = MixinClient(
                        account: authSession.account,
                        deviceID: resources.deviceID,
                        firstLaunchDate: launchMetadata.firstLaunchDate,
                        lockManager: self,
                        container: container,
                        configuration: configuration,
                        reporter: reporter,
                    )
                    try await client.activate(
                        resources: resources,
                        authSession: authSession,
                        container: container,
                    )
                    participant = client
                    return .signedIn(client)
                } else {
                    let onboarding = OnboardingClient(
                        deviceID: resources.deviceID,
                        firstLaunchDate: launchMetadata.firstLaunchDate,
                        lockManager: self,
                        container: container,
                        configuration: configuration,
                        reporter: reporter,
                    )
                    await onboarding.activate(resources: resources)
                    participant = onboarding
                    return .onboarding(onboarding)
                }
            }
            if let outcome {
                return outcome
            }
        }
    }
    
    /// Single-flight onboarding client creation after a `MixinClient` has signed out and invalidated.
    public func openOnboardingClient() async throws(MixinClientError) -> OnboardingClient {
        while true {
            try await waitUntilHeld(timeout: nil)
            let outcome: OnboardingClient? = try await runExclusiveTransition { () async throws(MixinClientError) -> OnboardingClient? in
                if let existing = participant as? OnboardingClient {
                    return existing
                }
                guard participant == nil else {
                    throw .alreadySignedIn
                }
                guard let current = heldLock,
                      current.lease.isActive,
                      !suspensionGate.isInterrupted
                else {
                    return nil
                }
                let resources = try UnlockedResources(lease: current.lease)
                guard await resources.authenticator.session == nil else {
                    throw .alreadySignedIn
                }
                let launchMetadata = try resolveLaunchMetadataIfNeeded(
                    resources: resources,
                    isSignedIn: false,
                )
                let onboarding = OnboardingClient(
                    deviceID: resources.deviceID,
                    firstLaunchDate: launchMetadata.firstLaunchDate,
                    lockManager: self,
                    container: container,
                    configuration: configuration,
                    reporter: reporter,
                )
                await onboarding.activate(resources: resources)
                participant = onboarding
                return onboarding
            }
            if let outcome {
                return outcome
            }
        }
    }
    
    /// Synchronous emergency interruption hook for `UIBackgroundTask` expiration handlers (`0xDEAD10CC` defense).
    public nonisolated func interruptForSuspension() {
        suspensionGate.interrupt()
        cancelActiveWaitTask(dueToNewDemand: false)
    }
    
    // MARK: - Internal exclusive transitions for OnboardingClient & MixinClient
    
    func commitSignIn(
        from onboardingClient: OnboardingClient,
        account: Account,
        sessionPrivateKey: Ed25519PrivateKey,
        pinToken: Data?,
    ) async throws(MixinClientError) -> MixinClient {
        let token = await acquireInternalKeepAlive()
        defer { token.release() }
        
        try await waitUntilHeld(timeout: configuration.lockAcquisitionTimeout)
        return try await runExclusiveTransition { () async throws(MixinClientError) -> MixinClient in
            guard var current = heldLock,
                  current.lease.isActive,
                  !suspensionGate.isInterrupted
            else {
                throw .lifecycleInterrupted
            }
            guard participant === onboardingClient else {
                throw .clientInvalidated
            }
            
            try await upgradeCurrentLockStorageToExclusiveInTransition()
            do throws(MixinClientError) {
                // Sign-out may have been skipped or incomplete, e.g. on a device restored from a backup.
                // Recipients can't decrypt with sessions that belong to a previous identity.
                do throws(StorageError) {
                    try ManagedDatabase.deleteFiles(at: container.signalDatabaseURL, lease: current.lease)
                    // Create it now. Otherwise the client requires an upgrade, and can't access the chats
                    // on this device until it's done. Chat restoration runs before that.
                    let signalStore = try SignalStore(
                        databaseURL: container.signalDatabaseURL,
                        lease: current.lease,
                        migrationPolicy: .migrate,
                    )
                    try signalStore.close()
                } catch {
                    throw MixinClientError(error)
                }
                try await onboardingClient.persistCredentialsForSignIn(
                    account: account,
                    sessionPrivateKey: sessionPrivateKey,
                    pinToken: pinToken,
                )
                
                current.lease.revoke()
                let nextLease = ExclusiveLease(id: UUID(), profile: .mainApp, storageMode: .exclusive)
                suspensionGate.setLease(nextLease)
                current.lease = nextLease
                heldLock = current
                
                let newClient = MixinClient(
                    account: account,
                    deviceID: onboardingClient.deviceID,
                    firstLaunchDate: onboardingClient.firstLaunchDate,
                    lockManager: self,
                    container: container,
                    configuration: configuration,
                    reporter: reporter,
                )
                participant = newClient
                
                do throws(MixinClientError) {
                    try await newClient.activate(lease: nextLease, container: container)
                    guard nextLease.isActive, !suspensionGate.isInterrupted else {
                        throw .lifecycleInterrupted
                    }
                    try await newClient.saveSignedInAccountUserIfStorageReady(account)
                    guard nextLease.isActive, !suspensionGate.isInterrupted else {
                        throw .lifecycleInterrupted
                    }
                    await onboardingClient.invalidate(timeout: configuration.teardownTimeout)
                    await downgradeCurrentLockStorageToSharedIfUnusedInTransition()
                    publish(.held(leaseID: nextLease.id))
                    return newClient
                } catch .requiresUpdate {
                    // Keep the newly committed session for the next app version.
                    await onboardingClient.invalidate(timeout: configuration.teardownTimeout)
                    await downgradeCurrentLockStorageToSharedIfUnusedInTransition()
                    throw .requiresUpdate
                } catch {
                    await newClient.invalidate(timeout: configuration.teardownTimeout)
                    nextLease.revoke()
                    
                    // Don't bind this lease to the gate. The gate may have been interrupted, but the credentials
                    // must be removed anyway. It takes no database access, and the lock is released right after.
                    let rollbackLease = ExclusiveLease(id: UUID(), profile: .mainApp, storageMode: .exclusive)
                    let authenticator = Authenticator(
                        userDefaults: AppGroupUserDefaults.open(
                            suiteName: MixinClientConfiguration.appGroupIdentifier,
                        ),
                        keychain: AppGroupKeychain(
                            accessGroup: MixinClientConfiguration.appGroupIdentifier,
                            lease: rollbackLease,
                        ),
                        session: nil,
                    )
                    do throws(AuthError) {
                        try await authenticator.rollBackSignIn()
                    } catch {
                        reporter.report(error: error)
                    }
                    rollbackLease.revoke()
                    
                    // Release the lock to activate the onboarding client with a new lease, now or
                    // when the app returns to the foreground.
                    participant = onboardingClient
                    await forceTeardownAndReleaseCurrentLock()
                    if activeDemands.withLock({ !$0.isEmpty }) {
                        scheduleReconcile()
                    }
                    throw error
                }
            } catch {
                await downgradeCurrentLockStorageToSharedIfUnusedInTransition()
                throw error
            }
        }
    }
    
    func commitSignOut(
        from client: MixinClient,
        reason: MixinClient.SignOutReason,
    ) async throws(MixinClientError) {
        let token = await acquireInternalKeepAlive()
        defer { token.release() }
        
        try await waitUntilHeld(timeout: configuration.lockAcquisitionTimeout)
        try await runExclusiveTransition { () async throws(MixinClientError) in
            guard var current = heldLock,
                  current.lease.isActive,
                  !suspensionGate.isInterrupted
            else {
                throw .lifecycleInterrupted
            }
            guard participant === client else {
                throw .clientInvalidated
            }
            
            try await upgradeCurrentLockStorageToExclusiveInTransition()
            do throws(MixinClientError) {
                let cleanupError = try await client.executeSignOutUnderLock(
                    lease: current.lease,
                    reason: reason,
                )
                
                participant = nil
                current.lease.revoke()
                let standbyLease = ExclusiveLease(id: UUID(), profile: .mainApp, storageMode: .exclusive)
                suspensionGate.setLease(standbyLease)
                current.lease = standbyLease
                heldLock = current
                await downgradeCurrentLockStorageToSharedIfUnusedInTransition()
                publish(.held(leaseID: standbyLease.id))
                
                if let cleanupError {
                    throw cleanupError
                }
            } catch {
                if participant === client {
                    // The client has closed its runtime. Release the lock to activate it with a new lease.
                    await forceTeardownAndReleaseCurrentLock()
                    if activeDemands.withLock({ !$0.isEmpty }) {
                        scheduleReconcile()
                    }
                } else {
                    await downgradeCurrentLockStorageToSharedIfUnusedInTransition()
                }
                throw error
            }
        }
    }
    
    func acquireExclusiveStorageAccess() async throws(MixinClientError) -> UUID {
        try await runExclusiveTransition { () async throws(MixinClientError) -> UUID in
            try await upgradeCurrentLockStorageToExclusiveInTransition()
            let id = UUID()
            exclusiveStorageHolderIDs.insert(id)
            return id
        }
    }
    
    func releaseExclusiveStorageAccess(id: UUID) async {
        await runExclusiveTransition {
            guard exclusiveStorageHolderIDs.remove(id) != nil else {
                return
            }
            await downgradeCurrentLockStorageToSharedIfUnusedInTransition()
        }
    }
    
    func requireUpdate() {
        guard !requiresUpdate else {
            return
        }
        requiresUpdate = true
        cancelActiveWaitTask(dueToNewDemand: false)
        scheduleReconcile()
    }
    
    func currentSuspensionGate() -> SuspensionGate {
        suspensionGate
    }
    
    func setParticipant(_ newParticipant: any ProcessLockParticipant) {
        participant = newParticipant
    }
    
    // MARK: - Demand tracking & serialized reconciliation
    
    private var isHeldAndUsable: Bool {
        guard case .held = state,
              let heldLock,
              heldLock.lease.isActive,
              !suspensionGate.isInterrupted
        else {
            return false
        }
        return true
    }
    
    @MainActor
    private func acquireInternalKeepAlive() -> ProcessKeepAliveToken {
        acquireKeepAliveWithBackgroundTask(reason: .foreground, demand: .exclusiveOperation(UUID()))
    }
    
    @MainActor
    private func acquireKeepAliveWithBackgroundTask(
        reason: ProcessKeepAliveReason,
        demand: InternalDemand,
    ) -> ProcessKeepAliveToken {
        let id = UUID()
        let wasEmpty: Bool = activeDemands.withLock { demands in
            let wasEmpty = demands.isEmpty
            demands[id] = demand
            return wasEmpty
        }
        markReconcilePending()
        if wasEmpty {
            cancelActiveWaitTask(dueToNewDemand: true)
        }
        let backgroundTask = lifecycleDriver.beginBackgroundTask(
            name: "MixinKeepAlive",
        ) { [weak self] backgroundTask in
            guard let self else {
                backgroundTask.end()
                return
            }
            // The owner may not be able to release the token in time
            self.removeDemand(id: id)
            self.interruptForSuspensionIfNotDemanded()
            self.endBackgroundTaskAfterRelease(backgroundTask)
        }
        Task { [weak self] in
            await self?.scheduleReconcile()
        }
        return ProcessKeepAliveToken(reason: reason) { [weak self] in
            guard let self else {
                backgroundTask.end()
                return
            }
            if self.removeDemand(id: id) {
                self.cancelActiveWaitTask(dueToNewDemand: false)
            }
            self.endBackgroundTaskAfterRelease(backgroundTask)
        }
    }
    
    /// Returns `true` if it was the last demand.
    @discardableResult
    private nonisolated func removeDemand(id: UUID) -> Bool {
        activeDemands.withLock { demands in
            guard demands.removeValue(forKey: id) != nil else {
                return false
            }
            return demands.isEmpty
        }
    }
    
    private nonisolated func interruptForSuspensionIfNotDemanded() {
        // Other demands, e.g. an active call, keep the app running
        if activeDemands.withLock({ $0.isEmpty }) {
            interruptForSuspension()
        }
    }
    
    /// Keeps the background task until the lock is released, or another demand takes over.
    private nonisolated func endBackgroundTaskAfterRelease(
        _ backgroundTask: AppLifecycleDriver.BackgroundTaskHandle,
    ) {
        Task {
            await self.waitUntilReleasedOrDemanded()
            backgroundTask.end()
        }
    }
    
    private nonisolated func setForegroundDemandSync(active: Bool) {
        let (removedForeground, changedToEmpty): (Bool, Bool) = activeDemands.withLock { demands in
            if active {
                demands[foregroundTokenID] = .publicReason(.foreground)
                return (false, false)
            } else {
                let removed = demands.removeValue(forKey: foregroundTokenID) != nil
                return (removed, demands.isEmpty)
            }
        }
        if active {
            backgroundGraceDeadline.withLock { $0 = nil }
            markReconcilePending()
            cancelActiveWaitTask(dueToNewDemand: true)
        } else {
            if removedForeground, configuration.backgroundGracePeriod > .zero {
                backgroundGraceDeadline.withLock {
                    $0 = ContinuousClock.now.advanced(by: configuration.backgroundGracePeriod)
                }
            }
            if changedToEmpty {
                cancelActiveWaitTask(dueToNewDemand: false)
            }
        }
    }
    
    private nonisolated func markReconcilePending() {
        pendingReconcile.withLock { state in
            state.requested &+= 1
        }
    }
    
    private nonisolated func cancelActiveWaitTask(dueToNewDemand: Bool) {
        let cancel: (@Sendable () -> Void)? = cancellableWaitTask.withLock { current in
            guard let existing = current else {
                return nil
            }
            if dueToNewDemand, !existing.cancelOnNewDemand {
                return nil
            }
            current = nil
            return existing.cancel
        }
        cancel?()
    }
    
    private func scheduleReconcile() {
        if activeDemands.withLock({ !$0.isEmpty }) {
            if !requiresUpdate {
                markReconcilePending()
            }
            resumeAllReleaseOrDemandWaiters()
        }
        guard !reconcileScheduled else {
            return
        }
        reconcileScheduled = true
        Task { [weak self] in
            await self?.performScheduledReconcile()
        }
    }
    
    private func performScheduledReconcile() async {
        await runExclusiveTransition {
            while true {
                let handledRequest = pendingReconcile.withLock { $0.requested }
                reconcileScheduled = false
                if requiresUpdate {
                    pendingReconcile.withLock { $0.completed = handledRequest }
                    // A version block outlives foreground and keep-alive demands. Preserve credentials.
                    publish(.failed(.requiresUpdate))
                    resumeAllHeldWaiters(with: .failure(MixinClientError.requiresUpdate))
                    await participant?.invalidate(timeout: configuration.teardownTimeout)
                    participant = nil
                    exclusiveStorageHolderIDs.removeAll()
                    heldLock?.lease.revoke()
                    suspensionGate.reset()
                    heldLock?.handle.release()
                    heldLock = nil
                    resumeAllReleaseWaiters()
                    return
                }
                let hasDemands = activeDemands.withLock { !$0.isEmpty }
                if hasDemands {
                    resumeAllReleaseOrDemandWaiters()
                    if let current = heldLock {
                        if current.lease.isActive && !suspensionGate.isInterrupted {
                            pendingReconcile.withLock { $0.completed = handledRequest }
                            publish(.held(leaseID: current.lease.id))
                            resumeAllHeldWaiters(with: .success(()))
                            return
                        }
                        // An interrupted or revoked lease can never be reused: release and re-acquire.
                        await forceTeardownAndReleaseCurrentLock()
                        continue
                    }
                    let shouldContinue = await acquireAndActivateInTransition()
                    if shouldContinue {
                        continue
                    }
                    pendingReconcile.withLock { $0.completed = handledRequest }
                    return
                } else {
                    guard heldLock != nil else {
                        pendingReconcile.withLock { $0.completed = handledRequest }
                        publish(.released)
                        await participant?.lockStateDidChange(.released)
                        resumeAllHeldWaiters(with: .failure(MixinClientError.lifecycleInterrupted))
                        resumeAllReleaseWaiters()
                        return
                    }
                    await drainAndReleaseInTransition()
                    let demandsArrivedDuringRelease = activeDemands.withLock { !$0.isEmpty }
                    if demandsArrivedDuringRelease {
                        continue
                    }
                    pendingReconcile.withLock { $0.completed = handledRequest }
                    return
                }
            }
        }
    }
    
    /// Acquires the kernel lock and activates the attached participant inside the serialized transition.
    /// Returns `true` when reconciliation should loop again immediately.
    private func acquireAndActivateInTransition() async -> Bool {
        lifecycleGeneration &+= 1
        let generation = lifecycleGeneration
        let processLock = ProcessRuntimeLock(container: container)
        let pollTimeout = max(configuration.lockAcquisitionTimeout, .milliseconds(50))
        
        let lockHandle: ProcessRuntimeLockHandle
        acquireLoop: while true {
            if requiresUpdate {
                return true
            }
            let hasDemands = activeDemands.withLock { !$0.isEmpty }
            guard hasDemands else {
                publish(.released)
                await participant?.lockStateDidChange(.released)
                resumeAllHeldWaiters(with: .failure(MixinClientError.lifecycleInterrupted))
                resumeAllReleaseWaiters()
                return false
            }
            
            do {
                if let immediate = try processLock.tryAcquire(owner: .mainApp) {
                    lockHandle = immediate
                    break acquireLoop
                }
                publish(.acquiring)
                await participant?.lockStateDidChange(.acquiring)
                DarwinNotificationCenter.shared.post(.mainAppDidRequestLock)
                
                let waitTask = Task<ProcessRuntimeLockHandle, any Error> {
                    try await processLock.acquire(
                        owner: .mainApp,
                        timeout: pollTimeout,
                        pollInterval: configuration.lockPollInterval,
                    )
                }
                cancellableWaitTask.withLock {
                    $0 = ActiveWait(cancelOnNewDemand: true) {
                        waitTask.cancel()
                    }
                }
                defer {
                    cancellableWaitTask.withLock { $0 = nil }
                }
                let stillDemanded = activeDemands.withLock { !$0.isEmpty }
                if !stillDemanded {
                    waitTask.cancel()
                }
                lockHandle = try await waitTask.value
                break acquireLoop
            } catch ProcessLockError.timedOut {
                continue acquireLoop
            } catch ProcessLockError.cancelled {
                let stillDemanded = activeDemands.withLock { !$0.isEmpty }
                if stillDemanded {
                    continue acquireLoop
                }
                publish(.released)
                await participant?.lockStateDidChange(.released)
                resumeAllHeldWaiters(with: .failure(MixinClientError.lifecycleInterrupted))
                resumeAllReleaseWaiters()
                return false
            } catch {
                let failure: MixinClientError
                if let lockError = error as? ProcessLockError {
                    failure = MixinClientError(lockError)
                } else if let clientError = error as? MixinClientError {
                    failure = clientError
                } else {
                    failure = .lifecycleInterrupted
                }
                if failure == .protectedDataUnavailable {
                    publish(.protectedDataUnavailable)
                    await participant?.lockStateDidChange(.protectedDataUnavailable)
                    resumeAllHeldWaiters(with: .failure(MixinClientError.protectedDataUnavailable))
                    return false
                }
                publish(.failed(failure))
                await participant?.lockStateDidChange(.failed(failure))
                resumeAllHeldWaiters(with: .failure(failure))
                return false
            }
        }
        
        guard activeDemands.withLock({ !$0.isEmpty }), generation == lifecycleGeneration else {
            lockHandle.release()
            publish(.released)
            await participant?.lockStateDidChange(.released)
            resumeAllHeldWaiters(with: .failure(MixinClientError.lifecycleInterrupted))
            resumeAllReleaseWaiters()
            return false
        }
        
        suspensionGate.reset()
        let lease = ExclusiveLease(id: UUID(), profile: .mainApp, storageMode: .shared)
        suspensionGate.setLease(lease)
        heldLock = HeldLock(handle: lockHandle, lease: lease, generation: generation)
        if state != .acquiring {
            publish(.acquiring)
            await participant?.lockStateDidChange(.acquiring)
        }
        
        if let participant {
            do throws(MixinClientError) {
                try await participant.activate(lease: lease, container: container)
            } catch {
                await participant.deactivate(timeout: configuration.teardownTimeout)
                lease.revoke()
                suspensionGate.reset()
                lockHandle.release()
                heldLock = nil
                if activeDemands.withLock({ $0.isEmpty }) {
                    publish(.released)
                    await participant.lockStateDidChange(.released)
                    resumeAllHeldWaiters(with: .failure(MixinClientError.lifecycleInterrupted))
                    resumeAllReleaseWaiters()
                } else if error == .lifecycleInterrupted {
                    // Interrupted for a suspension that is no longer needed. Try again with a new lease,
                    // the demand has been handled and won't trigger another attempt.
                    return true
                } else if error == .protectedDataUnavailable {
                    publish(.protectedDataUnavailable)
                    await participant.lockStateDidChange(.protectedDataUnavailable)
                    resumeAllHeldWaiters(with: .failure(MixinClientError.protectedDataUnavailable))
                } else {
                    publish(.failed(error))
                    await participant.lockStateDidChange(.failed(error))
                    resumeAllHeldWaiters(with: .failure(error))
                }
                return false
            }
        }
        
        // Re-verify generation, demands, and lease liveness after async activation before publishing .held.
        let stillWanted = activeDemands.withLock { !$0.isEmpty }
        let leaseUsable = lease.isActive && !suspensionGate.isInterrupted
        guard stillWanted, leaseUsable, generation == lifecycleGeneration else {
            await forceTeardownAndReleaseCurrentLock()
            return activeDemands.withLock { !$0.isEmpty }
        }
        
        publish(.held(leaseID: lease.id))
        await participant?.lockStateDidChange(.held(leaseID: lease.id))
        resumeAllHeldWaiters(with: .success(()))
        return false
    }
    
    private func drainAndReleaseInTransition() async {
        guard let current = heldLock else {
            return
        }
        let bgTask = await lifecycleDriver.beginBackgroundTask(
            name: "MixinProcessLockRelease",
        ) { [weak self] _ in
            self?.interruptForSuspensionIfNotDemanded()
        }
        defer {
            bgTask.end()
        }
        
        let graceDeadline = backgroundGraceDeadline.withLock { deadline in
            let current = deadline
            deadline = nil
            return current
        }
        let hasGracePeriod = graceDeadline.map { ContinuousClock.now < $0 } ?? false
        let hasDrain = configuration.backgroundDrainTimeout > .zero && participant != nil
        
        // Without background time the app can be suspended at any moment, release the lock right away.
        if bgTask.isValid,
           hasGracePeriod || hasDrain,
           activeDemands.withLock({ $0.isEmpty }),
           current.lease.isActive,
           !suspensionGate.isInterrupted
        {
            publish(.draining)
            await participant?.lockStateDidChange(.draining)
            
            let deadline = ContinuousClock.now.advanced(by: configuration.backgroundDrainTimeout)
            let drainTask = Task {
                if hasDrain, let participant {
                    await participant.prepareForSuspension(deadline: deadline)
                }
                if let graceDeadline {
                    try? await Task.sleep(until: graceDeadline, clock: .continuous)
                }
            }
            cancellableWaitTask.withLock {
                $0 = ActiveWait(cancelOnNewDemand: true) {
                    drainTask.cancel()
                }
            }
            defer {
                cancellableWaitTask.withLock { $0 = nil }
            }
            if !activeDemands.withLock({ $0.isEmpty }) || !current.lease.isActive || suspensionGate.isInterrupted {
                drainTask.cancel()
            }
            await drainTask.value
        }
        
        // Only cancel release if demands returned AND the current lease was never revoked or interrupted.
        let demandsReturned = activeDemands.withLock { !$0.isEmpty }
        let leaseStillUsable = current.lease.isActive && !suspensionGate.isInterrupted
        if demandsReturned && leaseStillUsable {
            publish(.held(leaseID: current.lease.id))
            await participant?.lockStateDidChange(.held(leaseID: current.lease.id))
            resumeAllHeldWaiters(with: .success(()))
            return
        }
        
        await forceTeardownAndReleaseCurrentLock()
    }
    
    private func upgradeCurrentLockStorageToExclusiveInTransition() async throws(MixinClientError) {
        guard let current = heldLock,
              current.lease.isActive,
              !suspensionGate.isInterrupted
        else {
            throw .lifecycleInterrupted
        }
        if current.handle.storageMode == .exclusive {
            current.lease.setStorageMode(.exclusive)
            return
        }
        let pollTimeout = max(configuration.lockAcquisitionTimeout, .milliseconds(50))
        let waitTask = Task<Void, any Error> {
            try await current.handle.upgradeStorageToExclusive(
                timeout: pollTimeout,
                pollInterval: configuration.lockPollInterval,
                onContention: {
                    DarwinNotificationCenter.shared.post(.mainAppDidRequestExclusiveStorage)
                },
            )
        }
        cancellableWaitTask.withLock {
            $0 = ActiveWait(cancelOnNewDemand: false) {
                waitTask.cancel()
            }
        }
        defer {
            cancellableWaitTask.withLock { $0 = nil }
        }
        if !current.lease.isActive || suspensionGate.isInterrupted {
            waitTask.cancel()
        }
        do {
            try await waitTask.value
        } catch let error as ProcessLockError {
            if !current.handle.isHeld {
                await forceTeardownAndReleaseCurrentLock()
                if activeDemands.withLock({ !$0.isEmpty }) {
                    scheduleReconcile()
                }
            }
            throw MixinClientError(error)
        } catch is CancellationError {
            if !current.handle.isHeld {
                await forceTeardownAndReleaseCurrentLock()
                if activeDemands.withLock({ !$0.isEmpty }) {
                    scheduleReconcile()
                }
            }
            throw .lifecycleInterrupted
        } catch {
            if !current.handle.isHeld {
                await forceTeardownAndReleaseCurrentLock()
                if activeDemands.withLock({ !$0.isEmpty }) {
                    scheduleReconcile()
                }
            }
            throw .lifecycleInterrupted
        }
        guard let latest = heldLock,
              latest.generation == current.generation,
              latest.lease.isActive,
              !suspensionGate.isInterrupted,
              latest.handle.storageMode == .exclusive
        else {
            throw .lifecycleInterrupted
        }
        latest.lease.setStorageMode(.exclusive)
    }
    
    private func downgradeCurrentLockStorageToSharedIfUnusedInTransition() async {
        guard exclusiveStorageHolderIDs.isEmpty,
              let current = heldLock,
              current.lease.isActive,
              !suspensionGate.isInterrupted
        else {
            return
        }
        guard current.handle.storageMode == .exclusive else {
            current.lease.setStorageMode(.shared)
            return
        }
        current.lease.setStorageMode(.shared)
        do {
            try current.handle.downgradeStorageToShared()
        } catch {
            await forceTeardownAndReleaseCurrentLock()
            if activeDemands.withLock({ !$0.isEmpty }) {
                scheduleReconcile()
            }
        }
    }
    
    private func forceTeardownAndReleaseCurrentLock() async {
        guard let current = heldLock else {
            return
        }
        publish(.releasing)
        await participant?.lockStateDidChange(.releasing)
        
        if let participant {
            await participant.deactivate(timeout: configuration.teardownTimeout)
        }
        exclusiveStorageHolderIDs.removeAll()
        current.lease.revoke()
        suspensionGate.reset()
        current.handle.release()
        heldLock = nil
        
        if activeDemands.withLock({ !$0.isEmpty }) {
            publish(.acquiring)
            await participant?.lockStateDidChange(.acquiring)
        } else {
            publish(.released)
            await participant?.lockStateDidChange(.released)
            resumeAllHeldWaiters(with: .failure(MixinClientError.lifecycleInterrupted))
        }
        resumeAllReleaseWaiters()
    }
    
    private func runExclusiveTransition<T: Sendable, E: Error>(
        _ operation: () async throws(E) -> T,
    ) async throws(E) -> T {
        await withCheckedContinuation { continuation in
            transitionQueue.append(continuation)
            if transitionQueue.count == 1 {
                continuation.resume()
            }
        }
        defer {
            transitionQueue.removeFirst()
            transitionQueue.first?.resume()
            if heldLock == nil, transitionQueue.isEmpty, !reconcileScheduled {
                resumeAllReleaseWaiters()
            }
        }
        return try await operation()
    }
    
    private func resolveLaunchMetadataIfNeeded(
        resources: UnlockedResources,
        isSignedIn: Bool,
    ) throws(MixinClientError) -> LaunchMetadata {
        if let cached = cachedLaunchMetadata.withLock({ $0 }) {
            return cached
        }
        let existingDate = resources.userDefaults.global.read(.firstLaunchDate)
        let resolved: LaunchMetadata
        if let existingDate {
            resolved = LaunchMetadata(
                firstLaunchDate: existingDate,
                isFirstLaunch: false,
            )
        } else {
            if !isSignedIn {
                do throws(AuthError) {
                    try resources.keychain.removeSessionItems()
                } catch {
                    throw MixinClientError(error)
                }
            }
            let now = Date()
            resources.userDefaults.global.write(now, for: .firstLaunchDate)
            resolved = LaunchMetadata(
                firstLaunchDate: now,
                isFirstLaunch: true,
            )
        }
        cachedLaunchMetadata.withLock { $0 = resolved }
        return resolved
    }
    
    private func publish(_ newState: State) {
        let changed: Bool = publishedState.withLock { current in
            guard current != newState else {
                return false
            }
            current = newState
            return true
        }
        guard changed else {
            return
        }
        for continuation in stateSubscribers.values {
            continuation.yield(newState)
        }
    }
    
    private func removeStateSubscriber(id: UUID) {
        stateSubscribers.removeValue(forKey: id)
    }
    
    private func resumeHeldWaiter(id: UUID, with result: Result<Void, any Error>) {
        guard let continuation = heldWaiters.removeValue(forKey: id) else {
            return
        }
        continuation.resume(with: result)
    }
    
    private func resumeAllHeldWaiters(with result: Result<Void, any Error>) {
        guard !heldWaiters.isEmpty else {
            return
        }
        let waiters = Array(heldWaiters.values)
        heldWaiters.removeAll()
        for continuation in waiters {
            continuation.resume(with: result)
        }
    }
    
    private func resumeReleaseWaiter(id: UUID) {
        guard let continuation = releaseWaiters.removeValue(forKey: id) else {
            return
        }
        continuation.resume()
    }
    
    private func resumeAllReleaseWaiters() {
        resumeAllReleaseOrDemandWaiters()
        guard !releaseWaiters.isEmpty else {
            return
        }
        let waiters = Array(releaseWaiters.values)
        releaseWaiters.removeAll()
        for continuation in waiters {
            continuation.resume()
        }
    }
    
    private func resumeReleaseOrDemandWaiter(id: UUID) {
        guard let continuation = releaseOrDemandWaiters.removeValue(forKey: id) else {
            return
        }
        continuation.resume()
    }
    
    private func resumeAllReleaseOrDemandWaiters() {
        guard !releaseOrDemandWaiters.isEmpty else {
            return
        }
        let waiters = Array(releaseOrDemandWaiters.values)
        releaseOrDemandWaiters.removeAll()
        for continuation in waiters {
            continuation.resume()
        }
    }
    
}
