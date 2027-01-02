import Foundation
import Combine
import OrderedCollections
import WalletConnectSign
import MixinClient
import MixinFoundation

@MainActor
final class WalletConnectService {
    
    private static let walletDescription = "An open source cryptocurrency wallet with Signal messaging. Fully non-custodial and recoverable with phone number and TIP."
    
    private static var isSDKConfigured = false
    
    @Published
    private(set) var sessions: [WalletConnectSession] = []
    
    private let logger: MixinLogger
    
    private weak var signedInSession: SignedInSession?
    private weak var connectionHud: Hud?
    
    private var subscribes = Set<AnyCancellable>()
    
    init(logger: MixinLogger) {
        self.logger = logger
    }
    
    func start(session: SignedInSession) {
        Self.configureSDKIfNeeded()
        signedInSession = session
        subscribes.removeAll()
        Sign.instance.sessionsPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] sessions in
                MainActor.assumeIsolated {
                    self?.reloadSessions(sessions: sessions)
                }
            }
            .store(in: &subscribes)
        Sign.instance.sessionProposalPublisher
            .sink { [weak self] (proposal, context) in
                Task { @MainActor in
                    self?.show(proposal: proposal)
                }
            }
            .store(in: &subscribes)
        Sign.instance.sessionRequestPublisher
            .sink { [weak self] (request, context) in
                Task { @MainActor in
                    self?.handle(request: request)
                }
            }
            .store(in: &subscribes)
        reloadSessions()
    }
    
    func invalidate() {
        subscribes.removeAll()
        connectionHud?.hide()
        connectionHud = nil
        sessions = []
        signedInSession = nil
    }
    
    func reloadSessions() {
        let sessions = Sign.instance.getSessions()
        reloadSessions(sessions: sessions)
    }
    
    func updateSessions(with wallet: Web3Wallet) {
        guard let signedInSession else {
            return
        }
        let logger = logger
        Task.detached { [sessions] in
            guard let addresses = try? await signedInSession.web3Store.addresses.addresses(walletID: wallet.walletID) else {
                return
            }
            for session in sessions {
                let namespaces = try await session.updatedNamespaces(addresses: addresses)
                do {
                    try await Sign.instance.update(topic: session.topic, namespaces: namespaces)
                } catch {
                    logger.error(category: "Service", message: "Update: \(error)")
                }
            }
        }
    }
    
    func connect(to uri: WalletConnectURI) {
        logger.info(category: "Service", message: "Will connect to v2 topic: \(uri.topic)")
        assert(Thread.isMainThread)
        let hud = loadHud()
        hud.show(style: .busy, text: "")
        let logger = logger
        Task {
            do {
                try await Pair.instance.pair(uri: uri)
                logger.info(category: "Service", message: "Finished pairing to: \(uri.topic)")
                try await Task.sleep(nanoseconds: 5 * NSEC_PER_SEC)
                await MainActor.run {
                    guard let hud = self.connectionHud else {
                        return
                    }
                    hud.set(style: .error, text: R.string.localizable.validation_timed_out())
                    hud.scheduleAutoHidden()
                    self.connectionHud = nil
                }
            } catch {
                logger.error(category: "Service", message: "Failed to connect to: \(uri.absoluteString), error: \(error)")
                await MainActor.run {
                    hud.set(style: .error, text: error.localizedDescription)
                    hud.scheduleAutoHidden()
                    self.connectionHud = nil
                }
            }
        }
    }
    
    func disconnectAllSessions() {
        let activeSessions = Sign.instance.getSessions()
        Task {
            for session in activeSessions {
                try? await Sign.instance.disconnect(topic: session.topic)
            }
        }
    }
    
    private static func configureSDKIfNeeded() {
        guard !isSDKConfigured else {
            return
        }
        isSDKConfigured = true
        Networking.configure(
            groupIdentifier: MixinClientConfiguration.appGroupIdentifier,
            projectId: MixinKeys.walletConnect,
            socketFactory: StarscreamFactory()
        )
        let metadata = AppMetadata(
            name: .mixin,
            description: walletDescription,
            url: URL.mixinMessenger.absoluteString,
            icons: [],
            redirect: try! .init(native: "mixin://", universal: nil)
        )
        Pair.configure(metadata: metadata)
        Sign.configure(crypto: Web3CryptoProvider())
    }
    
    private func reloadSessions(sessions: [WalletConnectSign.Session]) {
        guard let signedInSession else {
            self.sessions = []
            return
        }
        self.sessions = sessions.map(WalletConnectSession.init(session:))
        let topics = self.sessions.map(\.topic)
        let logger = logger
        Task {
            do {
                try await Relay.instance.batchSubscribe(topics: topics)
            } catch {
                logger.error(category: "Service", message: "Failed to subscribe: \(error)")
            }
        }
    }
    
    private func loadHud() -> Hud {
        let hud: Hud
        if let connectionHud {
            hud = connectionHud
        } else {
            hud = Hud()
            connectionHud = hud
        }
        return hud
    }
    
}

// MARK: - WalletConnect Request
extension WalletConnectService {
    
    private func show(proposal: WalletConnectSign.Session.Proposal) {
        connectionHud?.hide()
        connectionHud = nil
        Task { @MainActor in
            guard let session = self.signedInSession else {
                try? await Sign.instance.rejectSession(
                    proposalId: proposal.id,
                    reason: .unsupportedAccounts
                )
                return
            }
            let selectedWalletID = session.client.userDefaults.wallet[.dappConnectionWalletID]
            guard let wallet = try? await session.web3Store.wallets.selectedWallet(walletID: selectedWalletID) else {
                try? await Sign.instance.rejectSession(
                    proposalId: proposal.id,
                    reason: .unsupportedAccounts
                )
                return
            }
            let walletAddresses = (try? await session.web3Store.addresses.addresses(walletID: wallet.walletID)) ?? []
            let addresses: [Web3Chain: Web3Address] = walletAddresses
                .reduce(into: [:]) { result, address in
                    guard let chain = Web3Chain.chain(chainID: address.chainID) else {
                        return
                    }
                    let isRequired = proposal.requiredNamespaces.values.contains { namespace in
                        namespace.chains?.contains(chain.caip2) ?? false
                    }
                    let isOptional: Bool
                    if let namespaces = proposal.optionalNamespaces {
                        isOptional = namespaces.values.contains { namespace in
                            namespace.chains?.contains(chain.caip2) ?? false
                        }
                    } else {
                        isOptional = false
                    }
                    if isRequired || isOptional {
                        result[chain] = address
                    }
                }
            guard !addresses.isEmpty else {
                logger.warning(category: "Service", message: "Requires to support \(proposal.requiredNamespaces.values.compactMap(\.chains).flatMap { $0 })")
                let requiredChains = proposal.requiredNamespaces.values
                    .flatMap { namespace in
                        namespace.chains ?? []
                    }
                    .map(\.namespace)
                let requiredNamespaces: String
                if requiredChains.isEmpty {
                    requiredNamespaces = "<empty>"
                } else {
                    requiredNamespaces = requiredChains.joined(separator: ", ")
                }
                let title = "Chain not supported"
                let message = "\(proposal.proposer.name) requires to support \(requiredNamespaces)"
                Web3PopupCoordinator.enqueue(popup: .rejection(title: title, message: message))
                try? await Sign.instance.rejectSession(
                    proposalId: proposal.id,
                    reason: .unsupportedChains
                )
                return
            }
            
            let events: Set<String> = ["connect", "disconnect", "chainChanged", "accountsChanged", "message"]
            let proposalEvents = proposal.requiredNamespaces.values.map(\.events).flatMap({ $0 })
            guard events.isSuperset(of: proposalEvents) else {
                logger.warning(category: "Service", message: "Requires to support \(proposalEvents)")
                let events = proposalEvents.joined(separator: ", ")
                let title = "Chain not supported"
                let message = "\(proposal.proposer.name) requires to support \(events)"
                Web3PopupCoordinator.enqueue(popup: .rejection(title: title, message: message))
                try? await Sign.instance.rejectSession(
                    proposalId: proposal.id,
                    reason: .unsupportedEvents
                )
                return
            }
            let connectWallet = ConnectWalletViewController(
                session: session,
                wallet: wallet,
                addresses: addresses,
                proposal: proposal,
                events: Array(events)
            )
            Web3PopupCoordinator.enqueue(popup: .request(connectWallet))
        }
    }
    
    private func handle(request: WalletConnectSign.Request) {
        let topic = request.topic
        if let session = self.sessions.first(where: { $0.topic == topic }),
           let signedInSession = self.signedInSession
        {
            session.handle(request: request, in: signedInSession)
        } else {
            self.logger.warning(category: "Service", message: "Missing session for topic: \(topic)")
            Task {
                let error = JSONRPCError(code: -1, message: "Missing session")
                try await Sign.instance.respond(topic: topic, requestId: request.id, response: .error(error))
            }
            let title = R.string.localizable.request_rejected()
            let message = R.string.localizable.session_not_found()
            Web3PopupCoordinator.enqueue(popup: .rejection(title: title, message: message))
        }
    }
    
}
