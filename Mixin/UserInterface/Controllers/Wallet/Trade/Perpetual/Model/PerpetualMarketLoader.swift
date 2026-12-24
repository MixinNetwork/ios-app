import Foundation
import MixinFoundation

final class PerpetualMarketLoader {
    
    protocol Delegate: AnyObject {
        
        func perpetualMarketLoader(
            _ loader: PerpetualMarketLoader,
            decideNextRequestAfterLoadingMultipleMarketsIn category: PerpetualMarket.RequestCategory,
            markets: [PerpetualMarket]
        ) -> NextRequestDecision
        
    }
    
    enum NextRequestDecision {
        case allow
        case cancel
    }
    
    enum Request {
        case single(marketID: String)
        case multiple(PerpetualMarket.RequestCategory)
    }
    
    let session: SignedInSession
    
    weak var delegate: Delegate?
    
    private let request: Request
    private let timeInterval: TimeInterval
    
    private weak var timer: Timer?
    
    init(session: SignedInSession, request: Request, timeInterval: TimeInterval) {
        self.session = session
        self.request = request
        self.timeInterval = timeInterval
    }
    
    deinit {
        timer?.invalidate()
    }
    
    func start() {
        guard timer == nil else {
            return
        }
        let timer = Timer.scheduledTimer(
            withTimeInterval: timeInterval,
            repeats: true,
        ) { [weak self, request, session] timer in
            Task { @MainActor [weak self] in
                do {
                    guard timer.isValid else {
                        return
                    }
                    switch request {
                    case .single(let marketID):
                        let market = try await session.route.perps.market(marketID: marketID)
                        guard timer.isValid else {
                            return
                        }
                        try await session.perpsStore.markets.save(market: market)
                        let volume = Decimal(string: market.volume, locale: .enUSPOSIX) ?? 0
                        if volume.isZero {
                            timer.invalidate()
                        }
                    case .multiple(let category):
                        let markets = try await session.route.perps.markets(category: category)
                        guard timer.isValid else {
                            return
                        }
                        try await session.perpsStore.markets.save(markets: markets, dataSource: category)
                        if let self, timer.isValid, let delegate = self.delegate {
                            let decision = delegate.perpetualMarketLoader(
                                self,
                                decideNextRequestAfterLoadingMultipleMarketsIn: category,
                                markets: markets,
                            )
                            if decision == .cancel {
                                timer.invalidate()
                            }
                        }
                    }
                } catch {
                    session.client.logs.reportWalletError(error, category: "PerpetualMarketLoader")
                }
            }
        }
        self.timer = timer
        timer.fire()
    }
    
    func stop() {
        timer?.invalidate()
        timer = nil
    }
    
}
