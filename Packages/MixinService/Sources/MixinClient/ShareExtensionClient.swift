import Foundation

public actor ShareExtensionClient {
    
    private struct ActiveState {
        let lockHandle: ProcessRuntimeLockHandle
        let runtime: SignedInRuntime
        let session: ShareSession
        let runtimePreemptionToken: DarwinNotificationToken
        let storagePreemptionToken: DarwinNotificationToken
        let fatalEventTask: Task<Void, Never>
    }
    
    private let configuration: MixinClientConfiguration
    private let container: AppGroupContainer
    private let processLock: ProcessRuntimeLock
    private let suspensionGate = SuspensionGate()
    private let reporter: MixinErrorReporter
    
    private var activeState: ActiveState?
    private var inFlightOpen: Task<ShareOpenOutcome, Never>?
    private var inFlightClose: Task<Void, Never>?
    
    public init(reporter: MixinErrorReporter) throws(MixinClientError) {
        try self.init(configuration: .shareExtension(), reporter: reporter)
    }
    
    public init(
        configuration: MixinClientConfiguration,
        reporter: MixinErrorReporter,
    ) throws(MixinClientError) {
        let container = try configuration.resolveContainer()
        self.configuration = configuration
        self.container = container
        self.processLock = ProcessRuntimeLock(container: container)
        self.reporter = reporter
    }
    
    deinit {
        inFlightOpen?.cancel()
        inFlightClose?.cancel()
        suspensionGate.interrupt()
        if let activeState {
            activeState.fatalEventTask.cancel()
            activeState.runtimePreemptionToken.cancel()
            activeState.storagePreemptionToken.cancel()
            activeState.session.finishPreemptionStreams()
            activeState.runtime.lease.revoke()
            try? activeState.runtime.storage.close()
            activeState.runtime.fileLogSink.flushSynchronously()
            activeState.lockHandle.release()
        }
    }
    
    public func openSession() async -> ShareOpenOutcome {
        while true {
            if let pendingClose = inFlightClose {
                await pendingClose.value
                continue
            }
            if let existingOpen = inFlightOpen {
                return await existingOpen.value
            }
            if let activeState, activeState.session.isActive {
                return .active(activeState.session)
            }
            
            let task = Task<ShareOpenOutcome, Never> { [self] in
                let lockHandle: ProcessRuntimeLockHandle
                do throws(ProcessLockError) {
                    guard let acquired = try self.processLock.tryAcquire(owner: .shareExtension) else {
                        await MixinLoggers.logLockContention(
                            container: self.container,
                            profile: .shareExtension,
                            suiteName: MixinClientConfiguration.appGroupIdentifier,
                        )
                        if let session = PendingShareSession(
                            container: self.container,
                            processLock: self.processLock,
                            suspensionGate: self.suspensionGate,
                        ) {
                            return .lockBusy(session)
                        } else {
                            return .degraded(.lockBusy)
                        }
                    }
                    lockHandle = acquired
                } catch {
                    return .degraded(
                        ExtensionDegradedReason(MixinClientError(error)),
                    )
                }
                
                guard !Task.isCancelled else {
                    lockHandle.release()
                    return .degraded(.cancelled)
                }
                
                self.suspensionGate.reset()
                
                let lease = ExclusiveLease(id: UUID(), profile: .shareExtension, storageMode: .shared)
                self.suspensionGate.setLease(lease)
                let resources: UnlockedResources
                do throws(MixinClientError) {
                    resources = try UnlockedResources(lease: lease)
                } catch {
                    lease.revoke()
                    self.suspensionGate.reset()
                    lockHandle.release()
                    return .degraded(ExtensionDegradedReason(error))
                }
                
                let authSession = await resources.authenticator.session
                guard !Task.isCancelled else {
                    lease.revoke()
                    self.suspensionGate.reset()
                    lockHandle.release()
                    return .degraded(.cancelled)
                }
                guard let authSession else {
                    lease.revoke()
                    self.suspensionGate.reset()
                    lockHandle.release()
                    return .degraded(.signedOut)
                }
                
                guard !resources.userDefaults.global[.isClockSkewed] else {
                    lease.revoke()
                    self.suspensionGate.reset()
                    lockHandle.release()
                    return .degraded(.clockSkewed)
                }
                
                let runtime: SignedInRuntime
                do throws(MixinClientError) {
                    runtime = try SignedInRuntime(
                        resources: resources,
                        authSession: authSession,
                        fileLogSink: FileLogSink(
                            container: self.container,
                            profile: .shareExtension,
                            destination: .account(authSession.account.identityNumber),
                        ),
                        container: self.container,
                        managedTasks: ManagedTaskQueue(configuration: self.configuration.managedTasks),
                        reporter: self.reporter,
                        migrationPolicy: .requireUpToDate,
                        existingHTTP: nil,
                    )
                } catch {
                    lease.revoke()
                    self.suspensionGate.reset()
                    lockHandle.release()
                    return .degraded(ExtensionDegradedReason(error))
                }
                
                let session = ShareSession(runtime: runtime, container: self.container)
                let runtimePreemptionToken = DarwinNotificationCenter.shared.observe(.mainAppDidRequestLock) {
                    session.notifyPreemption(reason: .preemptedByMainApp)
                }
                let storagePreemptionToken = DarwinNotificationCenter.shared.observe(.mainAppDidRequestExclusiveStorage) {
                    session.notifyPreemption(reason: .preemptedByMainApp)
                }
                let events = await runtime.messaging.events()
                let fatalEventTask = Task { [weak self] in
                    for await case let .fatal(event) in events {
                        guard let reason = resources.recordExtensionStop(for: event) else {
                            continue
                        }
                        await self?.stop(lease: lease, reason: reason)
                        return
                    }
                }
                self.activeState = ActiveState(
                    lockHandle: lockHandle,
                    runtime: runtime,
                    session: session,
                    runtimePreemptionToken: runtimePreemptionToken,
                    storagePreemptionToken: storagePreemptionToken,
                    fatalEventTask: fatalEventTask,
                )
                return .active(session)
            }
            inFlightOpen = task
            let outcome = await withTaskCancellationHandler {
                await task.value
            } onCancel: {
                task.cancel()
            }
            if inFlightOpen == task {
                inFlightOpen = nil
            }
            return outcome
        }
    }
    
    func stop(lease: ExclusiveLease, reason: ExtensionDegradedReason) async {
        guard let activeState, activeState.runtime.lease === lease else {
            return
        }
        activeState.session.notifyPreemption(reason: reason)
        await close()
    }
    
    public func close() async {
        await close(timeout: configuration.teardownTimeout)
    }
    
    public func close(timeout: Duration) async {
        while true {
            if let pendingClose = inFlightClose {
                await pendingClose.value
                if activeState == nil && inFlightOpen == nil {
                    return
                }
                continue
            }
            if let pendingOpen = inFlightOpen {
                pendingOpen.cancel()
                _ = await pendingOpen.value
                continue
            }
            guard let current = activeState else {
                return
            }
            activeState = nil
            
            let suspensionGate = self.suspensionGate
            let task = Task {
                current.fatalEventTask.cancel()
                current.runtimePreemptionToken.cancel()
                current.storagePreemptionToken.cancel()
                current.session.finishPreemptionStreams()
                await current.runtime.teardown(
                    timeout: timeout,
                    suspensionGate: suspensionGate,
                )
                suspensionGate.reset()
                current.lockHandle.release()
            }
            inFlightClose = task
            await task.value
            inFlightClose = nil
            return
        }
    }
    
    /// Synchronous emergency interruption hook to abort SQLite work immediately before suspension.
    public nonisolated func interruptForSuspension() {
        suspensionGate.interrupt()
    }
    
}
