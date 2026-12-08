import UIKit
import Testing
@testable import Mixin

@MainActor
struct PerpetualCandleZoomRollingTests {

    @Test func zoomInPreservesHistoricalAnchorAndDuration() throws {
        let coarse = candles(.fiveMinutes, count: 150)
        let fine = candles(.oneMinute, count: 750)
        let state = CandleChartViewportState(candles: [], visibleCount: 30, followLatest: true)
        state.updateCandles(coarse, timeFrame: .fiveMinutes, isRegularWidth: false)
        state.updateLayout(plotWidth: 300, isRegularWidth: false)
        state.scrollByPx(400)
        let x: CGFloat = 100
        var requested: [Int] = []
        var anchor: Int64?
        let step: (Int) -> Bool = { delta in
            requested.append(delta)
            anchor = state.indexAt(x: x).map { coarse[$0].timestamp }
            state.updateCandles(fine, timeFrame: .oneMinute, isRegularWidth: false)
            return true
        }
        #expect(state.zoomWithTimeFrame(factor: 2, anchorX: x, panX: 0, timestamp: 1, onTimeFrameStep: step) == 0)
        #expect(state.zoomWithTimeFrame(factor: 15 / 14, anchorX: x, panX: 0, timestamp: 2, onTimeFrameStep: step) == -1)
        #expect(requested == [-1])
        #expect(state.visibleCount == 70)
        #expect(!state.followLatest)
        let index = try #require(state.indexAt(x: x))
        #expect(fine[index].timestamp == anchor)
        #expect(abs(state.centerX(forIndex: index) - x) < 0.001)
    }

    @Test func zoomOutWaitsForCacheAndCooldown() {
        let fine = candles(.oneMinute, count: 200)
        let state = CandleChartViewportState(candles: [], visibleCount: 44, followLatest: true)
        state.updateCandles(fine, timeFrame: .oneMinute, isRegularWidth: false)
        var requests = 0
        var cached = false
        let step: (Int) -> Bool = { delta in
            #expect(delta == 1)
            requests += 1
            return cached
        }
        #expect(state.zoomWithTimeFrame(factor: 0.5, anchorX: 0, panX: 0, timestamp: 0, onTimeFrameStep: step) == 0)
        #expect(requests == 0)
        #expect(state.zoomWithTimeFrame(factor: 88 / 90, anchorX: 0, panX: 0, timestamp: 0, onTimeFrameStep: step) == 0)
        #expect(requests == 1)
        cached = true
        #expect(state.zoomWithTimeFrame(factor: 0.99, anchorX: 0, panX: 0, timestamp: 0, onTimeFrameStep: step) == 1)
        state.updateCandles(candles(.fiveMinutes, count: 200), timeFrame: .fiveMinutes, isRegularWidth: false)
        #expect(state.visibleCount > 18 && state.visibleCount < 19)
        #expect(state.followLatest && state.end == state.maxEnd)
        #expect(state.zoomWithTimeFrame(factor: 0.1, anchorX: 0, panX: 0, timestamp: 0.279, onTimeFrameStep: step) == 0)
        #expect(state.zoomWithTimeFrame(factor: 0.99, anchorX: 0, panX: 0, timestamp: 0.28, onTimeFrameStep: step) == 1)
        #expect(requests == 3)
    }

    @Test func hysteresisLimitsMappedCounts() {
        let series = candles(.oneMinute, count: 200)
        // Isolate the two guards from the period ratios used by the adjacent-frame picker.
        let cases: [(CGFloat, CGFloat, PerpetualTimeFrame, PerpetualTimeFrame, Int, CGFloat)] = [
            (28, 2, .oneMinute, .fiveMinutes, -1, 18),
            (45, 0.5, .fiveMinutes, .oneMinute, 1, 80),
        ]
        for (count, factor, source, target, delta, expected) in cases {
            let state = CandleChartViewportState(candles: [], visibleCount: count, followLatest: true)
            state.updateCandles(series, timeFrame: source, isRegularWidth: false)
            let result = state.zoomWithTimeFrame(factor: factor, anchorX: 0, panX: 0, timestamp: 1) { _ in true }
            #expect(result == delta)
            state.updateCandles(series, timeFrame: target, isRegularWidth: false)
            #expect(state.visibleCount == expected)
        }
    }

    @Test func loadingRetainsCandlesWhenPriceCellIsRebound() throws {
        let state = CandleChartViewportState(candles: [], visibleCount: 30, followLatest: true)
        let nib = UINib(nibName: "PerpetualMarketPriceCell", bundle: Bundle(for: PerpetualMarketPriceCell.self))
        func cell() throws -> PerpetualMarketPriceCell {
            try #require(nib.instantiate(withOwner: nil).first as? PerpetualMarketPriceCell)
        }
        let first = try cell()
        func load(_ cell: PerpetualMarketPriceCell, _ chart: PerpetualMarketPriceCell.Chart, _ frame: PerpetualTimeFrame) {
            cell.load(
                chart: chart,
                marketID: "test",
                timeFrame: frame,
                viewportState: state,
                priceScale: 2,
                lastPrice: 1,
            )
        }
        load(first, .loading, .oneMinute)
        #expect(first.loadingIndicatorView.isAnimating)
        let series = candles(.oneMinute, count: 30)
        load(first, .candles(series), .oneMinute)
        for cell in [first, try cell()] {
            load(cell, .loading, .fiveMinutes)
            #expect(cell.chartView.viewportState === state)
            #expect(cell.chartView.timeFrame == .oneMinute)
            #expect(state.candles == series)
            #expect(!cell.loadingIndicatorView.isAnimating)
            #expect(cell.timeFrameStackView.alpha == 1)
        }
        first.loadPrice(title: "Price", content: "$1.00", animated: false)
        #expect(first.priceLabel.accessibilityLabel == "$1.00")
        first.prepareForReuse()
        #expect(first.priceLabel.accessibilityLabel == "")
    }
    
    @Test func latestPriceRetargetsAndStepsCrossFade() throws {
        let price = LatestPriceAnimator()
        price.animateTo(100)
        price.animateTo(120)
        price.advance(elapsed: LatestPriceAnimator.animationDuration / 2)
        let mid = try #require(price.value)
        #expect(mid > 100 && mid < 120)
        price.animateTo(110)
        #expect(price.value == mid)
        price.advance(elapsed: LatestPriceAnimator.animationDuration)
        #expect(price.value == 110)
        price.snapTo(nil)
        #expect(price.value == nil)
        
        let axis = PriceAxisStepAnimator()
        axis.animateTo(2)
        axis.animateTo(5)
        #expect(axis.currentStep == 5 && axis.previousStep == 2)
        axis.advance(elapsed: PriceAxisStepAnimator.animationDuration / 2)
        #expect(axis.transitionProgress > 0 && axis.transitionProgress < 1)
        axis.advance(elapsed: PriceAxisStepAnimator.animationDuration / 2)
        #expect(axis.previousStep == nil && axis.transitionProgress == 1)
    }
    
    @Test func interpolatesBetweenCandleCenters() {
        let series = candles(.oneMinute, count: 3)
        #expect(CandleChartViewportState.positionForTimestamp(in: series, targetMillis: series[0].timestamp - 1) == 0.5)
        #expect(CandleChartViewportState.positionForTimestamp(in: series, targetMillis: series[0].timestamp + 15_000) == 0.75)
        #expect(CandleChartViewportState.positionForTimestamp(in: series, targetMillis: series[2].timestamp + 1) == 2.5)
    }

    @Test func parsesFormattedNumbersAndFindsChangedSuffix() {
        #expect(RollingNumberLabel.parseRollingNumber("$1,234.50") == Decimal(string: "1234.50"))
        #expect(RollingNumberLabel.parseRollingNumber("-0.06%") == Decimal(string: "-0.06"))
        #expect(RollingNumberLabel.parseRollingNumber("+12%") == 12)
        #expect(RollingNumberLabel.parseRollingNumber("$-.") == nil)
        #expect(RollingNumberLabel.findChangedSuffixStart(previous: "1.20", current: "1.23") == 3)
        #expect(RollingNumberLabel.findChangedSuffixStart(previous: "9.99", current: "10.00") == 3)
        #expect(RollingNumberLabel.findChangedSuffixStart(previous: "99", current: "100") == 0)
        #expect(RollingNumberLabel.findChangedSuffixStart(previous: "", current: "100") == 3)
        #expect(RollingNumberLabel.findChangedSuffixStart(previous: "100", current: "100") == 3)
    }

    @Test func generatesBoundedNiceTicks() {
        for (span, step) in [(5.0, 1.0), (9, 2), (14, 2.5), (28, 5), (29, 10), (0.1, 0.025)] {
            #expect(CandlePriceFormatter.nicePriceStep(span: span, targetLines: 4) == step)
        }
        #expect(CandlePriceFormatter.nicePriceStep(span: .nan, targetLines: 4) == 1)
        #expect(CandlePriceFormatter.nicePriceTicks(minPrice: -4, maxPrice: 5, step: 2.5) == [-2.5, 0, 2.5, 5])
        #expect(CandlePriceFormatter.nicePriceTicks(minPrice: 0, maxPrice: 21, step: 1).isEmpty)
        #expect(CandlePriceFormatter.nicePriceTicks(minPrice: 0, maxPrice: .infinity, step: 1).isEmpty)
        #expect(CandlePriceFormatter.isMultipleOfStep(0.3, step: 0.1))
    }

    @Test func selectionTracksFingerY() throws {
        let series = candles(.oneMinute, count: 100)
        let state = CandleChartViewportState(candles: [], visibleCount: 30, followLatest: true)
        state.updateCandles(series, timeFrame: .oneMinute, isRegularWidth: false)
        state.updateLayout(plotWidth: 300, isRegularWidth: false)
        #expect(state.select(at: CGPoint(x: 100, y: 40)))
        let index = try #require(state.selectedIndex)
        #expect(state.selectedY == 40)
        #expect(!state.select(at: CGPoint(x: 100, y: 80)))
        #expect(state.selectedIndex == index)
        #expect(state.selectedY == 80)
        state.updateCandles(series, timeFrame: .oneMinute, isRegularWidth: false)
        #expect(state.selectedIndex == index)
        #expect(state.selectedY == 80)
        state.clearSelection()
        #expect(state.selectedIndex == nil && state.selectedY == nil)
    }
    
    @Test func selectedYResetsWhenSelectionIsLost() throws {
        let series = candles(.oneMinute, count: 100)
        let state = CandleChartViewportState(candles: [], visibleCount: 30, followLatest: true)
        state.updateCandles(series, timeFrame: .oneMinute, isRegularWidth: false)
        state.updateLayout(plotWidth: 300, isRegularWidth: false)
        
        state.select(at: CGPoint(x: 100, y: 40))
        let selectedTimestamp = series[try #require(state.selectedIndex)].timestamp
        state.updateCandles(
            series.filter { $0.timestamp != selectedTimestamp },
            timeFrame: .oneMinute,
            isRegularWidth: false,
        )
        #expect(state.selectedIndex == nil && state.selectedY == nil)
        
        state.updateCandles(series, timeFrame: .oneMinute, isRegularWidth: false)
        state.select(at: CGPoint(x: 100, y: 40))
        #expect(state.selectedY == 40)
        state.updateCandles(candles(.fiveMinutes, count: 100), timeFrame: .fiveMinutes, isRegularWidth: false)
        #expect(state.selectedIndex == nil && state.selectedY == nil)
        
        state.select(at: CGPoint(x: 100, y: 40))
        #expect(state.selectedY == 40)
        state.updateCandles([], timeFrame: .fiveMinutes, isRegularWidth: false)
        #expect(state.selectedIndex == nil && state.selectedY == nil)
    }
    
    @Test func mapsYToPriceWithinRange() {
        let range = PriceRange(min: 100, max: 200)
        func price(_ y: CGFloat) -> Double {
            CandlestickChartView.price(atY: y, range: range, plotTop: 10, plotBottom: 110)
        }
        #expect(price(10) == 200)
        #expect(price(110) == 100)
        #expect(price(60) == 150)
        #expect(price(-50) == 200)
        #expect(price(500) == 100)
    }
    
    @Test func crosshairFollowsClampedFingerY() throws {
        let view = chartView()
        let state = view.viewportState
        state.select(at: CGPoint(x: 100, y: 50))
        var metrics = try #require(view.computeRenderMetrics())
        #expect(metrics.crosshairY == 50)
        let tagRect = try #require(metrics.crosshairTagRect)
        #expect(view.bounds.contains(tagRect))
        #expect(abs(tagRect.midY - 50) < 0.001)
        
        state.select(at: CGPoint(x: 100, y: -100))
        metrics = try #require(view.computeRenderMetrics())
        #expect(metrics.crosshairY == metrics.plotTop)
        #expect(view.bounds.contains(try #require(metrics.crosshairTagRect)))
        
        state.select(at: CGPoint(x: 100, y: 1000))
        metrics = try #require(view.computeRenderMetrics())
        #expect(metrics.crosshairY == metrics.plotBottom)
        #expect(view.bounds.contains(try #require(metrics.crosshairTagRect)))
    }
    
    @Test func crosshairFallsBackToClosePrice() throws {
        let view = chartView()
        view.viewportState.select(at: CGPoint(x: 100, y: 50))
        view.viewportState.selectedY = nil
        let metrics = try #require(view.computeRenderMetrics())
        // Close sits at the midpoint of the symmetric padded high/low range
        let crosshairY = try #require(metrics.crosshairY)
        #expect(abs(crosshairY - (metrics.plotTop + metrics.plotBottom) / 2) < 0.001)
        #expect(view.bounds.contains(try #require(metrics.crosshairTagRect)))
    }
    
    private func chartView() -> CandlestickChartView {
        let view = CandlestickChartView(frame: CGRect(x: 0, y: 0, width: 375, height: 300))
        let series = (0..<60).map { index in
            PerpetualCandleViewModel(
                timestamp: 1_800_000_000_000 + Int64(index) * PerpetualTimeFrame.oneMinute.milliseconds,
                time: "",
                open: 95,
                high: 110,
                low: 90,
                close: 100,
            )
        }
        view.configure(
            candles: series,
            timeFrame: .oneMinute,
            latestPrice: nil,
            priceFormatMode: .decimal(priceScale: 2),
            viewportState: nil,
            animated: false,
        )
        return view
    }
    
    private func candles(_ frame: PerpetualTimeFrame, count: Int) -> [PerpetualCandleViewModel] {
        (0..<count).map { index in
            PerpetualCandleViewModel(
                timestamp: 1_800_000_000_000 + Int64(index) * frame.milliseconds,
                time: "",
                open: 1,
                high: 1,
                low: 1,
                close: 1,
            )
        }
    }

}
