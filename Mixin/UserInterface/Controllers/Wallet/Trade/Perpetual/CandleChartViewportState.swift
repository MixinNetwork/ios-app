import UIKit

final class CandleChartViewportState {
    
    static let defaultVisibleCandles: CGFloat = 30
    static let minVisibleCandles: CGFloat = 10
    static let maxVisibleCandles: CGFloat = 200
    static let rightPaddingCandles: CGFloat = 0.3
    static let largeScreenCandleSpacing: CGFloat = 10
    
    static let zoomInSwitchThreshold: CGFloat = 14
    static let zoomOutSwitchThreshold: CGFloat = 90
    static let timeFrameSwitchCooldown: TimeInterval = 0.28
    
    private struct PendingTimeFrameAnchor {
        let anchorTimestampMillis: Int64
        let rightOffsetFraction: CGFloat
        let visibleDurationMillis: Int64
        let followLatest: Bool
        let delta: Int
    }
    
    private(set) var timeFrame: PerpetualTimeFrame?
    private(set) var lastZoomAnchorX: CGFloat?
    private(set) var candles: [PerpetualCandleViewModel]
    private(set) var visibleCount: CGFloat
    private(set) var end: CGFloat
    private(set) var followLatest: Bool
    private(set) var plotWidth: CGFloat = 1
    private(set) var maxAxisWidth: CGFloat = 0
    
    var isScrolling: Bool = false
    var selectedIndex: Int?
    var selectedY: CGFloat?
    var liveWicks: [PerpetualTimeFrame: PerpetualCandleViewModel.LiveWick] = [:]
    
    private var pendingAnchor: PendingTimeFrameAnchor?
    private var lastTimeFrameSwitchTimestamp: TimeInterval = -.greatestFiniteMagnitude
    private var hasInitializedLargeScreenCount = false
    
    var maxVisibleCount: CGFloat {
        max(Self.minVisibleCandles, min(Self.maxVisibleCandles, CGFloat(candles.count)))
    }
    
    var maxEnd: CGFloat {
        candles.isEmpty ? 0 : CGFloat(candles.count) + Self.rightPaddingCandles
    }
    
    var minEnd: CGFloat {
        min(visibleCount, maxEnd)
    }
    
    var step: CGFloat {
        plotWidth / max(visibleCount, Self.minVisibleCandles)
    }
    
    var visibleIndices: ClosedRange<Int>? {
        guard !candles.isEmpty else {
            return nil
        }
        let first = max(0, Int(floor(end - visibleCount)))
        let last = min(candles.count - 1, Int(ceil(end)) - 1)
        guard first <= last else {
            return nil
        }
        return first...last
    }
    
    init(
        candles: [PerpetualCandleViewModel],
        visibleCount: CGFloat,
        followLatest: Bool
    ) {
        self.candles = candles
        self.visibleCount = max(Self.minVisibleCandles, min(Self.maxVisibleCandles, visibleCount))
        self.followLatest = followLatest
        self.end = candles.isEmpty ? 0 : CGFloat(candles.count) + Self.rightPaddingCandles
    }
    
    static func initialLargeScreenVisibleCount(plotWidth: CGFloat, candleCount: Int) -> CGFloat {
        let maxVisible = max(minVisibleCandles, min(maxVisibleCandles, CGFloat(candleCount)))
        let target = max(defaultVisibleCandles, plotWidth / largeScreenCandleSpacing)
        return max(minVisibleCandles, min(maxVisible, target))
    }
    
    func updateLayout(plotWidth: CGFloat, isRegularWidth: Bool) {
        self.plotWidth = max(1, plotWidth)
        applyInitialLargeScreenCountIfNeeded(isRegularWidth: isRegularWidth)
    }
    
    func xOf(_ position: CGFloat) -> CGFloat {
        plotWidth - (end - position) * step
    }
    
    func centerX(forIndex index: Int) -> CGFloat {
        xOf(CGFloat(index) + 0.5)
    }
    
    func indexAt(x: CGFloat) -> Int? {
        guard !candles.isEmpty, plotWidth > 0, step > 0 else {
            return nil
        }
        let raw = Int(floor(end - (plotWidth - x) / step))
        return max(0, min(candles.count - 1, raw))
    }
    
    @discardableResult
    func scrollByPx(_ deltaX: CGFloat) -> Bool {
        guard !candles.isEmpty, step > 0, deltaX != 0, deltaX.isFinite else {
            return false
        }
        let previousEnd = end
        let unclamped = end - deltaX / step
        let clamped = max(minEnd, min(maxEnd, unclamped))
        end = clamped
        followLatest = (end >= maxEnd - 0.5)
        let hitBoundary = unclamped < minEnd || unclamped > maxEnd || abs(clamped - previousEnd) <= 1e-9
        return !hitBoundary
    }
    
    func zoom(factor: CGFloat, anchorX: CGFloat, panX: CGFloat) {
        guard !candles.isEmpty,
              factor > 0,
              factor.isFinite,
              anchorX.isFinite,
              panX.isFinite,
              plotWidth > 0
        else {
            return
        }
        hasInitializedLargeScreenCount = true
        let oldStep = step
        let distanceFromRight = plotWidth - anchorX
        let anchorPosition = end - distanceFromRight / oldStep
        visibleCount = max(Self.minVisibleCandles, min(maxVisibleCount, visibleCount / factor))
        let targetEnd = if followLatest {
            maxEnd - panX / step
        } else {
            anchorPosition + (distanceFromRight - panX) / step
        }
        end = max(minEnd, min(maxEnd, targetEnd))
        if panX != 0 {
            followLatest = end >= maxEnd - 0.5
        }
    }
    
    static func positionForTimestamp(in candles: [PerpetualCandleViewModel], targetMillis: Int64) -> CGFloat {
        guard candles.count > 1, targetMillis > candles[0].timestamp else { return 0.5 }
        var low = 0
        var high = candles.count - 1
        guard targetMillis < candles[high].timestamp else { return CGFloat(high) + 0.5 }
        while high - low > 1 {
            let mid = low + (high - low) / 2
            if candles[mid].timestamp <= targetMillis {
                low = mid
            } else {
                high = mid
            }
        }
        let interval = CGFloat(candles[high].timestamp - candles[low].timestamp)
        let fraction = CGFloat(targetMillis - candles[low].timestamp) / interval
        return CGFloat(low) + fraction + 0.5
    }
    
    func zoomWithTimeFrame(
        factor: CGFloat,
        anchorX: CGFloat,
        panX: CGFloat,
        timestamp: TimeInterval,
        onTimeFrameStep: ((Int) -> Bool)?,
    ) -> Int {
        zoom(factor: factor, anchorX: anchorX, panX: panX)
        guard factor.isFinite, factor > 0, anchorX.isFinite, panX.isFinite,
              let onTimeFrameStep, let timeFrame, let index = indexAt(x: anchorX),
              timestamp - lastTimeFrameSwitchTimestamp >= Self.timeFrameSwitchCooldown
        else { return 0 }
        let delta: Int
        if factor > 1 && visibleCount <= Self.zoomInSwitchThreshold {
            delta = -1
        } else if factor < 1 && visibleCount >= min(Self.zoomOutSwitchThreshold, maxVisibleCount) {
            delta = 1
        } else {
            return 0
        }
        pendingAnchor = PendingTimeFrameAnchor(
            anchorTimestampMillis: candles[index].timestamp,
            rightOffsetFraction: max(0, min(1, (plotWidth - anchorX) / plotWidth)),
            visibleDurationMillis: Int64(visibleCount * CGFloat(timeFrame.milliseconds)),
            followLatest: followLatest,
            delta: delta,
        )
        // The delegate can configure the new chart synchronously before it returns.
        let previousAnchorX = lastZoomAnchorX
        lastZoomAnchorX = anchorX
        guard onTimeFrameStep(delta) else {
            pendingAnchor = nil
            lastZoomAnchorX = previousAnchorX
            return 0
        }
        lastTimeFrameSwitchTimestamp = timestamp
        return delta
    }
    
    func canSwitchTimeFrame(to candles: [PerpetualCandleViewModel], timeFrame: PerpetualTimeFrame) -> Bool {
        guard let first = candles.first, let last = candles.last else {
            return false
        }
        guard let anchor = pendingAnchor, !anchor.followLatest else {
            return true
        }
        return anchor.anchorTimestampMillis >= first.timestamp
            && anchor.anchorTimestampMillis <= last.timestamp + timeFrame.milliseconds
    }
    
    func updateCandles(
        _ newCandles: [PerpetualCandleViewModel],
        timeFrame: PerpetualTimeFrame,
        isRegularWidth: Bool,
    ) {
        let isTimeFrameChanged = self.timeFrame != nil && self.timeFrame != timeFrame
        self.timeFrame = timeFrame
        let oldCandles = candles
        let selectedTimestamp: Int64? = if let selectedIndex, selectedIndex >= 0, selectedIndex < oldCandles.count {
            oldCandles[selectedIndex].timestamp
        } else {
            nil
        }
        
        candles = newCandles
        
        if isTimeFrameChanged, !newCandles.isEmpty {
            selectedIndex = nil
            selectedY = nil
            if let anchor = pendingAnchor {
                var count = CGFloat(anchor.visibleDurationMillis) / CGFloat(timeFrame.milliseconds)
                if anchor.delta < 0 && maxVisibleCount > Self.zoomInSwitchThreshold + 4 {
                    count = max(count, Self.zoomInSwitchThreshold + 4)
                } else if anchor.delta > 0 {
                    count = min(count, Self.zoomOutSwitchThreshold - 10)
                }
                visibleCount = max(Self.minVisibleCandles, min(maxVisibleCount, count))
                followLatest = anchor.followLatest
                let position = Self.positionForTimestamp(in: candles, targetMillis: anchor.anchorTimestampMillis)
                let anchoredEnd = position + anchor.rightOffsetFraction * visibleCount
                end = followLatest ? maxEnd : max(minEnd, min(maxEnd, anchoredEnd))
            } else {
                visibleCount = max(Self.minVisibleCandles, min(maxVisibleCount, visibleCount))
                scrollToLatest()
            }
            pendingAnchor = nil
            return
        }
        if let selectedTimestamp {
            selectedIndex = newCandles.firstIndex(where: { $0.timestamp == selectedTimestamp })
        } else {
            selectedIndex = nil
        }
        if selectedIndex == nil {
            selectedY = nil
        }
        
        guard !newCandles.isEmpty else {
            end = 0
            followLatest = true
            selectedIndex = nil
            selectedY = nil
            maxAxisWidth = 0
            return
        }
        
        applyInitialLargeScreenCountIfNeeded(isRegularWidth: isRegularWidth)
        
        if followLatest || oldCandles.isEmpty {
            end = maxEnd
        } else {
            let oldLastIndex = oldCandles.count - 1
            let oldLastTimestamp = oldCandles[oldLastIndex].timestamp
            if let newIndex = newCandles.firstIndex(where: { $0.timestamp == oldLastTimestamp }) {
                let shift = CGFloat(newIndex - oldLastIndex)
                end = max(minEnd, min(maxEnd, end + shift))
            } else {
                end = max(minEnd, min(maxEnd, end))
            }
        }
    }
    
    @discardableResult
    func select(at point: CGPoint) -> Bool {
        let newIndex = indexAt(x: point.x)
        let changed = newIndex != selectedIndex
        selectedIndex = newIndex
        selectedY = (newIndex != nil && point.y.isFinite) ? point.y : nil
        return changed
    }
    
    func clearSelection() {
        selectedIndex = nil
        selectedY = nil
    }
    
    func scrollToLatest() {
        followLatest = true
        end = maxEnd
    }
    
    @discardableResult
    func updateAxisWidth(measuredWidth: CGFloat) -> CGFloat {
        maxAxisWidth = max(maxAxisWidth, measuredWidth)
        return maxAxisWidth
    }
    
    func resetAxisWidth() {
        maxAxisWidth = 0
    }
    
    private func applyInitialLargeScreenCountIfNeeded(isRegularWidth: Bool) {
        guard isRegularWidth,
              !hasInitializedLargeScreenCount,
              plotWidth > 1,
              !candles.isEmpty
        else {
            return
        }
        visibleCount = Self.initialLargeScreenVisibleCount(plotWidth: plotWidth, candleCount: candles.count)
        hasInitializedLargeScreenCount = true
        if followLatest {
            end = maxEnd
        } else {
            end = max(minEnd, min(maxEnd, end))
        }
    }
    
}
