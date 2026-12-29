import Foundation

public actor OnboardingClient: ProcessLockParticipant {
    
    private struct UnauthenticatedRuntime: Sendable {
        let resources: UnlockedResources
        let http: HTTPClient
    }
    
    private enum Status {
        case suspended
        case active(UnauthenticatedRuntime)
        case invalidating
        case invalidated
    }
    
    public nonisolated let logs: MixinLoggers
    public nonisolated let deviceID: String
    public nonisolated let firstLaunchDate: Date
    public nonisolated let userDefaults: OnboardingUserDefaultsService
    
    public var http: HTTPClient {
        get async throws {
            let runtime = try await waitForActiveRuntime()
            try Task.checkCancellation()
            return runtime.http
        }
    }
    
    private let lockManager: ProcessLockManager
    private let configuration: MixinClientConfiguration
    private let reporter: MixinErrorReporter
    private let fileLogSink: FileLogSink
    private let userDefaultsAccess: UserDefaultsAccess
    
    private var status: Status = .suspended
    private var readyWaiters: [UUID: CheckedContinuation<UnauthenticatedRuntime, any Error>] = [:]
    
    init(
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
        let fileLogSink = FileLogSink(
            container: container,
            profile: .mainApp,
            destination: .login,
        )
        self.fileLogSink = fileLogSink
        self.logs = MixinLoggers(fileLogSink: fileLogSink)
        self.deviceID = deviceID
        self.firstLaunchDate = firstLaunchDate
        self.userDefaults = OnboardingUserDefaultsService(access: access)
        self.lockManager = lockManager
        self.configuration = configuration
        self.reporter = reporter
        self.userDefaultsAccess = access
    }
    
    deinit {
        userDefaultsAccess.invalidate()
        for continuation in readyWaiters.values {
            continuation.resume(throwing: MixinClientError.clientInvalidated)
        }
    }
    
    public func loginLog() async throws -> String {
        try await fileLogSink.loginLog()
    }
    
    public func initializeSignalIdentity() async throws -> UInt32 {
        let runtime = try await waitForActiveRuntime()
        try Task.checkCancellation()
        return try SignalProtocolEngine.initializeSignalIdentity(
            userDefaults: runtime.resources.userDefaults,
        )
    }
    
    public func mnemonicsEntropy() async throws -> Data? {
        let runtime = try await waitForActiveRuntime()
        try Task.checkCancellation()
        return try runtime.resources.keychain.data(for: .mnemonics)
    }
    
    public func setMnemonicsEntropy(_ entropy: Data?) async throws {
        let runtime = try await waitForActiveRuntime()
        try Task.checkCancellation()
        if let entropy {
            try runtime.resources.keychain.setData(entropy, for: .mnemonics)
        } else {
            try runtime.resources.keychain.removeData(for: .mnemonics)
        }
    }
    
    @discardableResult
    public func signIn(
        account: Account,
        sessionPrivateKey: Ed25519PrivateKey,
        pinToken: Data?,
    ) async throws(MixinClientError) -> MixinClient {
        switch status {
        case .invalidating, .invalidated:
            throw .clientInvalidated
        case .suspended, .active:
            break
        }
        return try await lockManager.commitSignIn(
            from: self,
            account: account,
            sessionPrivateKey: sessionPrivateKey,
            pinToken: pinToken,
        )
    }
    
    // MARK: - Internal sign-in transition hooks (called inside ProcessLockManager exclusive transition)
    
    func persistCredentialsForSignIn(
        account: Account,
        sessionPrivateKey: Ed25519PrivateKey,
        pinToken: Data?,
    ) async throws(MixinClientError) {
        guard case let .active(runtime) = status else {
            throw .clientInvalidated
        }
        status = .invalidating
        resumeAllReadyWaiters(with: .failure(MixinClientError.clientInvalidated))
        
        do {
            try await runtime.resources.authenticator.signIn(
                account: account,
                sessionPrivateKey: sessionPrivateKey,
                pinToken: pinToken,
            )
        } catch {
            status = .active(runtime)
            switch error {
            case .accountEncodingFailed, .keychainFailure:
                reporter.report(error: error)
            default:
                break
            }
            throw MixinClientError(error)
        }
        
        await fileLogSink.flush()
    }
    
    func invalidate(timeout: Duration) async {
        await deactivate(timeout: timeout)
        userDefaultsAccess.invalidate()
        status = .invalidated
        resumeAllReadyWaiters(with: .failure(MixinClientError.clientInvalidated))
    }
    
    // MARK: - ProcessLockParticipant
    
    func activate(
        lease: ExclusiveLease,
        container: AppGroupContainer,
    ) async throws(MixinClientError) {
        switch status {
        case .invalidated:
            throw .clientInvalidated
        case .suspended, .active, .invalidating:
            break
        }
        let resources = try UnlockedResources(lease: lease)
        guard await resources.authenticator.session == nil else {
            throw .alreadySignedIn
        }
        activate(resources: resources)
    }
    
    func activate(resources: UnlockedResources) {
        let http = HTTPClient(
            lease: resources.lease,
            deviceID: resources.deviceID,
            hostRouter: resources.hostRouter,
            signer: nil,
            logger: logs.login,
        )
        let runtime = UnauthenticatedRuntime(
            resources: resources,
            http: http,
        )
        status = .active(runtime)
        resumeAllReadyWaiters(with: .success(runtime))
    }
    
    func prepareForSuspension(deadline: ContinuousClock.Instant) async {
        // Nothing to drain while signed out.
    }
    
    func deactivate(timeout: Duration) async {
        switch status {
        case let .active(runtime):
            status = .suspended
            runtime.resources.lease.revoke()
            await fileLogSink.flush()
        case .invalidating:
            // The sign-in is rolled back. Wait for the next activation.
            status = .suspended
        case .suspended, .invalidated:
            break
        }
    }
    
    func lockStateDidChange(_ state: ProcessLockManager.State) async {
        switch state {
        case .released:
            resumeAllReadyWaiters(with: .failure(MixinClientError.lifecycleInterrupted))
        case .protectedDataUnavailable:
            resumeAllReadyWaiters(with: .failure(MixinClientError.protectedDataUnavailable))
        case let .failed(error):
            resumeAllReadyWaiters(with: .failure(error))
        case .acquiring, .held, .draining, .releasing:
            break
        }
    }
    
    // MARK: - Readiness waiting
    
    private func waitForActiveRuntime() async throws -> UnauthenticatedRuntime {
        switch status {
        case let .active(runtime):
            return runtime
        case .invalidating, .invalidated:
            throw MixinClientError.clientInvalidated
        case .suspended:
            break
        }
        switch lockManager.currentState {
        case .released:
            if !lockManager.hasPendingActivation {
                throw MixinClientError.lifecycleInterrupted
            }
        case .protectedDataUnavailable:
            throw MixinClientError.protectedDataUnavailable
        case let .failed(error):
            throw error
        case .acquiring, .held, .draining, .releasing:
            break
        }
        
        let waiterID = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                switch self.status {
                case let .active(runtime):
                    continuation.resume(returning: runtime)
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
    
    private func resumeReadyWaiter(
        id: UUID,
        with result: Result<UnauthenticatedRuntime, any Error>,
    ) {
        guard let continuation = readyWaiters.removeValue(forKey: id) else {
            return
        }
        continuation.resume(with: result)
    }
    
    private func resumeAllReadyWaiters(
        with result: Result<UnauthenticatedRuntime, any Error>,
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
    
}
