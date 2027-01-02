import Foundation
import os

public actor NotificationExtensionClient {
    
    private struct OperationControl {
        var isExpired = false
        var cancel: (@Sendable () -> Void)?
    }
    
    private struct ControlState {
        var sessionID: UUID?
        var suspensionGate: SuspensionGate?
        var sessionInterruptionReason: ExtensionDegradedReason?
        var operations: [UUID: OperationControl] = [:]
        var preExpiredOperationIDs: Set<UUID> = []
    }
    
    private struct TeardownWaitState {
        var continuation: CheckedContinuation<Bool, Never>?
        var cancelled = false
    }
    
    private struct ActiveSession: Sendable {
        let id: UUID
        let lockHandle: ProcessRuntimeLockHandle
        let suspensionGate: SuspensionGate
        let runtime: SignedInRuntime
        let session: NotificationSession
        let runtimePreemptionToken: DarwinNotificationToken
        let storagePreemptionToken: DarwinNotificationToken
        let fatalEventTask: Task<Void, Never>
        var activeOperationIDs: Set<UUID>
    }
    
    private struct OpeningSession {
        let id: UUID
        let suspensionGate: SuspensionGate
        var waiterIDs: Set<UUID>
        var waiters: [UUID: CheckedContinuation<OpeningWaitResult, Never>]
        var cancelledWaiterIDs: Set<UUID>
    }
    
    private enum OpenSessionResult: Sendable {
        case opened(ActiveSession)
        case degraded(ExtensionDegradedReason)
    }
    
    private enum OpeningWaitResult: Sendable {
        case opened(NotificationSession)
        case degraded(ExtensionDegradedReason)
    }
    
    private enum SessionState {
        case idle
        case opening(OpeningSession)
        case active(ActiveSession)
        case tearingDown(
            id: UUID,
            task: Task<ExtensionDegradedReason?, Never>,
        )
    }
    
    private static let maximumGracefulAckFlushTimeout: Duration = .seconds(2)
    
    private let configuration: MixinClientConfiguration
    private let container: AppGroupContainer
    private let processLock: ProcessRuntimeLock
    private let reporter: MixinErrorReporter
    private let makeUnlockedResources: @Sendable (ExclusiveLease) throws(MixinClientError) -> UnlockedResources
    private let controlState = OSAllocatedUnfairLock(initialState: ControlState())
    
    private var sessionState: SessionState = .idle
    private var idleWaiters: [CheckedContinuation<Void, Never>] = []
    
    public init(reporter: MixinErrorReporter) throws(MixinClientError) {
        try self.init(configuration: .notificationService(), reporter: reporter)
    }
    
    public init(
        configuration: MixinClientConfiguration,
        reporter: MixinErrorReporter,
    ) throws(MixinClientError) {
        let container = try configuration.resolveContainer()
        self.init(
            container: container,
            configuration: configuration,
            reporter: reporter,
            makeUnlockedResources: { lease throws(MixinClientError) in
                try UnlockedResources(lease: lease)
            },
        )
    }
    
    init(
        container: AppGroupContainer,
        configuration: MixinClientConfiguration,
        reporter: MixinErrorReporter,
        makeUnlockedResources: @escaping @Sendable (ExclusiveLease) throws(MixinClientError) -> UnlockedResources,
    ) {
        self.configuration = configuration
        self.container = container
        self.processLock = ProcessRuntimeLock(container: container)
        self.reporter = reporter
        self.makeUnlockedResources = makeUnlockedResources
    }
    
    deinit {
        triggerSessionInterruption(sessionID: nil, reason: .timedOut)
    }
    
    public func processNotification(
        messageID: String,
        conversationID: String?,
        timeout: Duration,
    ) async -> NotificationOutcome {
        await processNotification(
            operationID: UUID(),
            messageID: messageID,
            conversationID: conversationID,
            timeout: timeout,
        )
    }
    
    public func processNotification(
        operationID: UUID,
        messageID: String,
        conversationID: String?,
        timeout: Duration,
    ) async -> NotificationOutcome {
        let outcome = await withSession(operationID: operationID, timeout: timeout) { session, deadline in
            let message = try await session.messaging.processNotificationMessage(
                messageID: messageID,
                conversationID: conversationID,
                deadline: deadline,
            )
            try Task.checkCancellation()
            guard session.isActive else {
                throw MixinClientError.lifecycleInterrupted
            }
            let unreadCount = try await session.unreadMessageCountWithoutMuted()
            guard let message else {
                return NotificationOutcome.noNewMessage(unreadCount: unreadCount)
            }
            let conversation = try await session.userStore.conversations.fetch(id: message.conversationID)
            let sender = try await session.userStore.users.fetch(id: message.userID)
            let representativeOwner: User?
            if conversation?.category == ConversationCategory.contact.rawValue,
               let ownerID = conversation?.ownerID,
               ownerID != message.userID,
               message.userID != session.account.userID
            {
                representativeOwner = try await session.userStore.users.fetch(id: ownerID)
            } else {
                representativeOwner = nil
            }
            let showPreview = session.userDefaults.user.read(
                .showMessagePreviewInNotification,
            )
            var mentions: [String: String] = [:]
            if showPreview, message.category.hasSuffix("_TEXT"),
               let record = try await session.userStore.messageMentions.fetch(messageID: message.messageID)
            {
                mentions = (try? JSONDecoder().decode([String: String].self, from: record.mentionsJSON)) ?? [:]
            }
            return NotificationOutcome.contentReady(
                NotificationPayload(
                    message: message,
                    conversation: conversation,
                    sender: sender,
                    representativeOwner: representativeOwner,
                    showPreview: showPreview,
                    mentions: mentions,
                    unreadCount: unreadCount,
                ),
            )
        }
        switch outcome {
        case let .completed(result):
            return result
        case let .degraded(reason):
            return .degraded(reason)
        }
    }
    
    public func withSession<Result: Sendable>(
        timeout: Duration,
        operation: @escaping @Sendable (NotificationSession, ContinuousClock.Instant) async throws -> Result,
    ) async -> ExtensionSessionOutcome<Result> {
        await withSession(
            operationID: UUID(),
            timeout: timeout,
            operation: operation,
        )
    }
    
    public func withSession<Result: Sendable>(
        operationID: UUID,
        timeout: Duration,
        operation: @escaping @Sendable (NotificationSession, ContinuousClock.Instant) async throws -> Result,
    ) async -> ExtensionSessionOutcome<Result> {
        let deadline = ContinuousClock.now.advanced(by: timeout)
        defer {
            controlState.withLock { state in
                _ = state.preExpiredOperationIDs.remove(operationID)
            }
        }
        
        while true {
            switch sessionState {
            case let .tearingDown(_, teardownTask):
                let preExpired: Bool = controlState.withLock { state in
                    state.preExpiredOperationIDs.remove(operationID) != nil
                }
                if preExpired {
                    return .degraded(.timedOut)
                }
                if Task.isCancelled {
                    return .degraded(.cancelled)
                }
                let waitState = OSAllocatedUnfairLock(initialState: TeardownWaitState())
                let waited: Bool = await withTaskCancellationHandler {
                    await withCheckedContinuation { continuation in
                        let shouldResumeImmediately: Bool = waitState.withLock { state in
                            if state.cancelled || Task.isCancelled {
                                state.cancelled = true
                                return true
                            }
                            state.continuation = continuation
                            return false
                        }
                        if shouldResumeImmediately {
                            continuation.resume(returning: false)
                            return
                        }
                        Task {
                            _ = await teardownTask.value
                            let pending: CheckedContinuation<Bool, Never>? = waitState.withLock { state in
                                let current = state.continuation
                                state.continuation = nil
                                return current
                            }
                            pending?.resume(returning: true)
                        }
                    }
                } onCancel: {
                    let pending: CheckedContinuation<Bool, Never>? = waitState.withLock { state in
                        state.cancelled = true
                        let current = state.continuation
                        state.continuation = nil
                        return current
                    }
                    pending?.resume(returning: false)
                }
                if !waited || Task.isCancelled {
                    let expired = controlState.withLock { state in
                        state.preExpiredOperationIDs.remove(operationID) != nil
                    }
                    return .degraded(expired ? .timedOut : .cancelled)
                }
                // Leave the released lock to the main app instead of opening another session.
                if await teardownTask.value == .preemptedByMainApp {
                    return .degraded(.preemptedByMainApp)
                }
                continue
                
            case var .opening(opening):
                guard ContinuousClock.now < deadline else {
                    return .degraded(.timedOut)
                }
                let openingID = opening.id
                let earlyDegrade: ExtensionDegradedReason? = controlState.withLock { state in
                    if state.preExpiredOperationIDs.remove(operationID) != nil {
                        return .timedOut
                    }
                    if state.sessionID == openingID, let reason = state.sessionInterruptionReason {
                        return reason
                    }
                    state.operations[operationID] = OperationControl()
                    return nil
                }
                if let earlyDegrade {
                    return .degraded(earlyDegrade)
                }
                if Task.isCancelled {
                    removeOperation(id: operationID, sessionID: openingID)
                    return .degraded(.cancelled)
                }
                opening.waiterIDs.insert(operationID)
                sessionState = .opening(opening)
                return await finishOpeningAndRun(
                    sessionID: opening.id,
                    operationID: operationID,
                    deadline: deadline,
                    operation: operation,
                )
                
            case var .active(active):
                let activeID = active.id
                let earlyDegrade: ExtensionDegradedReason? = controlState.withLock { state in
                    if state.preExpiredOperationIDs.remove(operationID) != nil {
                        return .timedOut
                    }
                    if state.sessionID == activeID, let reason = state.sessionInterruptionReason {
                        return reason
                    }
                    state.operations[operationID] = OperationControl()
                    return nil
                }
                if let earlyDegrade {
                    return .degraded(earlyDegrade)
                }
                if Task.isCancelled {
                    removeOperation(id: operationID, sessionID: activeID)
                    return .degraded(.cancelled)
                }
                active.activeOperationIDs.insert(operationID)
                sessionState = .active(active)
                return await runOnActiveSession(
                    activeID: active.id,
                    session: active.session,
                    operationID: operationID,
                    deadline: deadline,
                    operation: operation,
                )
                
            case .idle:
                guard ContinuousClock.now < deadline else {
                    return .degraded(.timedOut)
                }
                let sessionID = UUID()
                let suspensionGate = SuspensionGate()
                let preExpired: Bool = controlState.withLock { state in
                    if state.preExpiredOperationIDs.remove(operationID) != nil {
                        return true
                    }
                    state.sessionID = sessionID
                    state.suspensionGate = suspensionGate
                    state.sessionInterruptionReason = nil
                    state.operations = [operationID: OperationControl()]
                    return false
                }
                if preExpired {
                    return .degraded(.timedOut)
                }
                if Task.isCancelled {
                    controlState.withLock { state in
                        if state.sessionID == sessionID {
                            state.sessionID = nil
                            state.suspensionGate = nil
                            state.operations.removeAll()
                        }
                    }
                    return .degraded(.cancelled)
                }
                
                let processLock = self.processLock
                let container = self.container
                let configuration = self.configuration
                let reporter = self.reporter
                let makeUnlockedResources = self.makeUnlockedResources
                let controlState = self.controlState
                let onSessionInterruption: @Sendable (ExtensionDegradedReason) -> Void = { [weak self] reason in
                    self?.triggerSessionInterruption(
                        sessionID: sessionID,
                        reason: reason,
                    )
                }
                Task<Void, Never> {
                    let result = await Task<OpenSessionResult, Never>.detached {
                        let lockHandle: ProcessRuntimeLockHandle
                        do throws(ProcessLockError) {
                            guard let acquired = try processLock.tryAcquire() else {
                                await MixinLoggers.logLockContention(
                                    container: container,
                                    profile: .notificationServiceExtension,
                                    suiteName: MixinClientConfiguration.appGroupIdentifier,
                                )
                                return .degraded(.lockBusy)
                            }
                            lockHandle = acquired
                        } catch {
                            return .degraded(
                                ExtensionDegradedReason(MixinClientError(error)),
                            )
                        }
                        
                        let preOpenInterruption: ExtensionDegradedReason? = controlState.withLock { state in
                            guard state.sessionID == sessionID else {
                                return .cancelled
                            }
                            if let reason = state.sessionInterruptionReason {
                                return reason
                            }
                            if !state.operations.values.contains(where: { !$0.isExpired }) {
                                return .timedOut
                            }
                            return nil
                        }
                        if let preOpenInterruption {
                            lockHandle.release()
                            return .degraded(preOpenInterruption)
                        }
                        
                        let runtimePreemptionToken = DarwinNotificationCenter.shared.observe(
                            .mainAppDidRequestLock,
                        ) {
                            onSessionInterruption(.preemptedByMainApp)
                        }
                        let storagePreemptionToken = DarwinNotificationCenter.shared.observe(
                            .mainAppDidRequestExclusiveStorage,
                        ) {
                            onSessionInterruption(.preemptedByMainApp)
                        }
                        
                        let lease = ExclusiveLease(
                            id: UUID(),
                            profile: .notificationServiceExtension,
                            storageMode: .shared,
                        )
                        suspensionGate.setLease(lease)
                        let resources: UnlockedResources
                        do throws(MixinClientError) {
                            resources = try makeUnlockedResources(lease)
                        } catch {
                            runtimePreemptionToken.cancel()
                            storagePreemptionToken.cancel()
                            lease.revoke()
                            suspensionGate.reset()
                            lockHandle.release()
                            return .degraded(ExtensionDegradedReason(error))
                        }
                        
                        guard let authSession = await resources.authenticator.session else {
                            runtimePreemptionToken.cancel()
                            storagePreemptionToken.cancel()
                            lease.revoke()
                            suspensionGate.reset()
                            lockHandle.release()
                            return .degraded(.signedOut)
                        }
                        
                        guard !resources.userDefaults.global[.isClockSkewed] else {
                            runtimePreemptionToken.cancel()
                            storagePreemptionToken.cancel()
                            lease.revoke()
                            suspensionGate.reset()
                            lockHandle.release()
                            return .degraded(.clockSkewed)
                        }
                        
                        let runtime: SignedInRuntime
                        do throws(MixinClientError) {
                            runtime = try SignedInRuntime(
                                resources: resources,
                                authSession: authSession,
                                fileLogSink: FileLogSink(
                                    container: container,
                                    profile: .notificationServiceExtension,
                                    destination: .account(authSession.account.identityNumber),
                                ),
                                container: container,
                                managedTasks: ManagedTaskQueue(configuration: configuration.managedTasks),
                                reporter: reporter,
                                migrationPolicy: .requireUpToDate,
                                existingHTTP: nil,
                            )
                        } catch {
                            runtimePreemptionToken.cancel()
                            storagePreemptionToken.cancel()
                            lease.revoke()
                            suspensionGate.reset()
                            lockHandle.release()
                            return .degraded(ExtensionDegradedReason(error))
                        }
                        
                        let events = await runtime.messaging.events()
                        let fatalEventTask = Task {
                            for await case let .fatal(event) in events {
                                guard !Task.isCancelled else {
                                    return
                                }
                                guard let reason = resources.recordExtensionStop(for: event) else {
                                    continue
                                }
                                onSessionInterruption(reason)
                                return
                            }
                        }
                        
                        let postOpenInterruption: ExtensionDegradedReason? = controlState.withLock { state in
                            guard state.sessionID == sessionID else {
                                return .cancelled
                            }
                            if let reason = state.sessionInterruptionReason {
                                return reason
                            }
                            if suspensionGate.isInterrupted {
                                return .timedOut
                            }
                            return nil
                        }
                        if let postOpenInterruption {
                            fatalEventTask.cancel()
                            runtimePreemptionToken.cancel()
                            storagePreemptionToken.cancel()
                            await runtime.teardown(
                                timeout: configuration.teardownTimeout,
                                suspensionGate: suspensionGate,
                            )
                            suspensionGate.reset()
                            lockHandle.release()
                            return .degraded(postOpenInterruption)
                        }
                        
                        let session = NotificationSession(runtime: runtime, attachmentPreviews: nil)
                        return .opened(
                            ActiveSession(
                                id: sessionID,
                                lockHandle: lockHandle,
                                suspensionGate: suspensionGate,
                                runtime: runtime,
                                session: session,
                                runtimePreemptionToken: runtimePreemptionToken,
                                storagePreemptionToken: storagePreemptionToken,
                                fatalEventTask: fatalEventTask,
                                activeOperationIDs: [],
                            ),
                        )
                    }.value
                    
                    guard case let .opening(opening) = self.sessionState, opening.id == sessionID else {
                        if case let .opened(active) = result {
                            _ = await self.teardownSession(active, ownerOperationID: nil)
                        }
                        return
                    }
                    
                    switch result {
                    case let .degraded(reason):
                        self.transitionToIdle(clearingSessionID: sessionID)
                        for continuation in opening.waiters.values {
                            continuation.resume(returning: .degraded(reason))
                        }
                        
                    case var .opened(active):
                        let sessionReason: ExtensionDegradedReason? = self.controlState.withLock { state in
                            guard state.sessionID == sessionID else {
                                return .cancelled
                            }
                            for id in opening.waiterIDs {
                                state.operations[id]?.cancel = nil
                            }
                            return state.sessionInterruptionReason
                        }
                        let healthyIDs = opening.waiterIDs.subtracting(opening.cancelledWaiterIDs)
                        if sessionReason != nil || healthyIDs.isEmpty {
                            let degradeReason = sessionReason ?? .cancelled
                            let teardownTask = Task {
                                await self.teardownSession(active, ownerOperationID: nil)
                            }
                            self.sessionState = .tearingDown(
                                id: sessionID,
                                task: teardownTask,
                            )
                            _ = await teardownTask.value
                            for (id, continuation) in opening.waiters {
                                let perWaiterReason: ExtensionDegradedReason = if let sessionReason {
                                    sessionReason
                                } else if opening.cancelledWaiterIDs.contains(id) {
                                    .cancelled
                                } else {
                                    degradeReason
                                }
                                continuation.resume(returning: .degraded(perWaiterReason))
                            }
                            return
                        }
                        
                        var cancelledContinuations: [(ExtensionDegradedReason, CheckedContinuation<OpeningWaitResult, Never>)] = []
                        for id in opening.cancelledWaiterIDs {
                            let reason: ExtensionDegradedReason = self.controlState.withLock { state in
                                let isExpired = state.operations.removeValue(forKey: id)?.isExpired == true
                                return isExpired ? .timedOut : .cancelled
                            }
                            if let continuation = opening.waiters[id] {
                                cancelledContinuations.append((reason, continuation))
                            }
                        }
                        
                        active.activeOperationIDs = healthyIDs
                        self.sessionState = .active(active)
                        for (reason, continuation) in cancelledContinuations {
                            continuation.resume(returning: .degraded(reason))
                        }
                        for id in healthyIDs {
                            opening.waiters[id]?.resume(returning: .opened(active.session))
                        }
                    }
                }
                let opening = OpeningSession(
                    id: sessionID,
                    suspensionGate: suspensionGate,
                    waiterIDs: [operationID],
                    waiters: [:],
                    cancelledWaiterIDs: [],
                )
                sessionState = .opening(opening)
                return await finishOpeningAndRun(
                    sessionID: sessionID,
                    operationID: operationID,
                    deadline: deadline,
                    operation: operation,
                )
            }
        }
    }
    
    /// Synchronous hook for `UNNotificationServiceExtension.serviceExtensionTimeWillExpire()`.
    /// Cancels only the expiring operation when other healthy operations remain active; interrupts
    /// the shared session and SQLite immediately when no non-expired operations remain.
    public nonisolated func cancelForExpiration(operationID: UUID) {
        let actions: (
            cancelOperation: (@Sendable () -> Void)?,
            suspensionGateToInterrupt: SuspensionGate?,
        ) = controlState.withLock { state in
            guard var operation = state.operations[operationID] else {
                state.preExpiredOperationIDs.insert(operationID)
                return (nil, nil)
            }
            operation.isExpired = true
            let cancelOperation = operation.cancel
            operation.cancel = nil
            state.operations[operationID] = operation
            
            let hasHealthyOperations = state.operations.values.contains { !$0.isExpired }
            if hasHealthyOperations {
                return (cancelOperation, nil)
            }
            if state.sessionInterruptionReason == nil {
                state.sessionInterruptionReason = .timedOut
            }
            return (cancelOperation, state.suspensionGate)
        }
        actions.cancelOperation?()
        actions.suspensionGateToInterrupt?.interrupt()
    }
    
    /// Synchronous emergency hook that interrupts the entire shared session immediately.
    public nonisolated func cancelForExpiration() {
        triggerSessionInterruption(sessionID: nil, reason: .timedOut)
    }
    
    /// Triggers session-wide expiration interruption and waits for in-flight teardown and lock
    /// release to finish.
    public func expire() async {
        cancelForExpiration()
        while true {
            switch sessionState {
            case .idle:
                return
            case .opening, .active, .tearingDown:
                await withCheckedContinuation { continuation in
                    if case .idle = sessionState {
                        continuation.resume()
                    } else {
                        idleWaiters.append(continuation)
                    }
                }
            }
        }
    }
    
    private nonisolated func triggerSessionInterruption(
        sessionID: UUID?,
        reason: ExtensionDegradedReason,
    ) {
        let actions: (
            cancellations: [@Sendable () -> Void],
            suspensionGate: SuspensionGate?,
        ) = controlState.withLock { state in
            if let sessionID, state.sessionID != sessionID {
                return ([], nil)
            }
            if state.sessionInterruptionReason == nil {
                state.sessionInterruptionReason = reason
            }
            var cancellations: [@Sendable () -> Void] = []
            for (id, var operation) in state.operations {
                if let cancel = operation.cancel {
                    cancellations.append(cancel)
                    operation.cancel = nil
                    state.operations[id] = operation
                }
            }
            return (cancellations, state.suspensionGate)
        }
        for cancel in actions.cancellations {
            cancel()
        }
        actions.suspensionGate?.interrupt()
    }
    
    /// Removes a finished operation. Interrupts the session if the remaining ones have all expired,
    /// `cancelForExpiration(operationID:)` left it running for this operation.
    private nonisolated func removeOperation(id: UUID, sessionID: UUID) {
        let suspensionGate: SuspensionGate? = controlState.withLock { state in
            guard state.sessionID == sessionID, state.operations.removeValue(forKey: id) != nil else {
                return nil
            }
            let hasOnlyExpiredOperations = !state.operations.isEmpty
                && state.operations.values.allSatisfy(\.isExpired)
            guard hasOnlyExpiredOperations, state.sessionInterruptionReason == nil else {
                return nil
            }
            state.sessionInterruptionReason = .timedOut
            return state.suspensionGate
        }
        suspensionGate?.interrupt()
    }
    
    private func finishOpeningAndRun<Result: Sendable>(
        sessionID: UUID,
        operationID: UUID,
        deadline: ContinuousClock.Instant,
        operation: @escaping @Sendable (NotificationSession, ContinuousClock.Instant) async throws -> Result,
    ) async -> ExtensionSessionOutcome<Result> {
        let waitResult: OpeningWaitResult = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                switch sessionState {
                case var .opening(opening) where opening.id == sessionID:
                    let cancelNow: ExtensionDegradedReason? = controlState.withLock { state in
                        guard state.sessionID == sessionID else {
                            return .cancelled
                        }
                        if let reason = state.sessionInterruptionReason {
                            return reason
                        }
                        if state.operations[operationID]?.isExpired == true {
                            return .timedOut
                        }
                        return nil
                    }
                    let immediateReason: ExtensionDegradedReason? = if let cancelNow {
                        cancelNow
                    } else if Task.isCancelled {
                        .cancelled
                    } else {
                        nil
                    }
                    if let immediateReason {
                        if opening.waiterIDs.count > 1 {
                            opening.waiterIDs.remove(operationID)
                            sessionState = .opening(opening)
                            removeOperation(id: operationID, sessionID: sessionID)
                            continuation.resume(returning: .degraded(immediateReason))
                            return
                        }
                        opening.cancelledWaiterIDs.insert(operationID)
                        controlState.withLock { state in
                            if state.sessionID == sessionID, state.sessionInterruptionReason == nil {
                                state.sessionInterruptionReason = immediateReason
                            }
                        }
                        opening.suspensionGate.interrupt()
                    }
                    opening.waiters[operationID] = continuation
                    sessionState = .opening(opening)
                    controlState.withLock { state in
                        guard state.sessionID == sessionID, state.operations[operationID] != nil else {
                            return
                        }
                        state.operations[operationID]?.cancel = { [weak self] in
                            Task {
                                await self?.cancelOpeningWaiter(
                                    sessionID: sessionID,
                                    operationID: operationID,
                                )
                            }
                        }
                    }
                case let .active(active) where active.id == sessionID:
                    continuation.resume(returning: .opened(active.session))
                default:
                    continuation.resume(returning: .degraded(.cancelled))
                }
            }
        } onCancel: {
            Task {
                await self.cancelOpeningWaiter(
                    sessionID: sessionID,
                    operationID: operationID,
                )
            }
        }
        
        switch waitResult {
        case let .opened(session):
            return await runOnActiveSession(
                activeID: sessionID,
                session: session,
                operationID: operationID,
                deadline: deadline,
                operation: operation,
            )
        case let .degraded(reason):
            return .degraded(reason)
        }
    }
    
    private func cancelOpeningWaiter(sessionID: UUID, operationID: UUID) {
        guard case var .opening(opening) = sessionState, opening.id == sessionID else {
            return
        }
        guard opening.waiterIDs.contains(operationID) else {
            return
        }
        let reason: ExtensionDegradedReason = controlState.withLock { state in
            if state.sessionID == sessionID, let sessionReason = state.sessionInterruptionReason {
                return sessionReason
            }
            if state.operations[operationID]?.isExpired == true {
                return .timedOut
            }
            return .cancelled
        }
        
        let remainingHealthyCount = opening.waiterIDs
            .subtracting(opening.cancelledWaiterIDs)
            .subtracting([operationID])
            .count
        if remainingHealthyCount > 0 {
            opening.waiterIDs.remove(operationID)
            opening.cancelledWaiterIDs.remove(operationID)
            let continuation = opening.waiters.removeValue(forKey: operationID)
            sessionState = .opening(opening)
            removeOperation(id: operationID, sessionID: sessionID)
            continuation?.resume(returning: .degraded(reason))
        } else {
            // Last waiter must stay attached until the open attempt releases any acquired lock.
            opening.cancelledWaiterIDs.insert(operationID)
            sessionState = .opening(opening)
            controlState.withLock { state in
                if state.sessionID == sessionID, state.sessionInterruptionReason == nil {
                    state.sessionInterruptionReason = reason
                }
            }
            opening.suspensionGate.interrupt()
        }
    }
    
    private func runOnActiveSession<Result: Sendable>(
        activeID: UUID,
        session: NotificationSession,
        operationID: UUID,
        deadline: ContinuousClock.Instant,
        operation: @escaping @Sendable (NotificationSession, ContinuousClock.Instant) async throws -> Result,
    ) async -> ExtensionSessionOutcome<Result> {
        let outcome: ExtensionSessionOutcome<Result>
        
        let initialFailure: ExtensionDegradedReason? = controlState.withLock { state in
            guard state.sessionID == activeID else {
                return .cancelled
            }
            if let reason = state.sessionInterruptionReason {
                return reason
            }
            if state.operations[operationID]?.isExpired == true {
                return .timedOut
            }
            return nil
        }
        
        if let initialFailure {
            outcome = .degraded(initialFailure)
        } else if Task.isCancelled {
            outcome = .degraded(.cancelled)
        } else {
            let operationTask = Task<Result, any Error> {
                try await operation(session, deadline)
            }
            let shouldCancelImmediately: Bool = controlState.withLock { state in
                guard state.sessionID == activeID else {
                    return true
                }
                if state.sessionInterruptionReason != nil || state.operations[operationID]?.isExpired == true {
                    return true
                }
                state.operations[operationID]?.cancel = { operationTask.cancel() }
                return false
            }
            if shouldCancelImmediately {
                operationTask.cancel()
            }
            
            do {
                let value = try await withTaskCancellationHandler {
                    try await operationTask.value
                } onCancel: {
                    operationTask.cancel()
                }
                let postFailure: ExtensionDegradedReason? = controlState.withLock { state in
                    state.operations[operationID]?.cancel = nil
                    if state.sessionID == activeID, let reason = state.sessionInterruptionReason {
                        return reason
                    }
                    if state.operations[operationID]?.isExpired == true {
                        return .timedOut
                    }
                    return nil
                }
                if let postFailure {
                    outcome = .degraded(postFailure)
                } else {
                    outcome = .completed(value)
                }
            } catch {
                let interruption: (session: ExtensionDegradedReason?, expired: Bool) = controlState.withLock { state in
                    state.operations[operationID]?.cancel = nil
                    let sessionReason = state.sessionID == activeID ? state.sessionInterruptionReason : nil
                    let expired = state.operations[operationID]?.isExpired == true
                    return (sessionReason, expired)
                }
                if let sessionReason = interruption.session {
                    outcome = .degraded(sessionReason)
                } else if interruption.expired {
                    outcome = .degraded(.timedOut)
                } else if error is CancellationError {
                    outcome = .degraded(.cancelled)
                } else if let clientError = error as? MixinClientError {
                    outcome = .degraded(ExtensionDegradedReason(clientError))
                } else if let storageError = error as? StorageError {
                    outcome = .degraded(
                        ExtensionDegradedReason(MixinClientError(storageError)),
                    )
                } else if let engineError = error as? MessagingEngineError {
                    if MessagingEngineError.isLifecycleInterruption(engineError) {
                        outcome = .degraded(.cancelled)
                    } else {
                        outcome = .degraded(.failed(.messaging(engineError)))
                    }
                } else {
                    outcome = .degraded(.failed(.lifecycleInterrupted))
                }
            }
        }
        
        if case var .active(active) = sessionState, active.id == activeID {
            active.activeOperationIDs.remove(operationID)
            if active.activeOperationIDs.isEmpty {
                controlState.withLock { state in
                    if state.sessionID == activeID {
                        state.operations[operationID]?.cancel = nil
                    }
                }
                let teardownTask = Task {
                    await self.teardownSession(active, ownerOperationID: operationID)
                }
                sessionState = .tearingDown(
                    id: activeID,
                    task: teardownTask,
                )
                _ = await teardownTask.value
            } else {
                sessionState = .active(active)
                removeOperation(id: operationID, sessionID: activeID)
            }
        } else {
            removeOperation(id: operationID, sessionID: activeID)
        }
        return outcome
    }
    
    /// Returns the reason the session was interrupted, including during teardown.
    private func teardownSession(
        _ active: ActiveSession,
        ownerOperationID: UUID?,
    ) async -> ExtensionDegradedReason? {
        let shouldFlushAcks: Bool = controlState.withLock { state in
            guard state.sessionID == active.id else {
                return false
            }
            if state.sessionInterruptionReason != nil {
                return false
            }
            if let ownerOperationID, state.operations[ownerOperationID]?.isExpired == true {
                return false
            }
            return true
        }
        if shouldFlushAcks {
            let flushTimeout = min(configuration.teardownTimeout, Self.maximumGracefulAckFlushTimeout)
            if flushTimeout > .zero {
                let flushDeadline = ContinuousClock.now.advanced(by: flushTimeout)
                let flushTask = Task {
                    await active.session.messaging.flushNotificationAcknowledgements(until: flushDeadline)
                }
                let shouldCancelFlush: Bool = controlState.withLock { state in
                    guard state.sessionID == active.id, state.sessionInterruptionReason == nil else {
                        return true
                    }
                    if let ownerOperationID {
                        if state.operations[ownerOperationID]?.isExpired == true {
                            return true
                        }
                        state.operations[ownerOperationID]?.cancel = { flushTask.cancel() }
                    }
                    return false
                }
                if shouldCancelFlush {
                    flushTask.cancel()
                }
                await flushTask.value
                if let ownerOperationID {
                    controlState.withLock { state in
                        if state.sessionID == active.id {
                            state.operations[ownerOperationID]?.cancel = nil
                        }
                    }
                }
            }
        }
        
        active.fatalEventTask.cancel()
        await active.runtime.teardown(
            timeout: configuration.teardownTimeout,
            suspensionGate: active.suspensionGate,
        )
        active.suspensionGate.reset()
        active.lockHandle.release()
        // Keep observing until the lock is released so a request during teardown is not missed.
        active.runtimePreemptionToken.cancel()
        active.storagePreemptionToken.cancel()
        let interruptionReason: ExtensionDegradedReason? = controlState.withLock { state in
            state.sessionID == active.id ? state.sessionInterruptionReason : nil
        }
        transitionToIdle(clearingSessionID: active.id)
        return interruptionReason
    }
    
    private func transitionToIdle(clearingSessionID sessionID: UUID) {
        controlState.withLock { state in
            if state.sessionID == sessionID {
                state.sessionID = nil
                state.suspensionGate = nil
                state.sessionInterruptionReason = nil
                state.operations.removeAll()
            }
        }
        switch sessionState {
        case let .opening(opening) where opening.id == sessionID:
            sessionState = .idle
        case let .active(active) where active.id == sessionID:
            sessionState = .idle
        case let .tearingDown(id, _) where id == sessionID:
            sessionState = .idle
        default:
            break
        }
        if case .idle = sessionState, !idleWaiters.isEmpty {
            let waiters = idleWaiters
            idleWaiters.removeAll()
            for waiter in waiters {
                waiter.resume()
            }
        }
    }
    
}
