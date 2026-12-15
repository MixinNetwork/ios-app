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
        
        var hasRenderableChart: Bool {
            let valuePoints = detailData?.valuePoints ?? []
            let pnlPoints = detailData?.pnlPoints ?? []
            let hasPositiveValue = valuePoints.count >= 2 && valuePoints.contains(where: { $0.valueUSD > 0 })
            switch chartMode {
            case .value:
                return hasPositiveValue
            case .pnl:
                return pnlPoints.count >= 2 && (hasPositiveValue || pnlPoints.contains(where: { $0.valueUSD != 0 }))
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
        ) {
            self.canExpand = canExpand
            self.isExpanded = isExpanded
            self.selectedRange = selectedRange
            self.chartMode = chartMode
            self.isChartLoading = isChartLoading
            self.todayChange = todayChange
            self.sparklineValues = sparklineValues
            self.detailData = detailData
        }
        
    }
    
    protocol Delegate: AnyObject {
        func privacyWalletOverviewCellDidToggleExpanded(_ cell: PrivacyWalletOverviewCell)
        func privacyWalletOverviewCell(_ cell: PrivacyWalletOverviewCell, didSelectRange range: BalanceHistoryRange)
        func privacyWalletOverviewCell(_ cell: PrivacyWalletOverviewCell, didSelectChartMode mode: BalanceChartMode)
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
    private weak var balanceInfoButton: UIButton?
    private weak var valueLabel: UILabel?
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
        selectedRange: .day,
        chartMode: .value,
        isChartLoading: false,
        todayChange: nil,
        sparklineValues: [],
        detailData: nil,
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
        
        let balanceInfoButton = UIButton(type: .system)
        var infoButtonConfig = UIButton.Configuration.plain()
        infoButtonConfig.image = R.image.info()
        infoButtonConfig.baseForegroundColor = R.color.icon_tint_tertiary()
        infoButtonConfig.contentInsets = .zero
        balanceInfoButton.configuration = infoButtonConfig
        balanceInfoButton.addTarget(self, action: #selector(handleTapBalanceInfoButton), for: .touchUpInside)
        balanceInfoButton.setContentHuggingPriority(.required, for: .horizontal)
        balanceInfoButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        
        let titleRowStack = UIStackView(arrangedSubviews: [titleLabel, balanceInfoButton])
        titleRowStack.axis = .horizontal
        titleRowStack.alignment = .center
        titleRowStack.spacing = 4
        
        let valueLabel = UILabel()
        valueLabel.numberOfLines = 0
        valueLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        
        let balanceChangeView = WalletBalanceChangeView()
        balanceChangeView.onTapTodayInfo = { [weak self] in
            guard let self else {
                return
            }
            self.delegate?.privacyWalletOverviewCellDidTapTodayInfo(self)
        }
        
        let leftHeaderStack = UIStackView(arrangedSubviews: [titleRowStack, valueLabel, balanceChangeView])
        leftHeaderStack.axis = .vertical
        leftHeaderStack.alignment = .leading
        leftHeaderStack.spacing = 6
        leftHeaderStack.setContentHuggingPriority(.defaultLow, for: .horizontal)
        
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
            make.trailing.equalToSuperview()
            make.leading.greaterThanOrEqualToSuperview()
            make.centerY.equalToSuperview()
            make.top.greaterThanOrEqualToSuperview()
            make.bottom.lessThanOrEqualToSuperview()
        }
        rightAccessoryView.addSubview(modeToggleView)
        modeToggleView.snp.makeConstraints { make in
            make.bottom.trailing.equalToSuperview()
            make.leading.greaterThanOrEqualToSuperview()
            make.top.greaterThanOrEqualToSuperview()
        }
        
        let headerRowStack = UIStackView(arrangedSubviews: [leftHeaderStack, rightAccessoryView])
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
            tickLabel.font = UIFontMetrics.default.scaledFont(for: .systemFont(ofSize: 11))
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
        collapseConfig.image = R.image.wallet.balance_collapse()
        collapseConfig.baseForegroundColor = R.color.icon_tint_tertiary()
        collapseButton.configuration = collapseConfig
        collapseButton.transform = CGAffineTransform(rotationAngle: .pi)
        collapseButton.accessibilityLabel = R.string.localizable.hide()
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
            collapsedHeightConstraint = make.height.equalTo(0).constraint.layoutConstraints.first
            expandedBottomConstraint = make.bottom.equalTo(expandedContentStack.snp.bottom).priority(.almostRequired).constraint.layoutConstraints.first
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
            make.bottom.equalToSuperview().inset(20).priority(.almostRequired)
        }
        
        self.headerTapView = headerTapView
        self.headerTapRecognizer = headerTapRecognizer
        self.titleLabel = titleLabel
        self.balanceInfoButton = balanceInfoButton
        self.valueLabel = valueLabel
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
        updateRangeButtons(selectedRange: .day)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard is not supported")
    }
    
    override func prepareForReuse() {
        super.prepareForReuse()
        delegate = nil
        highlightedIndex = nil
        currentOverview = nil
        headerTapRecognizer?.isEnabled = false
        rangeStackView?.isHidden = false
        timeTicksStackView?.isHidden = true
        pendingDepositView?.removeFromSuperview()
        loadingIndicator?.stopAnimating()
    }
    
    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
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
                    currencySymbol: Currency.current.symbol,
                    currencyRate: Currency.current.decimalRate,
                )
            }
            applyExpandedLayout(isExpanded: effectiveState.isExpanded)
            rightAccessoryView?.isHidden = !effectiveState.isExpanded && !hasPositiveSparkline(in: effectiveState)
            updateHeaderAndAxisForHighlight()
            contentView.layoutIfNeeded()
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
            rightAccessoryView?.isHidden = false
            updateHeaderAndAxisForHighlight()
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
            rightAccessoryView?.isHidden = false
            updateHeaderAndAxisForHighlight()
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
                currencySymbol: Currency.current.symbol,
                currencyRate: Currency.current.decimalRate,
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
    
    @objc private func handleTapBalanceInfoButton() {
        delegate?.privacyWalletOverviewCellDidTapTodayInfo(self)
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
            let sparklineIsRising: Bool = if let todayChange = state.todayChange {
                todayChange.changeUSD >= 0
            } else {
                (state.sparklineValues.last ?? 0) >= (state.sparklineValues.first ?? 0)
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
                currencySymbol: Currency.current.symbol,
                currencyRate: Currency.current.decimalRate,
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
                currencySymbol: Currency.current.symbol,
                currencyRate: Currency.current.decimalRate,
            )
        } else {
            loadingIndicator?.stopAnimating()
            emptyLabel?.isHidden = true
            switch state.chartMode {
            case .value:
                lineChartView?.isHidden = false
                pnlBarChartView?.isHidden = true
                let lineIsRising: Bool = if state.selectedRange == .day,
                                            let todayChange = state.todayChange
                {
                    todayChange.changeUSD >= 0
                } else {
                    (valuePoints.last?.valueUSD ?? 0) >= (valuePoints.first?.valueUSD ?? 0)
                }
                lineChartView?.update(
                    points: valuePoints,
                    range: state.selectedRange,
                    isRising: lineIsRising,
                )
                pnlBarChartView?.update(
                    points: [],
                    range: state.selectedRange,
                    currencySymbol: Currency.current.symbol,
                    currencyRate: Currency.current.decimalRate,
                )
            case .pnl:
                lineChartView?.isHidden = true
                pnlBarChartView?.isHidden = false
                lineChartView?.update(points: [], range: state.selectedRange, isRising: true)
                pnlBarChartView?.update(
                    points: pnlPoints,
                    range: state.selectedRange,
                    currencySymbol: Currency.current.symbol,
                    currencyRate: Currency.current.decimalRate,
                )
            }
        }
        
        let breakdown = state.detailData?.categoryBreakdown ?? []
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
                        row.configure(with: breakdown[index], percentageFormatter: Self.categoryPercentageFormatter)
                    } else {
                        row.isHidden = true
                    }
                }
            }
        }
    }
    
    private func handleHighlightIndexChanged(_ index: Int?) {
        highlightedIndex = index
        updateHeaderAndAxisForHighlight()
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
                let title = switch range {
                case .day:
                    R.string.localizable.days_count_short(1).uppercased()
                case .week:
                    R.string.localizable.weeks_count_short(1).uppercased()
                case .month:
                    R.string.localizable.months_count_short(1).uppercased()
                case .year:
                    R.string.localizable.years_count_short(1)
                case .all:
                    R.string.localizable.all().uppercased()
                }
                var config = UIButton.Configuration.plain()
                config.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12)
                var attributes = AttributeContainer()
                attributes.font = UIFontMetrics.default.scaledFont(
                    for: .systemFont(ofSize: 14, weight: isSelected ? .medium : .regular)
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
    
    private func updateHeaderAndAxisForHighlight() {
        let valuePoints = currentState.detailData?.valuePoints ?? []
        let pnlPoints = currentState.detailData?.pnlPoints ?? []
        let activePoints = currentState.chartMode == .value ? valuePoints : pnlPoints
        
        let selectedIndex: Int? = if let highlightedIndex,
                                     currentState.isExpanded,
                                     currentState.hasRenderableChart,
                                     activePoints.indices.contains(highlightedIndex)
        {
            highlightedIndex
        } else {
            nil
        }
        let amount: String?
        if let selectedIndex, valuePoints.indices.contains(selectedIndex) {
            amount = CurrencyFormatter.localizedString(
                from: valuePoints[selectedIndex].valueUSD * Currency.current.decimalRate,
                format: .fiatMoneyPrecision,
                sign: .never,
            )
        } else {
            amount = currentOverview?.value
        }
        if let amount {
            valueLabel?.attributedText = AttributedAmount.attributedString(
                amount: amount,
                symbol: Currency.current.code,
            )
        } else {
            valueLabel?.text = "-"
        }
        rangeStackView?.isHidden = selectedIndex != nil
        timeTicksStackView?.isHidden = selectedIndex == nil
        if let index = selectedIndex {
            let count = activePoints.count
            let sampledIndices: [Int] = if count >= Self.timeTickCount {
                [0, (count - 1) / 4, (count - 1) / 2, 3 * (count - 1) / 4, count - 1]
            } else {
                Array(0..<count)
            }
            for (slot, label) in timeTickLabels.enumerated() {
                if slot < sampledIndices.count {
                    label.isHidden = false
                    label.text = WalletBalanceTimeFormatter.tickLabel(
                        timestampMilliseconds: activePoints[sampledIndices[slot]].timestampMilliseconds,
                        range: currentState.selectedRange,
                    )
                } else {
                    label.isHidden = true
                }
            }
            
            let change: Decimal = switch currentState.chartMode {
            case .value:
                activePoints[index].valueUSD - activePoints[0].valueUSD
            case .pnl:
                activePoints[index].valueUSD
            }
            balanceChangeView?.update(
                change: WalletBalanceCalculator.balanceChangeWithPercentage(
                    change: change,
                    openingValue: valuePoints.first?.valueUSD,
                ),
                periodTitle: nil,
                showsTodayInfo: false,
                reserveSpaceWhenEmpty: true,
            )
            return
        }
        
        if !currentState.isExpanded {
            balanceChangeView?.update(
                change: currentState.todayChange,
                periodTitle: R.string.localizable.today(),
                showsTodayInfo: true,
                reserveSpaceWhenEmpty: false,
            )
            return
        }
        
        let periodTitle: String = switch currentState.selectedRange {
        case .day:
            R.string.localizable.today()
        case .week:
            R.string.localizable.last_1w()
        case .month:
            R.string.localizable.last_1m()
        case .year:
            R.string.localizable.last_1y()
        case .all:
            R.string.localizable.all()
        }
        let showsTodayInfo = currentState.selectedRange == .day
        let change: WalletBalanceChange? = switch currentState.selectedRange {
        case .day:
            currentState.todayChange
        case .week, .month, .year, .all:
            switch currentState.chartMode {
            case .value:
                if let first = valuePoints.first?.valueUSD, let last = valuePoints.last?.valueUSD {
                    WalletBalanceCalculator.balanceChangeWithPercentage(
                        change: last - first,
                        openingValue: first,
                    )
                } else {
                    nil
                }
            case .pnl:
                if let lastPnL = pnlPoints.last?.valueUSD {
                    WalletBalanceCalculator.balanceChangeWithPercentage(
                        change: lastPnL,
                        openingValue: valuePoints.first?.valueUSD,
                    )
                } else {
                    nil
                }
            }
        }
        balanceChangeView?.update(
            change: change,
            periodTitle: periodTitle,
            showsTodayInfo: showsTodayInfo,
            reserveSpaceWhenEmpty: true,
        )
    }
    
}

extension PrivacyWalletOverviewCell: UIGestureRecognizerDelegate {
    
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if let balanceInfoButton,
           balanceInfoButton.bounds.insetBy(dx: -8, dy: -8).contains(touch.location(in: balanceInfoButton))
        {
            return false
        }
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
            nameLabel.font = UIFontMetrics.default.scaledFont(for: .systemFont(ofSize: 14))
            nameLabel.adjustsFontForContentSizeCategory = true
            nameLabel.textColor = R.color.text()
            
            let percentageLabel = UILabel()
            percentageLabel.font = UIFontMetrics.default.scaledFont(for: .systemFont(ofSize: 12))
            percentageLabel.adjustsFontForContentSizeCategory = true
            percentageLabel.textColor = R.color.text_tertiary()
            
            let spacer = UIView()
            spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
            spacer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            
            let changePillLabel = InsetLabel()
            changePillLabel.contentInset = UIEdgeInsets(top: 2, left: 4, bottom: 2, right: 4)
            changePillLabel.font = UIFontMetrics.default.scaledFont(for: .systemFont(ofSize: 12, weight: .medium))
            changePillLabel.adjustsFontForContentSizeCategory = true
            changePillLabel.layer.cornerRadius = 4
            changePillLabel.layer.masksToBounds = true
            changePillLabel.setContentHuggingPriority(.required, for: .horizontal)
            changePillLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
            
            let valueLabel = UILabel()
            valueLabel.font = UIFontMetrics.default.scaledFont(for: .systemFont(ofSize: 14))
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
        
        func configure(with summary: WalletAssetCategorySummary, percentageFormatter: NumberFormatter) {
            switch summary.category {
            case .assets:
                iconImageView?.image = R.image.wallet.category_assets()
                nameLabel?.text = R.string.localizable.assets()
            case .collectibles:
                iconImageView?.image = R.image.wallet.category_collectibles()
                nameLabel?.text = R.string.localizable.collectibles()
            }
            let ratio = (summary.percentage / 100) as NSDecimalNumber
            percentageLabel?.text = percentageFormatter.string(from: ratio) ?? "\(summary.percentage)%"
            if let changePillLabel {
                WalletBalanceChangeView.applyPillStyle(
                    to: changePillLabel,
                    amountUSD: summary.todayChangeUSD,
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
