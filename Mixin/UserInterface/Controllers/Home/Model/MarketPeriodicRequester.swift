import Foundation
import MixinClient

final class MarketPeriodicRequester {
    
    protocol Delegate: AnyObject {
        
        func marketPeriodicRequester(
            _ requester: MarketPeriodicRequester,
            decideNextRequestAfterLoadingMarketsIn category: Market.RequestCategory,
            markets: [Market]
        ) -> NextRequestDecision
        
    }
    
    enum NextRequestDecision {
        case allow
        case cancel
    }
    
    weak var delegate: Delegate?
    
    private let session: SignedInSession
    private let category: Market.RequestCategory
    private let limit: Int?
    private let modelName: String
    private let refreshInterval: TimeInterval = 30
    
    private var isRunning = false
    private var lastReloadingDate: Date = .distantPast
    
    private weak var timer: Timer?
    
    init(session: SignedInSession, category: Market.RequestCategory) {
        self.session = session
        self.category = category
        self.limit = switch category {
        case .all, .trending:
            500
        case .favorite, .featured:
            nil
        case .stocks, .topGainers, .topLosers:
            100
        }
        self.modelName = switch category {
        case .all:
            "markets"
        default:
            category.rawValue
        }
    }
    
    func start() {
        assert(Thread.isMainThread)
        guard !isRunning else {
            return
        }
        isRunning = true
        let delay = lastReloadingDate.addingTimeInterval(refreshInterval).timeIntervalSinceNow
        if delay <= 0 {
            MixinLogger.debug(category: "MarketPeriodicRequester", message: "Load \(modelName) now")
            requestData()
        } else {
            MixinLogger.debug(category: "MarketPeriodicRequester", message: "Load \(modelName) after \(delay)s")
            scheduleNextRequestIfRunning(timeInterval: delay)
        }
    }
    
    func pause() {
        assert(Thread.isMainThread)
        MixinLogger.debug(category: "MarketPeriodicRequester", message: "Pause loading \(modelName)")
        isRunning = false
        timer?.invalidate()
    }
    
    func requestOnce(completion: @escaping (Result<[Market], Error>) -> Void) {
        let source: MarketDAO.DataSource = switch category {
        case .all: .all
        case .favorite: .favorite
        case .trending: .categorized(.trending)
        case .stocks: .categorized(.stock)
        case .topGainers: .categorized(.topGainer)
        case .topLosers: .categorized(.topLoser)
        case .featured: .categorized(.featured)
        }
        let list: UserStore.MarketList
        switch source {
        case .all:
            list = .all
        case .favorite:
            list = .favorite
        case .categorized(let category):
            list = .category(category.rawValue)
        case .other:
            return
        }
        let duration: MarketChangePeriod? = switch category {
        case .topGainers, .topLosers:
            MarketChangePeriod(rawValue: session.client.userDefaults.user[.cryptoMarketChangePeriodRawValue]) ?? .twentyFourHours
        default:
            nil
        }
        Task { @MainActor [session, category, limit] in
            do {
                let markets = try await session.route.markets.markets(
                    category: category,
                    topMoversDuration: duration,
                    limit: limit,
                )
                try Task.checkCancellation()
                let records = try markets.map {
                    try UserStore.MarketRecord(record: $0, coinID: $0.coinID, assetIDs: $0.assetIDs ?? [])
                }
                try await session.client.saveMarkets(records, list: list, createdAt: Date().rfc3339String())
                NotificationCenter.default.post(
                    name: MarketDAO.didUpdateNotification,
                    object: self,
                    userInfo: [MarketDAO.UserInfoKey.dataSource: source],
                )
                completion(.success(markets))
            } catch {
                completion(.failure(error))
            }
        }
    }
    
    private func requestData() {
        timer?.invalidate()
        requestOnce { [weak self, refreshInterval, category, modelName] result in
            switch result {
            case let .success(markets):
                let decision: NextRequestDecision = if let self, let delegate = self.delegate {
                    delegate.marketPeriodicRequester(
                        self,
                        decideNextRequestAfterLoadingMarketsIn: category,
                        markets: markets
                    )
                } else {
                    .allow
                }
                DispatchQueue.main.async {
                    guard let self else {
                        MixinLogger.debug(category: "MarketPeriodicRequester", message: "Not reloading after deinit")
                        return
                    }
                    self.lastReloadingDate = Date()
                    switch decision {
                    case .allow:
                        MixinLogger.debug(category: "MarketPeriodicRequester", message: "Reload \(modelName) after \(refreshInterval)s")
                        self.scheduleNextRequestIfRunning(timeInterval: refreshInterval)
                    case .cancel:
                        MixinLogger.debug(category: "MarketPeriodicRequester", message: "Reloading cancelled")
                    }
                }
            case .failure:
                DispatchQueue.main.async {
                    self?.scheduleNextRequestIfRunning(timeInterval: 3)
                }
            }
        }
    }
    
    private func scheduleNextRequestIfRunning(timeInterval: TimeInterval) {
        guard isRunning else {
            return
        }
        timer = Timer.scheduledTimer(withTimeInterval: timeInterval, repeats: false) { [weak self] _ in
            self?.requestData()
        }
    }
    
}
