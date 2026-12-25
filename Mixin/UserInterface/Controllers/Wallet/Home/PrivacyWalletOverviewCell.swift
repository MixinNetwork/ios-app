import UIKit
import MixinServices

final class PrivacyWalletOverviewCell: UICollectionViewCell {
    
    struct BalanceChartState: Equatable {
        
        var canExpand: Bool
        var isExpanded: Bool
        var selectedRange: BalanceHistoryRange
        var chartMode: BalanceChartMode
        var isChartLoading: Bool
        var todayChange: WalletBalanceChange?
        var sparklineValues: [Double]
        var detailData: WalletBalanceDetailData?
        var showsCategoryBreakdown: Bool
        
        var hasRenderableChart: Bool {
            let valuePoints = detailData?.valuePoints ?? []
            let pnlPoints = detailData?.pnlPoints ?? []
            let hasPositiveValue = valuePoints.count >= 2 && valuePoints.contains(where: { $0.valueUSD > 0 })
            switch chartMode {
            case .value:
                return hasPositiveValue
            case .pnl:
                return !pnlPoints.isEmpty && (hasPositiveValue || pnlPoints.contains(where: { $0.intervalPnLUSD != 0 || $0.cumulativePnLUSD != 0 }))
            }
        }
        
        init(
            canExpand: Bool,
            isExpanded: Bool,
            selectedRange: BalanceHistoryRange,
            chartMode: BalanceChartMode,
            isChartLoading: Bool,
            todayChange: WalletBalanceChange?,
            sparklineValues: [Double],
            detailData: WalletBalanceDetailData?,
            showsCategoryBreakdown: Bool,
        ) {
            self.canExpand = canExpand
            self.isExpanded = isExpanded
            self.selectedRange = selectedRange
            self.chartMode = chartMode
            self.isChartLoading = isChartLoading
            self.todayChange = todayChange
            self.sparklineValues = sparklineValues
            self.detailData = detailData
            self.showsCategoryBreakdown = showsCategoryBreakdown
        }
        
    }
    
    protocol Delegate: AnyObject {
        func privacyWalletOverviewCellDidToggleExpanded(_ cell: PrivacyWalletOverviewCell)
        func privacyWalletOverviewCell(_ cell: PrivacyWalletOverviewCell, didSelectRange range: BalanceHistoryRange)
        func privacyWalletOverviewCell(_ cell: PrivacyWalletOverviewCell, didSelectChartMode mode: BalanceChartMode)
        func privacyWalletOverviewCell(_ cell: PrivacyWalletOverviewCell, didChangeScrubbing isScrubbing: Bool)
        func privacyWalletOverviewCellDidTapTodayInfo(_ cell: PrivacyWalletOverviewCell)
        func privacyWalletOverviewCell(_ cell: PrivacyWalletOverviewCell, didSelectTokenAction action: TokenAction)
        func privacyWalletOverviewCellDidSelectPendingDeposits(_ cell: PrivacyWalletOverviewCell)
    }
    
    static let reuseIdentifier = "privacy_wallet_overview"
    
    private static let timeTickCount = 5
    
    private static let categoryPercentageFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .percent
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        formatter.locale = .current
        return formatter
    }()
    
    weak var delegate: Delegate?
    
    private weak var headerTapView: UIView?
    private weak var headerTapRecognizer: UITapGestureRecognizer?
    private weak var titleLabel: UILabel?
    private weak var valueLabel: RollingNumberLabel?
    private weak var currencyLabel: UILabel?
    private weak var currencyBaselineConstraint: NSLayoutConstraint?
    private weak var balanceChangeView: WalletBalanceChangeView?
    private weak var rightAccessoryView: UIView?
    private weak var sparklineView: WalletBalanceSparklineView?
    private weak var modeToggleView: WalletBalanceChartModeToggleView?
    private weak var expandedClipView: UIView?
    private weak var expandedContentStack: UIStackView?
    private weak var expandedTopSpacingConstraint: NSLayoutConstraint?
    private weak var expandedClipCollapsedHeightConstraint: NSLayoutConstraint?
    private weak var expandedClipExpandedBottomConstraint: NSLayoutConstraint?
    private weak var lineChartView: WalletBalanceLineChartView?
    private weak var pnlBarChartView: WalletPnLBarChartView?
    private weak var loadingIndicator: ActivityIndicatorView?
    private weak var emptyLabel: UILabel?
    private weak var rangeStackView: UIStackView?
    private weak var timeTicksStackView: UIStackView?
    private weak var categoryStackView: UIStackView?
    private weak var actionStackView: UIStackView?
    private weak var actionStackTopConstraint: NSLayoutConstraint?
    private weak var tokenActionView: TokenActionView?
    private weak var pendingDepositView: WalletPendingDepositView?
    
    private var rangeButtons: [UIButton] = []
    private var timeTickLabels: [UILabel] = []
    private var categoryRowViews: [CategoryRowView] = []
    private var currentOverview: WalletOverview?
    private var currentState = BalanceChartState(
        canExpand: false,
        isExpanded: false,
        selectedRange: .week,
        chartMode: .value,
        isChartLoading: false,
        todayChange: nil,
        sparklineValues: [],
        detailData: nil,
        showsCategoryBreakdown: true,
    )
    private var highlightedIndex: Int?
    private var lastRenderedRange: BalanceHistoryRange?
    
    override init(frame: CGRect) {
        super.init(frame: frame)
        
        contentView.backgroundColor = R.color.background()
        contentView.layer.cornerRadius = 8
        contentView.layer.masksToBounds = true
        
        let titleLabel = UILabel()
        titleLabel.text = R.string.localizable.total_balance()
        titleLabel.font = UIFontMetrics.default.scaledFont(for: .systemFont(ofSize: 14))
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = R.color.text_secondary()
        titleLabel.setContentHuggingPriority(.required, for: .vertical)
        titleLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        
        let valueLabel = RollingNumberLabel()
        valueLabel.textColor = R.color.text()!
        valueLabel.highlightChangedSuffix = false
        valueLabel.setContentHuggingPriority(.required, for: .horizontal)
        valueLabel.setContentHuggingPriority(.required, for: .vertical)
        valueLabel.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        valueLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        
        let currencyLabel = UILabel()
        currencyLabel.font = UIFont.preferredFont(forTextStyle: .caption1)
        currencyLabel.adjustsFontForContentSizeCategory = true
        currencyLabel.textColor = R.color.text()
        currencyLabel.setContentHuggingPriority(.required, for: .horizontal)
        currencyLabel.setContentHuggingPriority(.required, for: .vertical)
        currencyLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        currencyLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        
        let valueRowView = UIView()
        valueRowView.backgroundColor = .clear
        valueRowView.addSubview(valueLabel)
        valueRowView.addSubview(currencyLabel)
        valueLabel.snp.makeConstraints { make in
            make.top.leading.bottom.equalToSuperview()
        }
        currencyLabel.snp.makeConstraints { make in
            make.leading.equalTo(valueLabel.snp.trailing).offset(3)
            make.trailing.equalToSuperview()
        }
        let currencyBaselineConstraint = currencyLabel.lastBaselineAnchor.constraint(
            equalTo: valueLabel.bottomAnchor,
            constant: 0,
        )
        currencyBaselineConstraint.isActive = true
        
        let balanceChangeView = WalletBalanceChangeView()
        balanceChangeView.setContentHuggingPriority(.required, for: .vertical)
        balanceChangeView.onTapTodayInfo = { [weak self] in
            guard let self else {
                return
            }
            self.delegate?.privacyWalletOverviewCellDidTapTodayInfo(self)
        }
        
        let leftHeaderStack = UIStackView(arrangedSubviews: [titleLabel, valueRowView, balanceChangeView])
        leftHeaderStack.axis = .vertical
        leftHeaderStack.alignment = .leading
        leftHeaderStack.spacing = 6
        
        let leftHeaderContainer = UIView()
        leftHeaderContainer.backgroundColor = .clear
        leftHeaderContainer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        leftHeaderContainer.addSubview(leftHeaderStack)
        leftHeaderStack.snp.makeConstraints { make in
            make.top.leading.trailing.equalToSuperview()
            make.bottom.lessThanOrEqualToSuperview()
        }
        
        let sparklineView = WalletBalanceSparklineView()
        let modeToggleView = WalletBalanceChartModeToggleView()
        modeToggleView.alpha = 0
        modeToggleView.isUserInteractionEnabled = false
        modeToggleView.onSelectMode = { [weak self] mode in
            guard let self else {
                return
            }
            self.delegate?.privacyWalletOverviewCell(self, didSelectChartMode: mode)
        }
        
        let rightAccessoryView = UIView()
        rightAccessoryView.backgroundColor = .clear
        rightAccessoryView.isHidden = true
        rightAccessoryView.addSubview(sparklineView)
        sparklineView.snp.makeConstraints { make in
            make.width.equalTo(102).priority(.almostRequired)
            make.height.equalTo(56).priority(.almostRequired)
            make.bottom.trailing.equalToSuperview()
            make.leading.greaterThanOrEqualToSuperview()
            make.top.greaterThanOrEqualToSuperview()
        }
        rightAccessoryView.addSubview(modeToggleView)
        modeToggleView.snp.makeConstraints { make in
            make.bottom.trailing.equalToSuperview()
            make.leading.greaterThanOrEqualToSuperview()
            make.top.greaterThanOrEqualToSuperview()
        }
        
        let headerRowStack = UIStackView(arrangedSubviews: [leftHeaderContainer, rightAccessoryView])
        headerRowStack.axis = .horizontal
        headerRowStack.alignment = .fill
        headerRowStack.spacing = 12
        
        let headerTapView = UIView()
        headerTapView.backgroundColor = .clear
        headerTapView.addSubview(headerRowStack)
        headerRowStack.snp.makeConstraints { make in
            make.edges.equalToSuperview()
        }
        let headerTapRecognizer = UITapGestureRecognizer(target: self, action: #selector(handleTapHeader))
        headerTapRecognizer.delegate = self
        headerTapRecognizer.isEnabled = false
        headerTapView.addGestureRecognizer(headerTapRecognizer)
        contentView.addSubview(headerTapView)
        headerTapView.snp.makeConstraints { make in
            make.top.leading.trailing.equalToSuperview().inset(20)
            // Keep the header tightly wrapped below every child's vertical compression resistance (750+)
            // but above the clip view and action stack bottom so intermediate collapse layouts never stretch it.
            make.height.equalTo(0).priority(UILayoutPriority.defaultHigh - 1)
        }
        
        let lineChartView = WalletBalanceLineChartView()
        lineChartView.onHighlightIndexChanged = { [weak self] index in
            self?.handleHighlightIndexChanged(index)
        }
        
        let pnlBarChartView = WalletPnLBarChartView()
        pnlBarChartView.onHighlightIndexChanged = { [weak self] index in
            self?.handleHighlightIndexChanged(index)
        }
        
        let loadingIndicator = ActivityIndicatorView()
        loadingIndicator.style = .medium
        loadingIndicator.hidesWhenStopped = true
        loadingIndicator.tintColor = R.color.icon_tint_tertiary()
        
        let emptyLabel = UILabel()
        emptyLabel.text = R.string.localizable.wallet_balance_no_data()
        emptyLabel.font = UIFontMetrics.default.scaledFont(for: .systemFont(ofSize: 13))
        emptyLabel.adjustsFontForContentSizeCategory = true
        emptyLabel.textColor = R.color.text_tertiary()
        emptyLabel.textAlignment = .center
        emptyLabel.numberOfLines = 0
        
        let chartBoxView = UIView()
        chartBoxView.backgroundColor = .clear
        chartBoxView.snp.makeConstraints { make in
            make.height.equalTo(204).priority(.almostRequired)
        }
        for subview in [lineChartView, pnlBarChartView] {
            chartBoxView.addSubview(subview)
            subview.snp.makeConstraints { make in
                make.edges.equalToSuperview()
            }
        }
        chartBoxView.addSubview(loadingIndicator)
        loadingIndicator.snp.makeConstraints { make in
            make.center.equalToSuperview()
        }
        chartBoxView.addSubview(emptyLabel)
        emptyLabel.snp.makeConstraints { make in
            make.center.equalToSuperview()
            make.leading.greaterThanOrEqualToSuperview()
            make.trailing.lessThanOrEqualToSuperview()
        }
        
        let rangeStackView = UIStackView()
        rangeStackView.axis = .horizontal
        rangeStackView.alignment = .center
        rangeStackView.distribution = .equalSpacing
        for index in BalanceHistoryRange.allCases.indices {
            let button = UIButton(type: .system)
            button.tag = index
            button.addTarget(self, action: #selector(handleTapRangeButton(_:)), for: .touchUpInside)
            rangeStackView.addArrangedSubview(button)
            rangeButtons.append(button)
        }
        
        let timeTicksStackView = UIStackView()
        timeTicksStackView.axis = .horizontal
        timeTicksStackView.alignment = .center
        timeTicksStackView.distribution = .equalSpacing
        timeTicksStackView.isHidden = true
        for _ in 0..<Self.timeTickCount {
            let tickLabel = UILabel()
            tickLabel.font = UIFontMetrics.default.scaledFont(for: .systemFont(ofSize: 12))
            tickLabel.adjustsFontForContentSizeCategory = true
            tickLabel.textColor = R.color.text_tertiary()
            tickLabel.textAlignment = .center
            timeTicksStackView.addArrangedSubview(tickLabel)
            timeTickLabels.append(tickLabel)
        }
        
        let axisRowContainer = UIView()
        axisRowContainer.backgroundColor = .clear
        axisRowContainer.snp.makeConstraints { make in
            make.height.equalTo(32).priority(.almostRequired)
        }
        axisRowContainer.addSubview(rangeStackView)
        rangeStackView.snp.makeConstraints { make in
            make.edges.equalToSuperview()
        }
        axisRowContainer.addSubview(timeTicksStackView)
        timeTicksStackView.snp.makeConstraints { make in
            make.edges.equalToSuperview()
        }
        
        let categoryStackView = UIStackView()
        categoryStackView.axis = .vertical
        categoryStackView.alignment = .fill
        categoryStackView.spacing = 12
        
        let collapseButton = UIButton(type: .system)
        var collapseConfig = UIButton.Configuration.plain()
        collapseConfig.image = R.image.arrow_down_compact()
        collapseConfig.baseForegroundColor = R.color.icon_tint_tertiary()
        collapseButton.configuration = collapseConfig
        collapseButton.transform = CGAffineTransform(rotationAngle: .pi)
        collapseButton.accessibilityLabel = R.string.localizable.close()
        collapseButton.addTarget(self, action: #selector(handleTapCollapseButton), for: .touchUpInside)
        
        let collapseRowContainer = UIView()
        collapseRowContainer.backgroundColor = .clear
        collapseRowContainer.addSubview(collapseButton)
        collapseButton.snp.makeConstraints { make in
            make.top.bottom.centerX.equalToSuperview()
            make.width.equalTo(40)
            make.height.equalTo(28).priority(.almostRequired)
        }
        
        let expandedContentStack = UIStackView(
            arrangedSubviews: [chartBoxView, axisRowContainer, categoryStackView, collapseRowContainer]
        )
        expandedContentStack.axis = .vertical
        expandedContentStack.alignment = .fill
        expandedContentStack.spacing = 0
        expandedContentStack.setCustomSpacing(12, after: chartBoxView)
        expandedContentStack.setCustomSpacing(16, after: axisRowContainer)
        expandedContentStack.setCustomSpacing(8, after: categoryStackView)
        expandedContentStack.alpha = 0
        
        let expandedClipView = UIView()
        expandedClipView.backgroundColor = .clear
        expandedClipView.clipsToBounds = true
        contentView.addSubview(expandedClipView)
        expandedClipView.addSubview(expandedContentStack)
        expandedContentStack.snp.makeConstraints { make in
            make.top.leading.trailing.equalToSuperview()
        }
        
        var expandedTopConstraint: NSLayoutConstraint?
        var collapsedHeightConstraint: NSLayoutConstraint?
        var expandedBottomConstraint: NSLayoutConstraint?
        expandedClipView.snp.makeConstraints { make in
            expandedTopConstraint = make.top.equalTo(headerTapView.snp.bottom).offset(0).constraint.layoutConstraints.first
            make.leading.trailing.equalToSuperview().inset(20)
            make.height.greaterThanOrEqualTo(0).priority(.almostRequired)
            // Lower than header/action compact-height (749) and action bottom (748), so while the cell shrinks
            // during collapse the clip view absorbs intermediate slack instead of stretching header or actions,
            // while still beating fittingSizeLevel (50) during collapsed self-sizing.
            collapsedHeightConstraint = make.height.equalTo(0).priority(UILayoutPriority(200)).constraint.layoutConstraints.first
            // Below the action stack's bottom (748), so while the cell is still short during expand the clip view
            // shrinks and reveals the chart progressively instead of squeezing the header or pushing actions out.
            expandedBottomConstraint = make.bottom.equalTo(expandedContentStack.snp.bottom).priority(UILayoutPriority.defaultHigh - 3).constraint.layoutConstraints.first
        }
        expandedBottomConstraint?.isActive = false
        
        let tokenActionView = TokenActionView()
        tokenActionView.actions = [.buy, .receive, .send, .trade]
        
        let actionStackView = UIStackView(arrangedSubviews: [tokenActionView])
        actionStackView.axis = .vertical
        actionStackView.alignment = .center
        actionStackView.spacing = 28
        contentView.addSubview(actionStackView)
        tokenActionView.snp.makeConstraints { make in
            make.width.equalToSuperview()
        }
        var actionTopConstraint: NSLayoutConstraint?
        actionStackView.snp.makeConstraints { make in
            actionTopConstraint = make.top.equalTo(expandedClipView.snp.bottom).offset(20).constraint.layoutConstraints.first
            make.leading.trailing.equalToSuperview()
            make.height.equalTo(0).priority(UILayoutPriority.defaultHigh - 1)
            // Below header/action compact-height (749) and compression resistance (750+), so when the expanded
            // content is laid out before the cell grows, overflow is clipped instead of squeezing header/actions.
            make.bottom.equalToSuperview().inset(20).priority(UILayoutPriority.defaultHigh - 2)
        }
        
        self.headerTapView = headerTapView
        self.headerTapRecognizer = headerTapRecognizer
        self.titleLabel = titleLabel
        self.valueLabel = valueLabel
        self.currencyLabel = currencyLabel
        self.currencyBaselineConstraint = currencyBaselineConstraint
        self.balanceChangeView = balanceChangeView
        self.rightAccessoryView = rightAccessoryView
        self.sparklineView = sparklineView
        self.modeToggleView = modeToggleView
        self.expandedClipView = expandedClipView
        self.expandedContentStack = expandedContentStack
        self.expandedTopSpacingConstraint = expandedTopConstraint
        self.expandedClipCollapsedHeightConstraint = collapsedHeightConstraint
        self.expandedClipExpandedBottomConstraint = expandedBottomConstraint
        self.lineChartView = lineChartView
        self.pnlBarChartView = pnlBarChartView
        self.loadingIndicator = loadingIndicator
        self.emptyLabel = emptyLabel
        self.rangeStackView = rangeStackView
        self.timeTicksStackView = timeTicksStackView
        self.categoryStackView = categoryStackView
        self.actionStackView = actionStackView
        self.actionStackTopConstraint = actionTopConstraint
        self.tokenActionView = tokenActionView
        
        tokenActionView.delegate = self
        updateValueFonts()
        updateRangeButtons(selectedRange: .week)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard is not supported")
    }
    
    override func prepareForReuse() {
        super.prepareForReuse()
        delegate = nil
        highlightedIndex = nil
        currentOverview = nil
        lineChartView?.update(points: [], range: .week, isRising: true)
        pnlBarChartView?.update(points: [], range: .week)
        titleLabel?.text = R.string.localizable.total_balance()
        valueLabel?.marketColor = nil
        valueLabel?.textColor = R.color.text()!
        valueLabel?.reset()
        currencyLabel?.textColor = R.color.text()
        balanceChangeView?.reset()
        headerTapRecognizer?.isEnabled = false
        rangeStackView?.isHidden = false
        timeTicksStackView?.isHidden = true
        pendingDepositView?.removeFromSuperview()
        loadingIndicator?.stopAnimating()
    }
    
    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.preferredContentSizeCategory != traitCollection.preferredContentSizeCategory {
            updateValueFonts()
        }
        if traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) {
            lastRenderedRange = nil
            updateRangeButtons(selectedRange: currentState.selectedRange)
        }
    }
    
    func load(
        overview: WalletOverview?,
        tray: WalletOverview.Tray?,
        balanceChartState: BalanceChartState,
    ) {
        let effectiveState = sanitizedState(balanceChartState)
        let wasScrubbing = highlightedIndex != nil
        if wasScrubbing,
           effectiveState.canExpand == currentState.canExpand,
           effectiveState.isExpanded == currentState.isExpanded,
           effectiveState.selectedRange == currentState.selectedRange,
           effectiveState.chartMode == currentState.chartMode
        {
            return
        }
        UIView.performWithoutAnimation {
            applyCommonState(overview: overview, tray: tray, state: effectiveState)
            if effectiveState.isExpanded {
                configureExpandedContent(for: effectiveState)
            } else {
                loadingIndicator?.stopAnimating()
                lineChartView?.update(points: [], range: effectiveState.selectedRange, isRising: true)
                pnlBarChartView?.update(
                    points: [],
                    range: effectiveState.selectedRange,
                )
            }
            applyExpandedLayout(isExpanded: effectiveState.isExpanded)
            rightAccessoryView?.isHidden = !effectiveState.isExpanded && !hasPositiveSparkline(in: effectiveState)
            updateHeaderAndAxisForHighlight(animated: false)
            contentView.layoutIfNeeded()
        }
        if wasScrubbing {
            delegate?.privacyWalletOverviewCell(self, didChangeScrubbing: false)
        }
    }
    
    func prepareAnimatedExpand(
        overview: WalletOverview?,
        tray: WalletOverview.Tray?,
        balanceChartState: BalanceChartState,
    ) {
        let effectiveState = sanitizedState(balanceChartState)
        UIView.performWithoutAnimation {
            applyCommonState(overview: overview, tray: tray, state: effectiveState)
            configureExpandedContent(for: effectiveState)
            applyExpandedLayout(isExpanded: false)
            sparklineView?.alpha = 0
            rightAccessoryView?.isHidden = false
            updateHeaderAndAxisForHighlight(animated: false)
            contentView.layoutIfNeeded()
        }
    }
    
    func prepareAnimatedCollapse(
        overview: WalletOverview?,
        balanceChartState: BalanceChartState,
    ) {
        let effectiveState = sanitizedState(balanceChartState)
        UIView.performWithoutAnimation {
            self.currentOverview = overview
            self.currentState = effectiveState
            self.highlightedIndex = nil
            headerTapRecognizer?.isEnabled = effectiveState.canExpand
            updateSparklineValues(for: effectiveState)
            modeToggleView?.alpha = 0
            modeToggleView?.isUserInteractionEnabled = false
            rightAccessoryView?.isHidden = false
            updateHeaderAndAxisForHighlight(animated: false)
            contentView.layoutIfNeeded()
        }
    }
    
    func applyExpandedLayout(isExpanded: Bool) {
        if isExpanded {
            expandedClipCollapsedHeightConstraint?.isActive = false
            expandedClipExpandedBottomConstraint?.isActive = true
        } else {
            expandedClipExpandedBottomConstraint?.isActive = false
            expandedClipCollapsedHeightConstraint?.isActive = true
        }
        expandedTopSpacingConstraint?.constant = isExpanded ? 12 : 0
        actionStackTopConstraint?.constant = isExpanded ? 12 : 20
        expandedContentStack?.alpha = isExpanded ? 1 : 0
        if isExpanded {
            sparklineView?.alpha = 0
            modeToggleView?.alpha = 1
            modeToggleView?.isUserInteractionEnabled = true
        } else {
            sparklineView?.alpha = hasPositiveSparkline(in: currentState) ? 1 : 0
            modeToggleView?.alpha = 0
            modeToggleView?.isUserInteractionEnabled = false
        }
    }
    
    func finishExpandedTransition(isExpanded: Bool) {
        if !isExpanded {
            loadingIndicator?.stopAnimating()
            lineChartView?.update(points: [], range: currentState.selectedRange, isRising: true)
            pnlBarChartView?.update(
                points: [],
                range: currentState.selectedRange,
            )
            rightAccessoryView?.isHidden = !hasPositiveSparkline(in: currentState)
        }
    }
    
    @objc private func handleTapHeader() {
        guard currentState.canExpand else {
            return
        }
        delegate?.privacyWalletOverviewCellDidToggleExpanded(self)
    }
    
    @objc private func handleTapCollapseButton() {
        delegate?.privacyWalletOverviewCellDidToggleExpanded(self)
    }
    
    @objc private func handleTapRangeButton(_ sender: UIButton) {
        let ranges = BalanceHistoryRange.allCases
        guard sender.tag >= 0, sender.tag < ranges.count else {
            return
        }
        let range = ranges[sender.tag]
        guard range != currentState.selectedRange else {
            return
        }
        delegate?.privacyWalletOverviewCell(self, didSelectRange: range)
    }
    
    @objc private func revealPendingDeposits() {
        delegate?.privacyWalletOverviewCellDidSelectPendingDeposits(self)
    }
    
    private func sanitizedState(_ state: BalanceChartState) -> BalanceChartState {
        var result = state
        if !result.canExpand {
            result.isExpanded = false
            result.isChartLoading = false
        }
        return result
    }
    
    private func hasPositiveSparkline(in state: BalanceChartState) -> Bool {
        state.sparklineValues.count >= 2 && state.sparklineValues.contains(where: { $0 > 0 })
    }
    
    private func updateSparklineValues(for state: BalanceChartState) {
        if hasPositiveSparkline(in: state) {
            let sparklineStart = state.sparklineValues.first(where: { $0 > 0 }) ?? state.sparklineValues.first ?? 0
            let sparklineIsRising: Bool = if state.selectedRange == .day,
                                             let todayChange = state.todayChange
            {
                todayChange.changeUSD >= 0
            } else {
                (state.sparklineValues.last ?? 0) >= sparklineStart
            }
            sparklineView?.update(values: state.sparklineValues, isRising: sparklineIsRising)
        } else {
            sparklineView?.update(values: [], isRising: true)
        }
    }
    
    private func applyCommonState(
        overview: WalletOverview?,
        tray: WalletOverview.Tray?,
        state: BalanceChartState,
    ) {
        self.currentOverview = overview
        self.currentState = state
        self.highlightedIndex = nil
        headerTapRecognizer?.isEnabled = state.canExpand
        
        if let tokenActionView {
            var actions: Set<TokenAction> = []
            if !BadgeManager.shared.hasViewed(identifier: .buy) {
                actions.insert(.buy)
            }
            if !BadgeManager.shared.hasViewed(identifier: .trade) {
                actions.insert(.trade)
            }
            tokenActionView.badgeActions = actions
        }
        
        switch tray {
        case let .pendingDeposits(tokens, snapshots):
            assert(!snapshots.isEmpty)
            let view: WalletPendingDepositView
            if let pendingDepositView, pendingDepositView.superview != nil {
                view = pendingDepositView
            } else {
                view = R.nib.walletPendingDepositView(withOwner: nil)!
                view.button.removeTarget(self, action: nil, for: .allEvents)
                view.button.addTarget(self, action: #selector(revealPendingDeposits), for: .touchUpInside)
                actionStackView?.addArrangedSubview(view)
                view.snp.makeConstraints { make in
                    make.width.equalToSuperview()
                }
                pendingDepositView = view
            }
            view.reload(tokens: tokens, snapshots: snapshots)
        case .watching, .pendingTransactions, .none:
            pendingDepositView?.removeFromSuperview()
        }
        
        updateSparklineValues(for: state)
        modeToggleView?.update(selectedMode: state.chartMode)
    }
    
    private func configureExpandedContent(for state: BalanceChartState) {
        updateRangeButtons(selectedRange: state.selectedRange)
        
        let valuePoints = state.detailData?.valuePoints ?? []
        let pnlPoints = state.detailData?.pnlPoints ?? []
        let hasRenderableChart = state.hasRenderableChart
        
        if state.isChartLoading && !hasRenderableChart {
            loadingIndicator?.startAnimating()
            emptyLabel?.isHidden = true
            lineChartView?.isHidden = true
            pnlBarChartView?.isHidden = true
            lineChartView?.update(points: [], range: state.selectedRange, isRising: true)
            pnlBarChartView?.update(
                points: [],
                range: state.selectedRange,
            )
        } else if !hasRenderableChart {
            loadingIndicator?.stopAnimating()
            emptyLabel?.isHidden = false
            lineChartView?.isHidden = true
            pnlBarChartView?.isHidden = true
            lineChartView?.update(points: [], range: state.selectedRange, isRising: true)
            pnlBarChartView?.update(
                points: [],
                range: state.selectedRange,
            )
        } else {
            loadingIndicator?.stopAnimating()
            emptyLabel?.isHidden = true
            switch state.chartMode {
            case .value:
                lineChartView?.isHidden = false
                pnlBarChartView?.isHidden = true
                let lineStart = valuePoints.first(where: { $0.valueUSD > 0 })?.valueUSD ?? valuePoints.first?.valueUSD ?? 0
                let lineIsRising: Bool = if state.selectedRange == .day,
                                            let todayChange = state.todayChange
                {
                    todayChange.changeUSD >= 0
                } else {
                    (valuePoints.last?.valueUSD ?? 0) >= lineStart
                }
                lineChartView?.update(
                    points: valuePoints,
                    range: state.selectedRange,
                    isRising: lineIsRising,
                )
                pnlBarChartView?.update(
                    points: [],
                    range: state.selectedRange,
                )
            case .pnl:
                lineChartView?.isHidden = true
                pnlBarChartView?.isHidden = false
                lineChartView?.update(points: [], range: state.selectedRange, isRising: true)
                pnlBarChartView?.update(
                    points: pnlPoints,
                    range: state.selectedRange,
                )
            }
        }
        
        let breakdown = state.showsCategoryBreakdown ? (state.detailData?.categoryBreakdown ?? []) : []
        if let categoryStackView {
            if breakdown.isEmpty {
                categoryStackView.isHidden = true
                for row in categoryRowViews {
                    row.isHidden = true
                }
            } else {
                categoryStackView.isHidden = false
                while categoryRowViews.count < breakdown.count {
                    let row = CategoryRowView()
                    categoryStackView.addArrangedSubview(row)
                    categoryRowViews.append(row)
                }
                for (index, row) in categoryRowViews.enumerated() {
                    if index < breakdown.count {
                        row.isHidden = false
                        let summary = breakdown[index]
                        row.configure(
                            with: summary,
                            // The balance history only tracks fungible assets, so today's change belongs to the Assets row.
                            todayChangeUSD: summary.category == .assets ? state.todayChange?.changeUSD : nil,
                            percentageFormatter: Self.categoryPercentageFormatter,
                        )
                    } else {
                        row.isHidden = true
                    }
                }
            }
        }
    }
    
    private func handleHighlightIndexChanged(_ index: Int?) {
        let wasScrubbing = highlightedIndex != nil
        highlightedIndex = index
        updateHeaderAndAxisForHighlight(animated: true)
        let isScrubbing = index != nil
        if wasScrubbing != isScrubbing {
            delegate?.privacyWalletOverviewCell(self, didChangeScrubbing: isScrubbing)
        }
    }
    
    private func updateValueFonts() {
        guard let valueLabel else {
            return
        }
        let amountFont = UIFontMetrics.default.scaledFont(
            for: .condensed(size: 32),
            compatibleWith: traitCollection,
        )
        valueLabel.font = amountFont
        currencyBaselineConstraint?.constant = amountFont.descender - amountFont.leading
    }
    
    private func rangeTitle(for range: BalanceHistoryRange) -> String {
        switch range {
        case .day:
            R.string.localizable.days_count_short(1).uppercased()
        case .week:
            R.string.localizable.weeks_count_short(1).uppercased()
        case .month:
            R.string.localizable.months_count_short(1).uppercased()
        case .year:
            R.string.localizable.years_count_short(1)
        case .all:
            R.string.localizable.all()
        }
    }
    
    private func updateRangeButtons(selectedRange: BalanceHistoryRange) {
        if lastRenderedRange == selectedRange {
            return
        }
        lastRenderedRange = selectedRange
        let ranges = BalanceHistoryRange.allCases
        UIView.performWithoutAnimation {
            for (index, button) in rangeButtons.enumerated() where index < ranges.count {
                let range = ranges[index]
                let isSelected = range == selectedRange
                let title = rangeTitle(for: range)
                var config = UIButton.Configuration.plain()
                config.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12)
                var attributes = AttributeContainer()
                attributes.font = UIFontMetrics.default.scaledFont(
                    for: .systemFont(ofSize: 14, weight: .regular)
                )
                attributes.foregroundColor = isSelected ? R.color.text() : R.color.text_tertiary()
                config.attributedTitle = AttributedString(title, attributes: attributes)
                if isSelected {
                    config.background.backgroundColor = R.color.background_secondary()
                    config.background.cornerRadius = 14
                } else {
                    config.background.backgroundColor = .clear
                }
                button.configuration = config
            }
        }
    }
    
    private func updateHeaderAndAxisForHighlight(animated: Bool) {
        let valuePoints = currentState.detailData?.valuePoints ?? []
        let pnlPoints = currentState.detailData?.pnlPoints ?? []
        let activeTimestamps: [Int64] = switch currentState.chartMode {
        case .value:
            valuePoints.map(\.timestampMilliseconds)
        case .pnl:
            pnlPoints.map(\.timestampMilliseconds)
        }
        
        let selectedIndex: Int? = if let highlightedIndex,
                                     currentState.isExpanded,
                                     currentState.hasRenderableChart,
                                     activeTimestamps.indices.contains(highlightedIndex)
        {
            highlightedIndex
        } else {
            nil
        }
        
        rangeStackView?.isHidden = selectedIndex != nil
        timeTicksStackView?.isHidden = selectedIndex == nil
        if let index = selectedIndex {
            let count = activeTimestamps.count
            let sampledIndices: [Int] = if count >= Self.timeTickCount {
                [0, (count - 1) / 4, (count - 1) / 2, 3 * (count - 1) / 4, count - 1]
            } else {
                Array(0..<count)
            }
            for (slot, label) in timeTickLabels.enumerated() {
                if slot < sampledIndices.count {
                    label.isHidden = false
                    label.text = WalletBalanceTimeFormatter.tickLabel(
                        timestampMilliseconds: activeTimestamps[sampledIndices[slot]],
                        range: currentState.selectedRange,
                    )
                } else {
                    label.isHidden = true
                }
            }
            
            switch currentState.chartMode {
            case .value:
                titleLabel?.text = R.string.localizable.total_balance()
                valueLabel?.marketColor = nil
                valueLabel?.textColor = R.color.text()!
                currencyLabel?.textColor = R.color.text()
                if valuePoints.indices.contains(index) {
                    let amount = CurrencyFormatter.localizedString(
                        from: valuePoints[index].valueUSD * Currency.current.decimalRate,
                        format: .fiatMoneyPrecision,
                        sign: .never,
                    )
                    valueLabel?.setText(amount, animated: animated)
                    currencyLabel?.text = Currency.current.code
                    currencyLabel?.isHidden = false
                } else {
                    valueLabel?.setText("-", animated: false)
                    currencyLabel?.isHidden = true
                }
                let hasLeadIn = (currentState.detailData?.leadInValueUSD ?? 0) > 0
                let firstPositiveIndex = valuePoints.firstIndex(where: { $0.valueUSD > 0 }) ?? 0
                let headerChange: WalletBalanceChange? = if valuePoints.indices.contains(index),
                                                            let baseValue = currentState.detailData?.baselineValueUSD,
                                                            hasLeadIn || index >= firstPositiveIndex
                {
                    WalletBalanceCalculator.balanceChangeWithPercentage(
                        change: valuePoints[index].valueUSD - baseValue,
                        openingValue: baseValue,
                    )
                } else {
                    nil
                }
                balanceChangeView?.update(
                    change: headerChange,
                    periodTitle: nil,
                    showsTodayInfo: false,
                    reserveSpaceWhenEmpty: true,
                    animated: animated,
                )
            case .pnl:
                let point = pnlPoints[index]
                let fiatInterval = point.intervalPnLUSD * Currency.current.decimalRate
                let absRounded = abs(WalletBalanceCalculator.rounded(fiatInterval, scale: 2, mode: .down))
                let displayInterval = absRounded == 0 ? Decimal.zero : fiatInterval
                let formattedInterval = CurrencyFormatter.localizedString(
                    from: displayInterval,
                    format: .fiatMoneyPrecision,
                    sign: .always,
                )
                let intervalColor = MarketColor.byValue(displayInterval)
                titleLabel?.text = R.string.localizable.pnl()
                valueLabel?.marketColor = intervalColor
                valueLabel?.setText(formattedInterval, animated: animated)
                currencyLabel?.textColor = intervalColor.uiColor
                currencyLabel?.text = Currency.current.code
                currencyLabel?.isHidden = false
                balanceChangeView?.update(
                    change: point.cumulativeChange,
                    periodTitle: nil,
                    showsTodayInfo: false,
                    reserveSpaceWhenEmpty: true,
                    animated: animated,
                )
            }
            return
        }
        
        titleLabel?.text = R.string.localizable.total_balance()
        valueLabel?.marketColor = nil
        valueLabel?.textColor = R.color.text()!
        currencyLabel?.textColor = R.color.text()
        if let amount = currentOverview?.value {
            valueLabel?.setText(amount, animated: animated)
            currencyLabel?.text = Currency.current.code
            currencyLabel?.isHidden = false
        } else {
            valueLabel?.setText("-", animated: false)
            currencyLabel?.isHidden = true
        }
        balanceChangeView?.update(
            change: currentState.todayChange,
            periodTitle: R.string.localizable.today(),
            showsTodayInfo: true,
            reserveSpaceWhenEmpty: currentState.isExpanded,
            animated: animated,
        )
    }
    
}

extension PrivacyWalletOverviewCell: UIGestureRecognizerDelegate {
    
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if let balanceChangeView, balanceChangeView.containsTodayButtonTouch(touch) {
            return false
        }
        if let modeToggleView,
           modeToggleView.alpha > 0,
           modeToggleView.bounds.contains(touch.location(in: modeToggleView))
        {
            return false
        }
        return true
    }
    
}

extension PrivacyWalletOverviewCell: TokenActionView.Delegate {
    
    func tokenActionView(_ view: TokenActionView, wantsToPerformAction action: TokenAction) {
        delegate?.privacyWalletOverviewCell(self, didSelectTokenAction: action)
        switch action {
        case .buy:
            BadgeManager.shared.setHasViewed(identifier: .buy)
            view.badgeActions.remove(.buy)
        case .trade:
            BadgeManager.shared.setHasViewed(identifier: .trade)
            view.badgeActions.remove(.trade)
        case .receive, .send:
            break
        }
    }
    
}

extension PrivacyWalletOverviewCell {
    
    private final class CategoryRowView: UIView {
        
        private weak var iconImageView: UIImageView?
        private weak var nameLabel: UILabel?
        private weak var percentageLabel: UILabel?
        private weak var changePillLabel: InsetLabel?
        private weak var valueLabel: UILabel?
        
        override init(frame: CGRect) {
            super.init(frame: frame)
            backgroundColor = .clear
            
            let iconImageView = UIImageView()
            iconImageView.contentMode = .scaleAspectFit
            iconImageView.tintColor = R.color.text_tertiary()
            iconImageView.snp.makeConstraints { make in
                make.width.height.equalTo(16)
            }
            
            let nameLabel = UILabel()
            nameLabel.font = UIFontMetrics.default.scaledFont(for: .systemFont(ofSize: 13))
            nameLabel.adjustsFontForContentSizeCategory = true
            nameLabel.textColor = R.color.text_secondary()
            
            let percentageLabel = UILabel()
            percentageLabel.font = UIFontMetrics.default.scaledFont(for: .systemFont(ofSize: 13))
            percentageLabel.adjustsFontForContentSizeCategory = true
            percentageLabel.textColor = R.color.text_quaternary()
            
            let spacer = UIView()
            spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
            spacer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            
            let changePillLabel = InsetLabel()
            changePillLabel.contentInset = UIEdgeInsets(top: 2, left: 4, bottom: 2, right: 4)
            changePillLabel.font = UIFontMetrics.default.scaledFont(for: .systemFont(ofSize: 12, weight: .regular))
            changePillLabel.adjustsFontForContentSizeCategory = true
            changePillLabel.layer.cornerRadius = 4
            changePillLabel.layer.masksToBounds = true
            changePillLabel.setContentHuggingPriority(.required, for: .horizontal)
            changePillLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
            
            let valueLabel = UILabel()
            valueLabel.font = UIFontMetrics.default.scaledFont(for: .systemFont(ofSize: 13))
            valueLabel.adjustsFontForContentSizeCategory = true
            valueLabel.textColor = R.color.text()
            valueLabel.setContentHuggingPriority(.required, for: .horizontal)
            valueLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
            
            let rowStack = UIStackView(
                arrangedSubviews: [iconImageView, nameLabel, percentageLabel, spacer, changePillLabel, valueLabel]
            )
            rowStack.axis = .horizontal
            rowStack.alignment = .center
            rowStack.spacing = 0
            rowStack.setCustomSpacing(8, after: iconImageView)
            rowStack.setCustomSpacing(6, after: nameLabel)
            rowStack.setCustomSpacing(8, after: percentageLabel)
            rowStack.setCustomSpacing(6, after: changePillLabel)
            addSubview(rowStack)
            rowStack.snp.makeConstraints { make in
                make.edges.equalToSuperview()
                make.height.greaterThanOrEqualTo(24).priority(.almostRequired)
            }
            
            self.iconImageView = iconImageView
            self.nameLabel = nameLabel
            self.percentageLabel = percentageLabel
            self.changePillLabel = changePillLabel
            self.valueLabel = valueLabel
        }
        
        required init?(coder: NSCoder) {
            fatalError("Storyboard is not supported")
        }
        
        func configure(
            with summary: WalletAssetCategorySummary,
            todayChangeUSD: Decimal?,
            percentageFormatter: NumberFormatter,
        ) {
            switch summary.category {
            case .assets:
                iconImageView?.image = R.image.earn_total_amount()
                nameLabel?.text = R.string.localizable.assets()
            case .collectibles:
                iconImageView?.image = R.image.wallet.category_collectibles()
                nameLabel?.text = R.string.localizable.collectibles()
            }
            let ratio = (summary.percentage / 100) as NSDecimalNumber
            percentageLabel?.text = percentageFormatter.string(from: ratio) ?? "\(summary.percentage)%"
            changePillLabel?.isHidden = todayChangeUSD == nil
            if let changePillLabel, let todayChangeUSD {
                WalletBalanceChangeView.applyPillStyle(
                    to: changePillLabel,
                    amountUSD: todayChangeUSD,
                    percentage: nil,
                )
            }
            valueLabel?.text = CurrencyFormatter.localizedString(
                from: summary.valueUSD * Currency.current.decimalRate,
                format: .fiatMoneyPrecision,
                sign: .never,
                symbol: .currencySymbol,
            )
        }
        
    }
    
}
