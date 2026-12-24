import Foundation

final class PerpetualCandleLoader {
    
    protocol Delegate: AnyObject {
        
        func perpetualCandleLoader(
            _ loader: PerpetualCandleLoader,
            didLoadCandles candles: [PerpetualCandleViewModel]?, // nil value for bad remote data
            forTimeFrame timeFrame: PerpetualTimeFrame
        )
        
    }
    
    let session: SignedInSession
    
    weak var delegate: Delegate?
    
    private let marketID: String
    private let timeInterval: TimeInterval
    
    private weak var timer: Timer?
    
    init(session: SignedInSession, marketID: String, timeInterval: TimeInterval) {
        self.session = session
        self.marketID = marketID
        self.timeInterval = timeInterval
    }
    
    deinit {
        timer?.invalidate()
    }
    
    func start(timeFrame: PerpetualTimeFrame) {
        assert(Thread.isMainThread)
        timer?.invalidate()
        let timer: Timer = .scheduledTimer(
            withTimeInterval: timeInterval,
            repeats: true
        ) { [marketID, session, weak self] timer in
            Task { @MainActor [weak self] in
                do {
                    let candle = try await session.route.perps.candles(marketID: marketID, timeFrame: timeFrame)
                    guard let self, timer.isValid else {
                        return
                    }
                    let candles = PerpetualCandleViewModel.viewModels(timeFrame: timeFrame, candle: candle)
                    self.delegate?.perpetualCandleLoader(self, didLoadCandles: candles, forTimeFrame: timeFrame)
                } catch {
                    session.client.logs.reportWalletError(error, category: "PerpetualCandleLoader")
                }
            }
        }
        self.timer = timer
        timer.fire()
    }
    
    func stop() {
        assert(Thread.isMainThread)
        timer?.invalidate()
        timer = nil
    }
    
}
