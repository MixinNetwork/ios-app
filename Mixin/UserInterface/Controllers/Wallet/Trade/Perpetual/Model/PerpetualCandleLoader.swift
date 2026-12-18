import Foundation
import MixinServices

final class PerpetualCandleLoader {
    
    protocol Delegate: AnyObject {
        
        func perpetualCandleLoader(
            _ loader: PerpetualCandleLoader,
            didLoadCandles candles: [PerpetualCandleViewModel]?, // nil value for bad remote data
            forTimeFrame timeFrame: PerpetualTimeFrame
        )
        
        func perpetualCandleLoader(
            _ loader: PerpetualCandleLoader,
            didPrefetchCandles candles: [PerpetualCandleViewModel],
            forTimeFrame timeFrame: PerpetualTimeFrame,
        )
        
    }
    
    weak var delegate: Delegate?
    
    private let marketID: String
    private let timeInterval: TimeInterval
    
    private weak var timer: Timer?
    
    private var activeTimeFrame: PerpetualTimeFrame?
    private var inFlight: Set<PerpetualTimeFrame> = []
    private var generation = 0
    
    init(marketID: String, timeInterval: TimeInterval) {
        self.marketID = marketID
        self.timeInterval = timeInterval
    }
    
    deinit {
        timer?.invalidate()
    }
    
    func start(timeFrame: PerpetualTimeFrame) {
        assert(Thread.isMainThread)
        guard activeTimeFrame != timeFrame else { return }
        timer?.invalidate()
        activeTimeFrame = timeFrame
        let timer = Timer.scheduledTimer(withTimeInterval: timeInterval, repeats: true) { [weak self] _ in
            self?.fetch(timeFrame)
        }
        self.timer = timer
        timer.fire()
    }
    
    func prefetchAdjacentTimeFrames(
        around timeFrame: PerpetualTimeFrame,
        cachedTimeFrames: Set<PerpetualTimeFrame>,
    ) {
        let frames = PerpetualTimeFrame.allCases
        guard activeTimeFrame != nil, let index = frames.firstIndex(of: timeFrame) else { return }
        for neighbor in [index - 1, index + 1] where frames.indices.contains(neighbor) {
            let frame = frames[neighbor]
            if !cachedTimeFrames.contains(frame) { fetch(frame) }
        }
    }
    
    func stop() {
        assert(Thread.isMainThread)
        timer?.invalidate()
        timer = nil
        generation += 1
        activeTimeFrame = nil
        inFlight.removeAll()
    }
    
    private func fetch(_ timeFrame: PerpetualTimeFrame) {
        guard inFlight.insert(timeFrame).inserted else { return }
        RouteAPI.perpsMarketCandles(
            marketID: marketID,
            timeFrame: timeFrame,
            queue: .global(),
        ) { [weak self, generation] result in
            let candles = result.map { candle in
                PerpetualCandleViewModel.viewModels(timeFrame: timeFrame, candle: candle)
            }
            DispatchQueue.main.async {
                guard let self, self.generation == generation else { return }
                self.inFlight.remove(timeFrame)
                guard case let .success(loaded) = candles else { return }
                if self.activeTimeFrame == timeFrame {
                    self.delegate?.perpetualCandleLoader(self, didLoadCandles: loaded, forTimeFrame: timeFrame)
                } else if let loaded, !loaded.isEmpty {
                    self.delegate?.perpetualCandleLoader(self, didPrefetchCandles: loaded, forTimeFrame: timeFrame)
                }
            }
        }
    }
    
}
