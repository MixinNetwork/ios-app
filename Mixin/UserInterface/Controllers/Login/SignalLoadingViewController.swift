import UIKit
import MixinClient

final class SignalLoadingViewController: LoginLoadingViewController, CheckSessionEnvironmentChild {
    
    private let session: SignedInSession
    private let sessionHost: AppSessionHost
    private let intent: AccountVerificationIntent?
    
    private var loadingTask: Task<Void, Never>?
    
    init(
        session: SignedInSession,
        sessionHost: AppSessionHost,
        intent: AccountVerificationIntent?,
    ) {
        self.session = session
        self.sessionHost = sessionHost
        self.intent = intent
        super.init()
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    deinit {
        loadingTask?.cancel()
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.rightBarButtonItem = .customerService(
            target: self,
            action: #selector(presentCustomerService(_:)),
        )
        switch intent {
        case .signUp:
            EventReporting.report(event: .signUpSignalInit)
        case .signIn:
            EventReporting.report(event: .loginSignalInit)
        case nil:
            break
        }
        loadingTask = Task { [weak self, session, sessionHost, intent] in
            let client = session.client
            let logger = client.logs.login
            let defaults = client.userDefaults
            logger.info(
                category: "SignalLoading",
                message: "isPrekeyLoaded:\(defaults.crypto[.isPrekeyLoaded]), isSessionSynchronized:\(defaults.crypto[.isSessionSynchronized]), isCircleSynchronized:\(defaults.user[.isCircleSynchronized])",
            )
            do {
                if intent != nil && !defaults.crypto[.isPrekeyLoaded] {
                    try await client.resetLoginState(sessionID: client.sessionID)
                    try await session.web3Store.wallets.deleteWalletsAndAddresses()
                }
                try await client.prepareSignalForLogin()
                if !defaults.user[.isCircleSynchronized] {
                    guard sessionHost.signedInSession === session,
                          let lockManager = sessionHost.lockManager,
                          case let .held(leaseID) = lockManager.currentState
                    else {
                        throw MixinClientError.lifecycleInterrupted
                    }
                    var conversationIDs: Set<String> = []
                    let circles: [CircleResponse]
                    do {
                        circles = try await client.http.circles()
                    } catch {
                        logger.error(category: "SignalLoading", message: "Sync circles failed: \(error)")
                        throw error
                    }
                    for circle in circles {
                        try await client.circles.save(Circle(
                            circleID: circle.circleID,
                            name: circle.name,
                            createdAt: circle.createdAt,
                        ))
                        var offset: String?
                        do {
                            while true {
                                let page = try await client.http.circleConversations(
                                    circleID: circle.circleID,
                                    offset: offset,
                                    limit: 500,
                                )
                                try await client.circles.saveMemberships(page.map {
                                    ($0.circleID, $0.conversationID, $0.userID, $0.createdAt)
                                })
                                conversationIDs.formUnion(page.map(\.conversationID))
                                guard page.count == 500, let next = page.last?.createdAt, next != offset else {
                                    break
                                }
                                offset = next
                            }
                        } catch HTTPClient.HTTPClientError.response(.notFound) {
                            logger.error(category: "SignalLoading", message: "Sync circle conversation failed: not found")
                            continue
                        } catch {
                            logger.error(category: "SignalLoading", message: "Sync circle conversation failed: \(error)")
                            throw error
                        }
                    }
                    for id in conversationIDs {
                        do {
                            let exists = try await client.conversations.fetch(id: id) != nil
                            if exists {
                                continue
                            }
                            _ = try await client.withMessaging { engine in
                                try await engine.syncConversation(conversationID: id)
                            }
                        } catch HTTPClient.HTTPClientError.response(.notFound),
                                HTTPClient.HTTPClientError.response(.forbidden) {
                            logger.error(category: "SignalLoading", message: "Sync conversation failed: not found or forbidden")
                            continue
                        } catch {
                            logger.error(category: "SignalLoading", message: "Sync conversation failed: \(error)")
                            throw error
                        }
                    }
                    try Task.checkCancellation()
                    guard sessionHost.signedInSession === session, lockManager.currentState == .held(leaseID: leaseID) else {
                        throw MixinClientError.lifecycleInterrupted
                    }
                    defaults.user[.isCircleSynchronized] = true
                }
                self?.sessionEnvironmentChecker?.check(pin: nil)
            } catch {
                logger.error(category: "SignalLoading", message: "Signal initialization failed: \(error)")
                self?.sessionEnvironmentChecker?.reportFailure(error)
            }
        }
    }
    
    @objc private func presentCustomerService(_ sender: Any) {
        CustomerServiceViewController.invoke(
            presentLoginLogsOnLongPressingTitle: true,
            reportingTags: ["source": "signal_loading"],
        )
    }
    
}
