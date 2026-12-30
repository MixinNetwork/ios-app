import UIKit
import MixinClient

final class SignedInSession: Sendable {
    
    struct ManagedTasks: Sendable {
        
        private weak var session: SignedInSession?
        
        fileprivate init(session: SignedInSession) {
            self.session = session
        }
        
        func submit<T: ManagedTask>(_ task: T) where T.Context == SignedInSession {
            guard let session else {
                return
            }
            session.client.managedTaskQueue.submit(task, in: session)
        }
        
        func run<T: ManagedTask>(_ task: T) async throws -> T.Output where T.Context == SignedInSession {
            guard let session else {
                throw CancellationError()
            }
            let queue = session.client.managedTaskQueue
            return try await queue.run(task, in: consume session)
        }
        
    }
    
    let client: MixinClient
    let badges: BadgeManager
    let tip: TIP
    let utxoService: UTXOService
    let backups: BackupJobQueue
    let stickers: StickerStore
    let web3Store: Web3Store
    let perpsStore: PerpsStore
    let botSigner: BotRequestSigner
    let route: RouteClient
    let earn: EarnClient
    let reward: RewardClient
    let cash: CashClient
    let messageFonts: MessageFontSet
    let audioMessagePlayer: AudioMessagePlayingManager
    let calls: CallService
    let callPresenter: CallPresenter
    let walletConnect: WalletConnectService
    
    @MainActor private(set) lazy var membershipTransactions = MembershipTransactionProcessor(session: self)
    
    @MainActor var urlRouter: URLRouter {
        URLRouter(session: self)
    }
    
    var managedTasks: ManagedTasks {
        ManagedTasks(session: self)
    }
    
    private let botHTTP: BotHTTPClient
    
    @MainActor
    init(client: MixinClient, callHost: CallHost) {
        let routeLogger = client.logs.route
        let botSigner = BotRequestSigner(client: client)
        let botHTTP = BotHTTPClient(signer: botSigner, logger: routeLogger)
        
        self.client = client
        self.badges = BadgeManager(client: client)
        self.audioMessagePlayer = AudioMessagePlayingManager(client: client)
        let calls = CallService(client: client, callHost: callHost)
        self.calls = calls
        self.callPresenter = CallPresenter(service: calls)
        self.walletConnect = WalletConnectService(logger: client.logs.web3)
        self.tip = TIP(client: client, config: .current)
        self.utxoService = UTXOService(database: client, logger: client.logs.general)
        self.backups = BackupJobQueue(client: client)
        self.stickers = StickerStore(client: client)
        self.web3Store = Web3Store(client: client)
        self.perpsStore = PerpsStore(client: client)
        self.botSigner = botSigner
        self.botHTTP = botHTTP
        self.route = RouteClient(http: botHTTP, logger: routeLogger)
        self.earn = EarnClient(http: botHTTP)
        self.reward = RewardClient(http: botHTTP)
        self.cash = CashClient(http: botHTTP)
        self.messageFonts = {
            let settings = client.userDefaults.user
            let customSize = ChatFontSize(rawValue: settings[.chatFontSizeRawValue]) ?? .regular
            return MessageFontSet(customSize: settings[.useSystemFont] ? nil : customSize)
        }()
        MarketColor.appearance = client.userDefaults.user.marketColorAppearance
        self.walletConnect.start(session: self)
    }
    
    @MainActor
    func invalidate() {
        walletConnect.invalidate()
        callPresenter.invalidate()
        let calls = self.calls
        Task {
            await calls.invalidate()
        }
        audioMessagePlayer.invalidate()
        PlaylistManager.shared.stop()
        PlaylistManager.shared.removeAllItems()
        backups.cancel()
        membershipTransactions.invalidate()
        botHTTP.invalidate()
    }
    
}
