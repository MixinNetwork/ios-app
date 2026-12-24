import UIKit
import MixinClient
import OrderedCollections
import PhoneNumberKit
import MixinFoundation

final class BuyTokenInputAmountViewController: InputAmountViewController {
    
    private typealias Token = ValuableToken & OnChainToken
    
    @IBOutlet weak var payingSelectorView: CompactComboBoxView!
    @IBOutlet weak var receivingSelectorView: CompactComboBoxView!
    
    
    private let wallet: Wallet
    
    private(set) var amountIntent: AmountIntent = .byFiatMoney
    private(set) var tokenAmount: Decimal = 0
    private(set) var fiatMoneyAmount: Decimal = 0
    
    private weak var minimalAmountLabel: UILabel!
    
    private var currencies: [FiatCurrency] = []
    private var selectedCurrency: FiatCurrency
    private var fiatMoneyAmountRoudingHandler: NSDecimalNumberHandler?
    
    private var tokens: [any Token] = []
    private var selectedToken: (any Token)?
    private var tokenAmountRoundingHandler: NSDecimalNumberHandler?
    
    private var minimalAmounts: [String: MinimalAmount] = [:] // Key is currencyCode + assetID
    private var minimalAmount: MinimalAmount?
    
    private var tokenPrecision: Int16 {
        if let token = selectedToken {
            if let token = token as? Web3TokenItem {
                token.precision
            } else {
                MixinToken.internalPrecision
            }
        } else {
            0
        }
    }
    
    init(session: SignedInSession, wallet: Wallet) {
        self.wallet = wallet
        self.selectedCurrency = if let code = session.client.userDefaults.wallet[.lastBuyingCurrencyCode] {
            FiatCurrency(code: code, rates: session.client.userDefaults.global[.currencyRates])
        } else {
            .usd
        }
        let accumulator = DecimalAccumulator(precision: MixinToken.internalPrecision)
        super.init(session: session, accumulator: accumulator)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard is not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        title = R.string.localizable.buy()
        navigationItem.titleView = WalletIdentifyingNavigationTitleView(
            title: R.string.localizable.buy(),
            wallet: wallet
        )
        amountLabel.text = CurrencyFormatter.localizedString(
            from: Decimal(0),
            format: .precision,
            sign: .never,
            symbol: .custom(selectedCurrency.code)
        )
        insufficientBalanceLabel.isHidden = true
        
        let buyingPairView = R.nib.buyingPairView(withOwner: self) as! UIStackView
        accessoryStackView.addArrangedSubview(buyingPairView)
        buyingPairView.snp.makeConstraints { make in
            make.height.equalTo(44)
            if ScreenWidth.current <= .medium {
                buyingPairView.spacing = 10
                make.width.equalTo(view.safeAreaLayoutGuide).offset(-40)
            } else {
                buyingPairView.spacing = 23
                make.width.equalTo(view.safeAreaLayoutGuide).offset(-56)
            }
        }
        payingSelectorView.load(currency: selectedCurrency)
        payingSelectorView.accessoryView = .activityIndicator
        payingSelectorView.addTarget(
            self,
            action: #selector(selectPaying(_:)),
            for: .touchUpInside
        )
        receivingSelectorView.accessoryView = .activityIndicator
        receivingSelectorView.addTarget(
            self,
            action: #selector(selectReceiving(_:)),
            for: .touchUpInside
        )
        
        let minimalAmountLabel = UILabel()
        minimalAmountLabel.textColor = R.color.text_secondary()?.withAlphaComponent(0.9)
        minimalAmountLabel.font = .preferredFont(forTextStyle: .caption1)
        minimalAmountLabel.adjustsFontForContentSizeCategory = true
        minimalAmountLabel.text = "Minimum 10 USD"
        minimalAmountLabel.alpha = 0
        reviewButtonStackView.addArrangedSubview(minimalAmountLabel)
        self.minimalAmountLabel = minimalAmountLabel
        reviewButtonStackViewBottomConstraint.constant = ScreenHeight.current <= .medium ? 10 : 18
        
        Task { [weak self, session] in
            do {
                let id = session.client.userDefaults.wallet[.lastBuyingAssetID] ?? AssetID.tronUSDT
                guard let placeholder = try await session.client.tokenItem(assetID: id) else {
                    return
                }
                guard let self, self.selectedToken == nil else {
                    return
                }
                self.calculatedValueLabel.text = CurrencyFormatter.localizedString(
                    from: Decimal(0),
                    format: .precision,
                    sign: .never,
                    symbol: .custom(placeholder.symbol)
                )
                self.receivingSelectorView.load(token: placeholder)
            } catch {
                session.client.logs.reportWalletError(error, category: "BuyTokenInputAmountViewController")
            }
        }
        
        view.isUserInteractionEnabled = false
        reloadTradingPairs()
    }
    
    override func toggleAmountIntent(_ sender: Any) {
        let inputValue = self.accumulator.decimal
        var accumulator: DecimalAccumulator
        switch amountIntent {
        case .byToken:
            amountIntent = .byFiatMoney
            accumulator = DecimalAccumulator(precision: selectedCurrency.precision)
            accumulator.decimal = NSDecimalNumber(decimal: inputValue)
                .rounding(accordingToBehavior: fiatMoneyAmountRoudingHandler)
                .decimalValue
        case .byFiatMoney:
            amountIntent = .byToken
            accumulator = DecimalAccumulator(precision: tokenPrecision)
            accumulator.decimal = NSDecimalNumber(decimal: inputValue)
                .rounding(accordingToBehavior: tokenAmountRoundingHandler)
                .decimalValue
        }
        self.accumulator = accumulator
    }
    
    override func reloadViews(inputAmount: Decimal) {
        guard let token = selectedToken else {
            return
        }
        let price = token.decimalUSDPrice * selectedCurrency.decimalRate
        
        var inputAmountString = inputAmount.formatted(amountStyle)
        let isAmountGreaterThanMinimum: Bool
        switch amountIntent {
        case .byToken:
            tokenAmount = inputAmount
            fiatMoneyAmount = NSDecimalNumber(decimal: inputAmount * price)
                .rounding(accordingToBehavior: fiatMoneyAmountRoudingHandler)
                .decimalValue
            calculatedValueLabel.text = CurrencyFormatter.localizedString(
                from: fiatMoneyAmount,
                format: .fiatMoneyPrecision,
                sign: .never,
                symbol: .custom(selectedCurrency.code)
            )
            inputAmountString.append(" " + token.symbol)
            isAmountGreaterThanMinimum = if let minimum = minimalAmount?.token {
                inputAmount >= minimum
            } else {
                false
            }
        case .byFiatMoney:
            tokenAmount = NSDecimalNumber(decimal: inputAmount / price)
                .rounding(accordingToBehavior: tokenAmountRoundingHandler)
                .decimalValue
            fiatMoneyAmount = inputAmount
            calculatedValueLabel.text = CurrencyFormatter.localizedString(
                from: tokenAmount,
                format: .precision,
                sign: .never,
                symbol: .custom(token.symbol)
            )
            inputAmountString.append(" " + selectedCurrency.code)
            isAmountGreaterThanMinimum = if let minimum = minimalAmount?.fiatMoney {
                inputAmount >= minimum
            } else {
                false
            }
        }
        
        amountLabel.text = inputAmountString
        minimalAmountLabel.textColor = if inputAmount == 0 || isAmountGreaterThanMinimum {
            R.color.text_secondary()!.withAlphaComponent(0.9)
        } else {
            R.color.error_red()
        }
        reviewButton.isEnabled = isAmountGreaterThanMinimum
    }
    
    override func replaceAmount(_ amount: Decimal) {
        accumulator.decimal = amount
    }
    
    override func review(_ sender: Any) {
        switch wallet {
        case .privacy:
            if selectedCurrency.code == "CNY" {
                buyWithCard()
            } else {
                let selector = BuyTokenMethodSelectorViewController(session: session)
                selector.onSelected = { [weak self] method in
                    switch method {
                    case .card:
                        self?.buyWithCard()
                    case .bankTransfer:
                        self?.session.urlRouter.openApp(
                            userID: BotUserID.mixinCash,
                            action: .presentHomePage(additionalQueries: ["page": "add-cash-bank"])
                        )
                    }
                }
                present(selector, animated: true)
            }
        case .common:
            buyWithCard()
        case .safe:
            break
        }
    }
    
    @objc private func selectPaying(_ sender: Any) {
        let selector = CurrencySelectorViewController(
            currencies: currencies,
            selectedCurrencyCode: selectedCurrency.code
        ) { currency in
            self.selectedCurrency = currency
            self.updateWithSelectedCurrency(currency)
            self.payingSelectorView.accessoryView = .activityIndicator
            self.reloadMinimalAmount()
            self.dismiss(animated: true)
            self.session.client.userDefaults.wallet[.lastBuyingCurrencyCode] = currency.code
            EventReporting.report(event: .buyFiatSelect)
        }
        present(selector, animated: true, completion: nil)
    }
    
    @objc private func selectReceiving(_ sender: Any) {
        let selector = SimpleTokenSelectorViewController(
            tokens: tokens,
            selectedAssetID: selectedToken?.assetID
        )
        selector.onSelected = { token in
            self.selectedToken = token
            self.updateWithSelectedToken(token)
            self.receivingSelectorView.accessoryView = .activityIndicator
            self.reloadMinimalAmount()
            self.dismiss(animated: true)
            self.session.client.userDefaults.wallet[.lastBuyingAssetID] = token.assetID
            EventReporting.report(event: .buyTokenSelect)
        }
        present(selector, animated: true, completion: nil)
    }
    
    private func reloadTradingPairs() {
        Task { [weak self, session] in
            do {
                let profile = try await session.route.buy.profile()
                
                let context = await PhoneNumberContext(phone: session.client.account.phone)
                let rates = session.client.userDefaults.global[.currencyRates]
                let currencies = profile.currencies.compactMap { code in
                    FiatCurrency.all.contains(where: { $0.code == code }) ? FiatCurrency(code: code, rates: rates) : nil
                }
                let currency: FiatCurrency? = {
                    let code = session.client.userDefaults.wallet[.lastBuyingCurrencyCode]
                    ?? context.inferredCurrencyCode
                    ?? session.client.fiatCurrency.code
                    return currencies.first(where: { $0.code == code })
                    ?? currencies.first
                }()
                guard let currency else {
                    throw BuyingError.noAvailableCurrency
                }
                
                guard let allTokens = try await self?.tokens(assetIDs: profile.assetIDs) else {
                    return
                }
                let tokens = profile.assetIDs.compactMap { id in
                    allTokens[id]
                }
                let token: any Token
                if let id = session.client.userDefaults.wallet[.lastBuyingAssetID], let lastBuying = allTokens[id] {
                    token = lastBuying
                } else if let firstToken = tokens.first {
                    token = firstToken
                } else {
                    throw BuyingError.noAvailableAsset
                }
                guard let self else {
                    return
                }
                self.currencies = currencies
                self.selectedCurrency = currency
                self.updateWithSelectedCurrency(currency)
                self.tokens = tokens
                self.selectedToken = token
                self.updateWithSelectedToken(token)
                self.reloadMinimalAmount()
                self.view.isUserInteractionEnabled = true
            } catch {
                guard !MixinClientError.isLifecycleInterruption(error) else {
                    return
                }
                let worthRetrying = switch error {
                case let error as BotAPIError:
                    error.worthRetrying
                case let error as HTTPClient.HTTPClientError:
                    error.worthRetrying
                case let error as MixinClientError:
                    switch error {
                    case let .http(httpError):
                        httpError.worthRetrying
                    case let .messaging(.http(httpError)):
                        httpError.worthRetrying
                    default:
                        false
                    }
                default:
                    false
                }
                if worthRetrying {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                        self?.reloadTradingPairs()
                    }
                } else {
                    guard let self else {
                        return
                    }
                    let alert = UIAlertController(
                        title: "Buying not available",
                        message: error.localizedDescription,
                        preferredStyle: .alert
                    )
                    let ok = UIAlertAction(
                        title: R.string.localizable.ok(),
                        style: .default
                    ) { _ in
                        self.navigationController?.popViewController(animated: true)
                    }
                    alert.addAction(ok)
                    self.present(alert, animated: true)
                }
            }
        }
    }
    
    // Key is asset id
    private func tokens(assetIDs: [String]) async throws -> [String: any Token]  {
        var allTokens: [String: any Token]
        var missingAssetIDs = Set(assetIDs)
        switch wallet {
        case .privacy:
            let localItems = try await session.client.tokenItems(with: assetIDs).filter(\.isDisplayable)
            for item in localItems {
                missingAssetIDs.remove(item.assetID)
            }
            allTokens = localItems.reduce(into: [:]) { result, item in
                result[item.assetID] = item
            }
            
            if !missingAssetIDs.isEmpty {
                let remoteTokens = try await session.client.http.safeTokens(ids: missingAssetIDs)
                for token in remoteTokens where token.isDisplayable {
                    let chain = try await session.client.chains.fetch(id: token.chainID)
                    let item = MixinTokenItem(token: token, balance: "0", isHidden: false, chain: chain)
                    allTokens[item.assetID] = item
                }
            }
        case .common(let wallet):
            let walletID = wallet.walletID
            let localItems = try await session.web3Store.tokens.tokenItems(walletID: walletID, ids: assetIDs)
            for item in localItems {
                missingAssetIDs.remove(item.assetID)
            }
            allTokens = localItems.reduce(into: [:]) { result, item in
                result[item.assetID] = item
            }
            
            if !missingAssetIDs.isEmpty {
                let availableChainIDs = try await session.web3Store.addresses.chainIDs(walletID: walletID)
                let remoteTokens = try await session.client.http.safeTokens(ids: missingAssetIDs)
                for token in remoteTokens where availableChainIDs.contains(token.chainID) {
                    let web3Token = Web3Token(
                        walletID: walletID,
                        assetID: token.assetID,
                        chainID: token.chainID,
                        assetKey: token.assetKey,
                        kernelAssetID: token.kernelAssetID,
                        symbol: token.symbol,
                        name: token.name,
                        precision: token.precision,
                        iconURL: token.iconURL,
                        amount: "0",
                        usdPrice: token.usdPrice,
                        usdChange: token.usdChange,
                        level: Web3Reputation.Level.verified.rawValue,
                    )
                    let chain = try await session.web3Store.chains.chain(chainID: token.chainID)
                    let item = Web3TokenItem(token: web3Token, hidden: false, chain: chain)
                    allTokens[item.assetID] = item
                }
            }
        case .safe:
            allTokens = [:]
        }
        return allTokens
    }
    
    private func updateWithSelectedCurrency(_ currency: FiatCurrency) {
        payingSelectorView.load(currency: currency)
        fiatMoneyAmountRoudingHandler = NSDecimalNumberHandler(
            roundingMode: .plain,
            scale: currency.precision,
            raiseOnExactness: false,
            raiseOnOverflow: false,
            raiseOnUnderflow: false,
            raiseOnDivideByZero: false
        )
        switch amountIntent {
        case .byToken:
            replaceAmount(accumulator.decimal)
        case .byFiatMoney:
            let amount = self.accumulator.decimal
            var accumulator = DecimalAccumulator(precision: currency.precision)
            accumulator.decimal = amount
            self.accumulator = accumulator
        }
    }
    
    private func updateWithSelectedToken(_ token: any Token) {
        receivingSelectorView.load(token: token)
        tokenAmountRoundingHandler = NSDecimalNumberHandler(
            roundingMode: .plain,
            scale: tokenPrecision,
            raiseOnExactness: false,
            raiseOnOverflow: false,
            raiseOnUnderflow: false,
            raiseOnDivideByZero: false
        )
        switch amountIntent {
        case .byToken:
            let amount = self.accumulator.decimal
            var accumulator = DecimalAccumulator(precision: tokenPrecision)
            accumulator.decimal = amount
            self.accumulator = accumulator
        case .byFiatMoney:
            replaceAmount(accumulator.decimal)
        }
    }
    
    private func reloadMinimalAmount() {
        guard let token = selectedToken else {
            return
        }
        let currency = selectedCurrency
        let key = currency.code + token.assetID
        if let amount = minimalAmounts[key] {
            minimalAmount = amount
            payingSelectorView.accessoryView = .disclosure
            receivingSelectorView.accessoryView = .disclosure
            reloadViews(inputAmount: accumulator.decimal)
            updateMinimalLabel()
        } else {
            minimalAmount = nil
            minimalAmountLabel.alpha = 0
            Task { [weak self, session, tokenAmountRoundingHandler] in
                do {
                    let quote = try await session.route.buy.quote(currency: currency.code, assetID: token.assetID)
                    guard let self else {
                        return
                    }
                    let minimalTokenAmount = quote.minimum / currency.decimalRate / token.decimalUSDPrice
                    let minimalAmount = MinimalAmount(
                        token: NSDecimalNumber(decimal: minimalTokenAmount)
                            .rounding(accordingToBehavior: tokenAmountRoundingHandler)
                            .decimalValue,
                        fiatMoney: quote.minimum
                    )
                    self.minimalAmounts[key] = minimalAmount
                    if currency.code == self.selectedCurrency.code,
                       token.assetID == self.selectedToken?.assetID
                    {
                        self.minimalAmount = minimalAmount
                        self.payingSelectorView.accessoryView = .disclosure
                        self.receivingSelectorView.accessoryView = .disclosure
                        self.reloadViews(inputAmount: self.accumulator.decimal)
                        self.updateMinimalLabel()
                    }
                } catch {
                    guard !MixinClientError.isLifecycleInterruption(error) else {
                        return
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                        self?.reloadMinimalAmount()
                    }
                }
            }
        }
    }
    
    private func updateMinimalLabel() {
        guard let minimalAmount else {
            return
        }
        let limitation = CurrencyFormatter.localizedString(
            from: minimalAmount.fiatMoney,
            format: .fiatMoneyPrecision,
            sign: .never,
            symbol: .custom(selectedCurrency.code)
        )
        minimalAmountLabel.text = R.string.localizable.buying_limitation(limitation)
        minimalAmountLabel.alpha = 1
    }
    
    private func buyWithCard() {
        Task {
            let account = await session.client.account
            account.checkBuyTokenEligibility(session: session) {
                reviewOrder()
            } onVerificationNeeded: { popup in
                present(popup, animated: true)
            }
        }
    }
    
    private func reviewOrder() {
        guard let token = selectedToken else {
            return
        }
        guard let amount = NumberFormatter.enUSPOSIXDecimal.string(decimal: fiatMoneyAmount) else {
            return
        }
        EventReporting.report(event: .buyPreview)
        let currency = selectedCurrency.code
        reviewButton.isBusy = true
        Task { [weak self, session] in
            do {
                let destination: String
                if let token = token as? Web3TokenItem {
                    let address = try await session.web3Store.addresses.address(
                        walletID: token.walletID,
                        chainID: token.chainID
                    )
                    guard let address else {
                        throw BuyingError.unsupportedChain
                    }
                    destination = address.destination
                } else {
                    let entries = try await session.client.http.depositEntries(
                        assetID: token.assetID,
                        chainID: token.chainID,
                        amount: nil,
                    )
                    try await session.client.replaceDepositEntries(entries, chainID: token.chainID)
                    let primaryEntry = entries.first { entry in
                        entry.chainID == token.chainID && entry.isPrimary
                    }
                    guard let primaryEntry else {
                        throw BuyingError.unsupportedChain
                    }
                    destination = primaryEntry.destination
                }
                let account = await session.client.account
                let url = try await session.route.buy.rampURL(
                    amount: amount,
                    assetID: token.assetID,
                    currency: currency,
                    destination: destination,
                    phoneVerifiedAt: account.phoneVerifiedAt,
                    phone: account.phone,
                )
                guard let self else {
                    return
                }
                self.reviewButton.isBusy = false
                let buy = BuyTokenWebViewController(session: session, currencyCode: currency, tokenSymbol: token.symbol, url: url)
                self.present(buy, animated: true)
            } catch {
                guard let self else {
                    return
                }
                self.reviewButton.isBusy = false
                showAutoHiddenHud(style: .error, text: error.localizedDescription)
            }
        }
    }
    
}

extension BuyTokenInputAmountViewController {
    
    private enum BuyingError: Error {
        case noAvailableCurrency
        case noAvailableAsset
        case unsupportedChain
    }
    
    private struct MinimalAmount {
        let token: Decimal
        let fiatMoney: Decimal
    }
    
    private struct PhoneNumberContext {
        
        let regionCode: String?
        let inferredCurrencyCode: String?
        
        init(phone: String?) {
            let utility = PhoneNumberUtility()
            guard
                let phone,
                let number = try? utility.parse(phone),
                let regionCode = utility.getRegionCode(of: number)
            else {
                self.regionCode = nil
                self.inferredCurrencyCode = nil
                return
            }
            
            let currencyCode: String?
            switch regionCode {
            case "AE":
                currencyCode = "AED"
            case "AU":
                currencyCode = "AUD"
            case "CA":
                currencyCode = "CAD"
            case "CN":
                currencyCode = "CNY"
            case "IE", "FR", "DE", "AT", "BE", "BG", "CY",
                "HR", "EE", "FI", "GR", "IT", "LV", "LT",
                "LU", "MT", "NL", "PT", "SK", "SI", "ES":
                currencyCode = "EUR"
            case "GB":
                currencyCode = "GBP"
            case "HK":
                currencyCode = "HKD"
            case "ID":
                currencyCode = "IDR"
            case "JP":
                currencyCode = "JPY"
            case "KR":
                currencyCode = "KRW"
            case "MY":
                currencyCode = "MYR"
            case "PH":
                currencyCode = "PHP"
            case "SG":
                currencyCode = "SGD"
            case "TR":
                currencyCode = "TRY"
            case "TW":
                currencyCode = "TWD"
            case "US":
                currencyCode = "USD"
            case "VN":
                currencyCode = "VND"
            default:
                currencyCode = nil
            }
            
            self.regionCode = regionCode
            self.inferredCurrencyCode = currencyCode
        }
        
    }
    
}
