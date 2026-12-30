import UIKit
import CryptoKit
import UserNotifications
import WebKit
import MixinClient
import MixinReporting

@MainActor
final class AppSessionHost {
    
    enum SessionState {
        case launching
        case protectedDataUnavailable
        case requiresUpdate
        case onboarding(OnboardingClient)
        case signedIn(SignedInSession)
        case failed(MixinClientError)
    }
    
    @MainActor
    protocol Delegate: AnyObject {
        func sessionHost(_ host: AppSessionHost, didChangeState state: SessionState)
        func sessionHost(_ host: AppSessionHost, didResumeAccess client: MixinClient)
        func sessionHost(_ host: AppSessionHost, didDetectClockSkew client: MixinClient)
    }
    
    static let fiatCurrencyDidChangeNotification = Notification.Name("one.mixin.services.current.currency.did.change")

    private static let badgeUpdateInterval: Duration = .seconds(1)

    let reporter: MixinErrorReporter
    let lockManager: ProcessLockManager?
    
    lazy var callHost = CallHost(sessionHost: self)
    
    weak var delegate: (any Delegate)?
    
    private(set) var sessionState: SessionState = .launching
    private(set) var firstLaunchDate: Date?
    private(set) var isFirstLaunch: Bool?
    
    /// Use only for app lifecycle events in AppDelegate and AppSessionHost.
    /// Each access resolves the current session, which can change during asynchronous work.
    /// Views and services should use their own client's logs or an injected MixinLogger.
    var logs: MixinLoggers {
        switch sessionState {
        case let .signedIn(session):
            session.client.logs
        case let .onboarding(client):
            client.logs
        case .launching, .protectedDataUnavailable, .requiresUpdate, .failed:
            .startup
        }
    }
    
    var isSignedIn: Bool {
        signedInSession != nil
    }
    
    var signedInSession: SignedInSession? {
        switch sessionState {
        case let .signedIn(session):
            session
        case .launching, .protectedDataUnavailable, .requiresUpdate, .onboarding, .failed:
            nil
        }
    }
    
    var signedInClient: MixinClient? {
        signedInSession?.client
    }
    
    private var lockObservationTask: Task<Void, Never>?
    private var openClientTask: Task<Void, Never>?
    private var retryOpeningClientTask: Task<Void, Never>?
    private var retryOpeningClientDelay: Duration = .seconds(1)
    private var clientLifecycleTask: Task<Void, Never>?
    private var clientEventsTask: Task<Void, Never>?
    private var inAppNotificationTask: Task<Void, Never>?
    private var clientAccountTask: Task<Void, Never>?
    private var remoteNotificationTask: Task<Void, Never>?
    private var badgeUpdateTask: Task<Void, Never>?
    private var needsBadgeUpdate = false
    
    /// Replies reported as not sent, but still queued. Withdraw the notification once they are sent.
    private var unsentReplyMessageIDs: Set<String> = []
    
    nonisolated static func reportingUserID(for userID: String) -> String {
        let data = Data(userID.utf8)
        let hash = SHA256.hash(data: data)
        return hash.hexEncodedString()
    }
    
    init(reporter: MixinErrorReporter) {
        self.reporter = reporter
        do {
            let manager = try ProcessLockManager(reporter: reporter)
            self.lockManager = manager
            self.lockObservationTask = Task { [weak self] in
                for await state in await manager.states() {
                    guard let self, !Task.isCancelled else {
                        return
                    }
                    switch state {
                    case .held:
                        switch self.sessionState {
                        case .launching, .protectedDataUnavailable, .failed:
                            self.openInitialClient(manager: manager)
                        case .onboarding, .signedIn, .requiresUpdate:
                            break
                        }
                    case .protectedDataUnavailable:
                        switch self.sessionState {
                        case .launching, .failed:
                            self.updateSessionState(.protectedDataUnavailable)
                        case .protectedDataUnavailable, .onboarding, .signedIn, .requiresUpdate:
                            break
                        }
                    case .failed(.requiresUpdate):
                        self.openClientTask?.cancel()
                        self.invalidateSignedInSession()
                        self.updateSessionState(.requiresUpdate)
                        return
                    case let .failed(error):
                        switch self.sessionState {
                        case .launching, .protectedDataUnavailable, .failed:
                            self.updateSessionState(.failed(error))
                        case .onboarding, .signedIn, .requiresUpdate:
                            break
                        }
                    case .released, .acquiring, .draining, .releasing:
                        break
                    }
                }
            }
        } catch MixinClientError.protectedDataUnavailable {
            self.lockManager = nil
            self.sessionState = .protectedDataUnavailable
        } catch {
            self.lockManager = nil
            self.sessionState = .failed(error)
            reporter.report(error: error)
        }
    }
    
    deinit {
        lockObservationTask?.cancel()
        openClientTask?.cancel()
        retryOpeningClientTask?.cancel()
        clientLifecycleTask?.cancel()
        clientEventsTask?.cancel()
        inAppNotificationTask?.cancel()
        clientAccountTask?.cancel()
        remoteNotificationTask?.cancel()
        badgeUpdateTask?.cancel()
    }
    
    func didSignIn(_ client: MixinClient) {
        attachSignedInClient(client)
    }
    
    nonisolated func acquireKeepAlive(
        _ reason: ProcessKeepAliveReason,
    ) -> ProcessKeepAliveToken? {
        lockManager?.acquireKeepAlive(reason)
    }
    
    func acquireKeepAliveWithBackgroundTask(
        _ reason: ProcessKeepAliveReason,
    ) -> ProcessKeepAliveToken? {
        lockManager?.acquireKeepAliveWithBackgroundTask(reason)
    }
    
    func ensureSignedInClient() async throws(MixinClientError) -> MixinClient {
        if case .requiresUpdate = sessionState {
            throw .requiresUpdate
        }
        if let signedInClient {
            return signedInClient
        }
        guard let lockManager else {
            switch sessionState {
            case .protectedDataUnavailable:
                throw .protectedDataUnavailable
            case let .failed(error):
                throw error
            default:
                throw .clientInactive
            }
        }
        let initial = try await lockManager.openInitialClient()
        if let metadata = lockManager.launchMetadata {
            firstLaunchDate = metadata.firstLaunchDate
            isFirstLaunch = metadata.isFirstLaunch
        }
        switch initial {
        case let .signedIn(client):
            attachSignedInClient(client)
            return client
        case let .onboarding(onboarding):
            updateSessionState(.onboarding(onboarding))
            throw .notSignedIn
        }
    }
    
    /// Shared host messaging-readiness predicate used by headless background sync
    /// (e.g. silent push) and environment verification without requiring UI state.
    func isMessagingReady(for client: MixinClient) async throws -> Bool {
        if try await client.needsDatabaseUpgrade() {
            return false
        }
        let defaults = client.userDefaults
        return !defaults.global[.isClockSkewed]
            && defaults.crypto[.isPrekeyLoaded]
            && defaults.crypto[.isSessionSynchronized]
            && defaults.user[.loginPINValidated]
    }
    
    func handleBackgroundFetchNotification(
        completionHandler: @escaping (UIBackgroundFetchResult) -> Void,
    ) {
        let isActive = UIApplication.shared.applicationState == .active
        if isActive {
            logs.general.info(
                category: "AppSessionHost",
                message: "Received remote notification, app is active",
            )
            completionHandler(.noData)
            return
        }
        guard let lockManager else {
            completionHandler(.noData)
            return
        }
        
        let token = lockManager.acquireKeepAlive(.silentPush(UUID()))
        Task { @MainActor [weak self] in
            let result: UIBackgroundFetchResult
            if let self {
                do {
                    try await lockManager.waitUntilHeld(timeout: .seconds(5))
                    let client = try await self.ensureSignedInClient()
                    client.logs.general.info(
                        category: "AppSessionHost",
                        message: "Received remote notification, app is active: false",
                    )
                    if try await self.isMessagingReady(for: client) {
                        try await client.syncPendingMessages(timeout: .seconds(20))
                        if let unread = try? await client.conversations.unreadMessageCountWithoutMuted() {
                            UIApplication.shared.applicationIconBadgeNumber = min(99, unread)
                        }
                        result = .newData
                    } else {
                        result = .noData
                    }
                } catch {
                    if !MixinClientError.isLifecycleInterruption(error),
                       let clientError = error as? MixinClientError,
                       clientError != .protectedDataUnavailable,
                       clientError != .notSignedIn
                    {
                        switch clientError {
                        case .processLock(.timedOut):
                            break
                        default:
                            self.reporter.report(error: error)
                        }
                    }
                    result = .noData
                }
            } else {
                result = .noData
            }
            token.release()
            await lockManager.waitUntilReleasedOrDemanded()
            completionHandler(result)
        }
    }
    
    /// Sends a reply typed in a notification. The app may be suspended or launched in the background
    /// for it, so keep the process lock until the reply is sent, or at least persisted for later.
    func sendNotificationReply(
        _ reply: NotificationManager.Reply,
        notificationTitle: String,
    ) async {
        let token = lockManager?.acquireKeepAlive(.notificationReply(UUID()))
        // Schedule before any work. It tells the user even if the app is suspended or killed halfway.
        await NotificationManager.shared.requestReplyFailureNotification(
            .unconfirmed,
            title: notificationTitle,
            messageID: reply.messageID,
            conversationID: reply.conversationID,
        )
        let failure = await performNotificationReply(reply)
        switch failure {
        case .none:
            NotificationManager.shared.removeReplyFailureNotification(messageID: reply.messageID)
        case let .some(failure):
            if failure == .notSent {
                unsentReplyMessageIDs.insert(reply.messageID)
            }
            await NotificationManager.shared.requestReplyFailureNotification(
                failure,
                title: notificationTitle,
                messageID: reply.messageID,
                conversationID: reply.conversationID,
            )
        }
        token?.release()
        await lockManager?.waitUntilReleasedOrDemanded()
    }
    
    func registerRemoteNotificationToken(_ deviceToken: Data) {
        remoteNotificationTask?.cancel()
        PushNotificationDiagnostic.global.token = .success(Date())
        let tokenHex = deviceToken.hexEncodedString()
        guard let client = signedInClient else {
            PushNotificationDiagnostic.global.registration = .noSession
            return
        }
        remoteNotificationTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self, self.signedInClient === client else {
                    PushNotificationDiagnostic.global.registration = .noSession
                    return
                }
                do {
                    _ = try await client.http.updateSession(
                        notificationToken: tokenHex,
                        voipToken: nil,
                        deviceCheckToken: nil,
                    )
                    PushNotificationDiagnostic.global.registration = .success(Date())
                    return
                } catch {
                    guard !Task.isCancelled else {
                        return
                    }
                    PushNotificationDiagnostic.global.registration = .failed(error)
                    do {
                        try await Task.sleep(for: .seconds(5))
                    } catch {
                        PushNotificationDiagnostic.global.registration = .failed(error)
                        return
                    }
                }
            }
        }
    }
    
    /// Updates immediately if there is no recent update. Otherwise requests are combined into
    /// a single update after `badgeUpdateInterval`.
    func updateApplicationIconBadgeNumber() {
        guard let client = signedInClient else {
            return
        }
        needsBadgeUpdate = true
        guard badgeUpdateTask == nil else {
            return
        }
        badgeUpdateTask = Task { @MainActor [weak self] in
            // Once cancelled, `badgeUpdateTask` may belong to another session. Leave it untouched.
            while !Task.isCancelled {
                guard let self, self.needsBadgeUpdate else {
                    self?.badgeUpdateTask = nil
                    return
                }
                // Reset before reading, any request during the read needs another update
                self.needsBadgeUpdate = false
                await self.performBadgeUpdate(client: client)
                try? await Task.sleep(for: Self.badgeUpdateInterval)
            }
        }
    }

    private func performBadgeUpdate(client: MixinClient) async {
        do {
            guard try await !(client.needsDatabaseUpgrade()) else {
                return
            }
            let unread = try await client.conversations.unreadMessageCountWithoutMuted()
            guard !Task.isCancelled, signedInClient === client else {
                return
            }
            UIApplication.shared.applicationIconBadgeNumber = min(99, unread)
        } catch {
            // Cancelled only when the session is invalidated
            if !Task.isCancelled, !MixinClientError.isLifecycleInterruption(error) {
                client.logs.general.error(
                    category: "AppSessionHost",
                    message: "Failed to update badge count: \(error)",
                )
            }
        }
    }

    private func performNotificationReply(
        _ reply: NotificationManager.Reply,
    ) async -> NotificationManager.ReplyFailure? {
        do {
            guard let lockManager else {
                throw MixinClientError.clientInactive
            }
            try await lockManager.waitUntilHeld(timeout: .seconds(5))
            let client = try await ensureSignedInClient()
            guard try await isMessagingReady(for: client) else {
                client.logs.general.error(
                    category: "AppSessionHost",
                    message: "Notification reply is dropped, messaging is not ready",
                )
                return .failed
            }
            let recipientID: String?
            let security: OutgoingTransportSecurity
            switch reply.recipient {
            case .group:
                recipientID = nil
                security = .signal
            case let .contact(id):
                recipientID = id
                security = .signal
            case let .bot(id):
                recipientID = id
                let app = try await client.apps.fetch(userID: id)
                security = app?.capabilities?.contains("ENCRYPTED") == true ? .encrypted : .plain
            }
            let request = OutgoingMessageRequest(
                messageID: reply.messageID,
                conversationID: reply.conversationID,
                recipientID: recipientID,
                payload: .text(reply.text, security: security),
                quoteMessageID: reply.quoteMessageID,
                expireIn: 0,
            )
            // Persist the reply before anything else that may fail
            _ = try await client.enqueueMessage(request)
            do {
                try await client.withMessaging { messaging in
                    try await messaging.markConversationRead(conversationID: request.conversationID)
                }
            } catch {
                client.logs.general.warning(
                    category: "AppSessionHost",
                    message: "Failed to mark conversation read on reply: \(error)",
                )
            }
            let status = await client.sendEnqueuedMessage(
                id: request.messageID,
                timeout: .seconds(10),
            )
            switch status {
            case .sent, .delivered, .read:
                return nil
            case .sending:
                return .notSent
            case .failed:
                return .failed
            case .unknown, .none:
                return .unconfirmed
            }
        } catch {
            logs.general.error(
                category: "AppSessionHost",
                message: "Failed to send notification reply: \(error)",
            )
            if !MixinClientError.isLifecycleInterruption(error) {
                reporter.report(error: error)
            }
            return .failed
        }
    }
    
    private func invalidateSignedInSession() {
        unsentReplyMessageIDs.removeAll()
        signedInSession?.invalidate()
        PushNotificationDiagnostic.global.reset()
        clientLifecycleTask?.cancel()
        clientLifecycleTask = nil
        clientEventsTask?.cancel()
        clientEventsTask = nil
        inAppNotificationTask?.cancel()
        inAppNotificationTask = nil
        clientAccountTask?.cancel()
        clientAccountTask = nil
        remoteNotificationTask?.cancel()
        remoteNotificationTask = nil
        badgeUpdateTask?.cancel()
        badgeUpdateTask = nil
        needsBadgeUpdate = false
    }

    private func attachSignedInClient(_ client: MixinClient) {
        if case .requiresUpdate = sessionState {
            return
        }
        if signedInClient === client {
            return
        }
        invalidateSignedInSession()
        
        let session = SignedInSession(client: client, callHost: callHost)
        updateSessionState(.signedIn(session))
        session.membershipTransactions.resumeUnfinished()
        
        var fiatCurrencyCode = client.accountSnapshot.fiatCurrency
        clientAccountTask = Task { @MainActor [weak self] in
            for await account in await client.accountUpdates() {
                guard let self, !Task.isCancelled, self.signedInClient === client else {
                    return
                }
                let userIDHash = Self.reportingUserID(for: account.userID)
                ErrorReporting.registerUser(
                    userIDHash: userIDHash,
                    identityNumber: account.identityNumber,
                    fullName: account.fullName,
                )
                EventReporting.registerUser(
                    account,
                    userIDHash: userIDHash,
                    logger: client.logs.general,
                )
                if account.fiatCurrency != fiatCurrencyCode {
                    fiatCurrencyCode = account.fiatCurrency
                    NotificationCenter.default.post(name: Self.fiatCurrencyDidChangeNotification, object: nil)
                }
            }
        }
        
        clientLifecycleTask = Task { @MainActor [weak self] in
            for await event in await client.lifecycleEvents() {
                guard let self, !Task.isCancelled, self.signedInClient === client else {
                    return
                }
                switch event {
                case .didResumeAccess:
                    self.signedInSession?.membershipTransactions.resumeUnfinished()
                    // The notification service may have received transfers in the meantime
                    self.signedInSession?.managedTasks.submit(SyncOutputsTask())
                    self.updateApplicationIconBadgeNumber()
                    self.delegate?.sessionHost(self, didResumeAccess: client)
                case .clockSkewDetected:
                    self.delegate?.sessionHost(self, didDetectClockSkew: client)
                case .invalidated:
                    Keychain.shared.clearPIN()
                    self.signedInSession?.walletConnect.disconnectAllSessions()
                    // This task is the lifecycle task. Detach it first, otherwise it's cancelled and
                    // fails to wait for the lock below.
                    self.clientLifecycleTask = nil
                    self.invalidateSignedInSession()
                    
                    WKWebsiteDataStore.default().removeAuthenticationRelatedData()
                    Web3PopupCoordinator.rejectAllPopups()
                    
                    UIApplication.shared.setShortcutItemsEnabled(false)
                    UIApplication.shared.applicationIconBadgeNumber = 1
                    UIApplication.shared.applicationIconBadgeNumber = 0
                    
                    let notificationCenter = UNUserNotificationCenter.current()
                    notificationCenter.removeAllPendingNotificationRequests()
                    notificationCenter.removeAllDeliveredNotifications()
                    UIApplication.shared.unregisterForRemoteNotifications()
                    
                    ErrorReporting.clearUser()
                    EventReporting.clearUser()
                    PushNotificationDiagnostic.global.token = .never
                    PushNotificationDiagnostic.global.registration = .unknown
                    
                    guard let lockManager = self.lockManager else {
                        self.updateSessionState(.launching)
                        return
                    }
                    do {
                        let onboarding = try await lockManager.openOnboardingClient()
                        self.updateSessionState(.onboarding(onboarding))
                    } catch MixinClientError.protectedDataUnavailable {
                        self.updateSessionState(.protectedDataUnavailable)
                    } catch let error as MixinClientError {
                        if MixinClientError.isLifecycleInterruption(error) {
                            self.updateSessionState(.launching)
                            if case .held = lockManager.currentState {
                                self.openInitialClient(manager: lockManager)
                            }
                        } else {
                            self.updateSessionState(.failed(error))
                        }
                    } catch {
                        if MixinClientError.isLifecycleInterruption(error) {
                            self.updateSessionState(.launching)
                            if case .held = lockManager.currentState {
                                self.openInitialClient(manager: lockManager)
                            }
                        } else {
                            self.reporter.report(error: error)
                        }
                    }
                    return
                }
            }
        }
        
        clientEventsTask = Task { @MainActor [weak self] in
            for await event in await client.events() {
                guard let self, !Task.isCancelled, self.signedInClient === client else {
                    return
                }
                PlaylistManager.shared.receive(event, client: client)
                switch event {
                case let .messageStatusUpdated(messageID, status):
                    if status != .sending, status != .failed,
                       self.unsentReplyMessageIDs.remove(messageID) != nil
                    {
                        NotificationManager.shared.removeReplyFailureNotification(messageID: messageID)
                    }
                    self.updateApplicationIconBadgeNumber()
                case let .messageRecalled(messageID, _, _):
                    UNUserNotificationCenter.current().removeNotifications(withIdentifiers: [messageID])
                    self.updateApplicationIconBadgeNumber()
                case .messageInserted,
                     .messagesExpired,
                     .conversationMarkedRead,
                     .conversationSynced:
                    self.updateApplicationIconBadgeNumber()
                case .connectionStateChanged(.connected):
                    if UIApplication.shared.applicationState != .background {
                        self.signedInSession?.backups.start(immediately: false)
                    }
                case let .legacySnapshotReceived(assetID):
                    self.signedInSession?.managedTasks.submit(RefreshLegacyAssetTask(assetID: assetID))
                case let .safeSnapshotReceived(snapshotID, assetID, inscriptionHash):
                    self.signedInSession?.managedTasks.submit(SyncOutputsTask())
                    client.runTaskIgnoringLifecycleInterruption(category: "AppSessionHost") {
                        guard let snapshot = try await client.safeSnapshots.fetch(id: snapshotID) else {
                            return
                        }
                        await MainActor.run {
                            NotificationCenter.default.post(
                                name: UserStore.SafeSnapshots.didSaveNotification,
                                object: nil,
                                userInfo: [UserStore.SafeSnapshots.snapshotsUserInfoKey: [snapshot]],
                            )
                        }
                        guard inscriptionHash == nil else {
                            return
                        }
                        var tags: [String: String] = [:]
                        if let token = try await client.tokens.fetch(assetID: assetID) {
                            tags["asset_symbol"] = token.symbol
                            tags["asset_level"] = EventReporting.assetLevel(
                                decimalUSDPrice: token.decimalUSDPrice,
                                decimalAmount: snapshot.decimalAmount,
                            )
                        }
                        EventReporting.report(event: .receiveSuccess, tags: tags)
                    }
                case let .inscriptionSynced(inscriptionHash, _, snapshotID):
                    client.runTaskIgnoringLifecycleInterruption(category: "AppSessionHost") {
                        guard let item = try await client.inscriptions.item(hash: inscriptionHash) else {
                            return
                        }
                        var userInfo: [String: Any] = [RefreshInscriptionTask.UserInfoKey.item: item]
                        if let snapshotID {
                            userInfo[RefreshInscriptionTask.UserInfoKey.snapshotID] = snapshotID
                        }
                        NotificationCenter.default.post(
                            name: RefreshInscriptionTask.didFinishNotification,
                            object: client,
                            userInfo: userInfo,
                        )
                    }
                default:
                    break
                }
            }
        }
        
        // Handle messages one by one with a dedicated stream. A burst of them neither occupies
        // all database readers, nor delays the events above.
        inAppNotificationTask = Task {
            for await event in await client.events() {
                guard !Task.isCancelled else {
                    return
                }
                switch event {
                case let .messageInserted(messageID, conversationID, .blaze(source, silent)),
                     let .messageRedecrypted(messageID, conversationID, .blaze(source, silent)):
                    await NotificationManager.shared.requestInAppNotification(
                        messageID: messageID,
                        conversationID: conversationID,
                        source: source,
                        silent: silent,
                        client: client,
                    )
                default:
                    break
                }
            }
        }
    }
    
    private func openInitialClient(manager: ProcessLockManager) {
        guard openClientTask == nil else {
            return
        }
        openClientTask = Task { @MainActor [weak self] in
            defer {
                self?.openClientTask = nil
            }
            guard let self else {
                return
            }
            while true {
                do throws(MixinClientError) {
                    let initial = try await manager.openInitialClient()
                    guard !Task.isCancelled else {
                        return
                    }
                    if let metadata = manager.launchMetadata {
                        self.firstLaunchDate = metadata.firstLaunchDate
                        self.isFirstLaunch = metadata.isFirstLaunch
                    }
                    switch initial {
                    case let .onboarding(onboarding):
                        self.updateSessionState(.onboarding(onboarding))
                    case let .signedIn(client):
                        self.attachSignedInClient(client)
                    }
                    return
                } catch .protectedDataUnavailable {
                    self.updateSessionState(.protectedDataUnavailable)
                    return
                } catch .requiresUpdate {
                    // Handled by lockObservationTask
                    return
                } catch {
                    guard MixinClientError.isLifecycleInterruption(error) else {
                        self.updateSessionState(.failed(error))
                        return
                    }
                    // The lock may have been acquired again before this task ends, and lockObservationTask
                    // ignores that because this task is running. Otherwise it opens the client later.
                    guard !Task.isCancelled, case .held = manager.currentState else {
                        return
                    }
                    switch self.sessionState {
                    case .launching, .protectedDataUnavailable, .failed:
                        continue
                    case .onboarding, .signedIn, .requiresUpdate:
                        return
                    }
                }
            }
        }
    }
    
    private func updateSessionState(_ newState: SessionState) {
        // Late login and sign-out callbacks must not replace the update screen.
        if case .requiresUpdate = sessionState {
            return
        }
        let previousError: MixinClientError? = switch sessionState {
        case let .failed(error):
            error
        case .launching, .protectedDataUnavailable, .requiresUpdate, .onboarding, .signedIn:
            nil
        }
        sessionState = newState
        retryOpeningClientTask?.cancel()
        retryOpeningClientTask = nil
        if case let .failed(error) = newState {
            // Don't report the same error on every retry
            if error != previousError {
                reporter.report(error: error)
                logs.general.error(
                    category: "AppSessionHost",
                    message: "Failed to open client, will retry: \(error)",
                )
            }
            // `ProcessLockManager` keeps waiting for a busy lock by itself. This is for other errors,
            // e.g. from the keychain or the databases, which may be temporary as well.
            let delay = retryOpeningClientDelay
            retryOpeningClientDelay = min(delay * 2, .seconds(30))
            retryOpeningClientTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: delay)
                guard let self, !Task.isCancelled, let lockManager = self.lockManager else {
                    return
                }
                self.openInitialClient(manager: lockManager)
            }
        } else {
            retryOpeningClientDelay = .seconds(1)
        }
        delegate?.sessionHost(self, didChangeState: newState)
    }
    
}
