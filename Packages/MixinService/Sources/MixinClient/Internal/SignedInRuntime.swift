import Foundation

struct UnlockedResources: Sendable {
    
    let lease: ExclusiveLease
    let userDefaults: AppGroupUserDefaults
    let keychain: AppGroupKeychain
    let hostRouter: HostRouter
    let authenticator: Authenticator
    let deviceID: String
    
    init(lease: ExclusiveLease) throws(MixinClientError) {
        guard lease.isActive else {
            throw .lifecycleInterrupted
        }
        let userDefaults = AppGroupUserDefaults.open(
            suiteName: MixinClientConfiguration.appGroupIdentifier,
        )
        
        let keychain = AppGroupKeychain(
            accessGroup: MixinClientConfiguration.appGroupIdentifier,
            lease: lease,
        )
        let deviceID: String
        do {
            let store = DeviceIdentifierStore(
                accessGroup: MixinClientConfiguration.appGroupIdentifier
            )
            deviceID = try store.deviceID()
        } catch {
            throw MixinClientError(error)
        }
        
        let authenticator: Authenticator
        do {
            authenticator = try Authenticator(
                userDefaults: userDefaults,
                keychain: keychain,
            )
        } catch {
            throw MixinClientError(error)
        }
        
        self.lease = lease
        self.userDefaults = userDefaults
        self.keychain = keychain
        self.hostRouter = HostRouter(userDefaults: userDefaults)
        self.authenticator = authenticator
        self.deviceID = deviceID
    }
    
    init(
        lease: ExclusiveLease,
        userDefaults: AppGroupUserDefaults,
        keychain: AppGroupKeychain,
        hostRouter: HostRouter,
        authenticator: Authenticator,
        deviceID: String,
    ) {
        self.lease = lease
        self.userDefaults = userDefaults
        self.keychain = keychain
        self.hostRouter = hostRouter
        self.authenticator = authenticator
        self.deviceID = deviceID
    }
    
    func checkAppVersion() throws(MixinClientError) {
        guard lease.isActive else {
            throw .lifecycleInterrupted
        }
        if userDefaults.global[.requiresUpdateVersion] == Bundle.main.fullVersion {
            throw .requiresUpdate
        }
    }
    
    func recordRequiredUpdate() -> Bool {
        // A delayed event must never write on behalf of a different session.
        lease.performIfActive {
            userDefaults.global[.requiresUpdateVersion] = Bundle.main.fullVersion
        }
    }
    
    func recordClockSkew() -> Bool {
        lease.performIfActive {
            userDefaults.global[.isClockSkewed] = true
        }
    }
    
    /// Saves the event for every process. Returns `nil` if an extension can keep running.
    func recordExtensionStop(for event: MessagingFatalEvent) -> ExtensionDegradedReason? {
        switch event {
        case .http(.requiresUpdate), .webSocket(.requiresUpdate):
            recordRequiredUpdate() ? .requiresUpdate : nil
        case .http(.clockSkewDetected), .webSocket(.handshakeFailed(.clockSkewDetected)):
            recordClockSkew() ? .clockSkewed : nil
        default:
            nil
        }
    }
    
}

struct PendingUpgradeRuntime: Sendable {
    
    let resources: UnlockedResources
    var authSession: Authenticator.Session
    let userDefaults: AccountUserDefaults
    let http: HTTPClient
    let fileLogSink: FileLogSink
    
    var lease: ExclusiveLease {
        resources.lease
    }
    
    init(
        resources: UnlockedResources,
        authSession: Authenticator.Session,
        fileLogSink: FileLogSink,
    ) {
        let account = authSession.account
        let userDefaults = resources.userDefaults.scoped(to: account.identityNumber)
        let logger = MixinLogger(domain: .general, fileLogSink: fileLogSink)
        let http = HTTPClient(
            lease: resources.lease,
            deviceID: resources.deviceID,
            hostRouter: resources.hostRouter,
            signer: authSession.signer,
            logger: logger,
        )
        self.resources = resources
        self.authSession = authSession
        self.userDefaults = userDefaults
        self.http = http
        self.fileLogSink = fileLogSink
    }
    
    init(
        resources: UnlockedResources,
        authSession: Authenticator.Session,
        userDefaults: AccountUserDefaults,
        http: HTTPClient,
        fileLogSink: FileLogSink,
    ) {
        self.resources = resources
        self.authSession = authSession
        self.userDefaults = userDefaults
        self.http = http
        self.fileLogSink = fileLogSink
    }
    
}

struct SignedInRuntime: Sendable {
    
    let resources: UnlockedResources
    var authSession: Authenticator.Session
    let lease: ExclusiveLease
    let userDefaults: AccountUserDefaults
    let keychain: AppGroupKeychain
    let hostRouter: HostRouter
    let authenticator: Authenticator
    let sessionPrivateKey: Ed25519PrivateKey
    let pinToken: Data?
    let deviceID: String
    let storage: StorageCluster
    let managedDatabases: ManagedDatabaseRegistry
    let signalEngine: SignalProtocolEngine
    let http: HTTPClient
    let webSocket: WebSocketClient
    let managedTasks: ManagedTaskQueue
    let messaging: MessagingEngine
    let fileLogSink: FileLogSink
    let attachments: AttachmentStorageLocation
    
    var account: Account {
        authSession.account
    }
    
    init(
        resources: UnlockedResources,
        authSession: Authenticator.Session,
        fileLogSink: FileLogSink,
        container: AppGroupContainer,
        managedTasks: ManagedTaskQueue,
        reporter: MixinErrorReporter,
        migrationPolicy: DatabaseMigrationPolicy,
        existingHTTP: HTTPClient?,
    ) throws(MixinClientError) {
        try resources.checkAppVersion()
        let account = authSession.account
        let userDefaults = resources.userDefaults.scoped(to: account.identityNumber)
        let databaseLogger = MixinLogger(domain: .database, fileLogSink: fileLogSink)
        let storage: StorageCluster
        do {
            storage = try StorageCluster(
                container: container,
                identityNumber: account.identityNumber,
                lease: resources.lease,
                userDefaults: userDefaults,
                migrationPolicy: migrationPolicy,
                onFatalError: { error in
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
        
        if migrationPolicy == .migrate {
            do {
                try storage.userStore.writeSync { db in
                    try User(account: account).save(db)
                }
            } catch {
                try? storage.close()
                switch error {
                case .queryFailed, .migrationFailed, .databaseOpenFailed:
                    reporter.report(error: error)
                default:
                    break
                }
                throw MixinClientError(error)
            }
        }
        
        let logger = MixinLogger(domain: .general, fileLogSink: fileLogSink)
        let signalEngine: SignalProtocolEngine
        do {
            signalEngine = try SignalProtocolEngine(
                store: storage.signalStore,
                localAccountID: account.userID,
                logger: logger,
            )
        } catch {
            try? storage.close()
            if !MessagingEngineError.isLifecycleInterruption(error) {
                reporter.report(error: error)
            }
            throw .crypto(error)
        }
        
        // In-flight requests from before the database upgrade share the same fatal event stream.
        let http = existingHTTP ?? HTTPClient(
            lease: resources.lease,
            deviceID: resources.deviceID,
            hostRouter: resources.hostRouter,
            signer: authSession.signer,
            logger: logger,
        )
        let webSocket = WebSocketClient(
            deviceID: resources.deviceID,
            hostRouter: resources.hostRouter,
            signer: authSession.signer,
            process: resources.lease.profile,
            logger: logger,
        )
        let accountContext = MessagingAccountContext(
            userID: account.userID,
            identityNumber: account.identityNumber,
            sessionID: account.sessionID,
            fullName: account.fullName,
        )
        
        let messaging: MessagingEngine
        do {
            messaging = try MessagingEngine(
                account: accountContext,
                storage: storage,
                httpClient: http,
                webSocketClient: webSocket,
                signalEngine: signalEngine,
                managedTasks: managedTasks,
                logger: logger,
                reporter: reporter,
            )
        } catch {
            try? storage.close()
            if case .queryFailed = error {
                reporter.report(error: error)
            }
            throw MixinClientError(error)
        }
        
        let attachments = AttachmentStorageLocation(
            container: container,
            identityNumber: account.identityNumber,
        )
        
        self.resources = resources
        self.authSession = authSession
        self.lease = resources.lease
        self.userDefaults = userDefaults
        self.keychain = resources.keychain
        self.hostRouter = resources.hostRouter
        self.authenticator = resources.authenticator
        self.sessionPrivateKey = authSession.sessionPrivateKey
        self.pinToken = authSession.pinToken
        self.deviceID = resources.deviceID
        self.storage = storage
        self.managedDatabases = ManagedDatabaseRegistry()
        self.signalEngine = signalEngine
        self.http = http
        self.webSocket = webSocket
        self.managedTasks = managedTasks
        self.messaging = messaging
        self.fileLogSink = fileLogSink
        self.attachments = attachments
    }
    
    func teardown(timeout: Duration, suspensionGate: SuspensionGate) async {
        let watchdog = Task {
            try await Task.sleep(for: timeout)
            suspensionGate.interrupt()
        }
        
        await webSocket.stop()
        await messaging.teardown()
        await managedTasks.stop()
        lease.revoke()
        try? closeStorage()
        await fileLogSink.flush()
        watchdog.cancel()
        _ = await watchdog.result
    }
    
    func closeStorage() throws(StorageError) {
        var firstError: StorageError?
        do {
            try managedDatabases.closeAll()
        } catch {
            firstError = firstError ?? error
        }
        do {
            try storage.close()
        } catch {
            firstError = firstError ?? error
        }
        if let firstError {
            throw firstError
        }
    }
    
}
