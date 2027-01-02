import Foundation
import MixinClient
import MixinFoundation

protocol SwapQuotePeriodicRequesterDelegate: AnyObject {
    func swapQuotePeriodicRequesterWillUpdate(_ requester: SwapQuotePeriodicRequester)
    func swapQuotePeriodicRequester(_ requester: SwapQuotePeriodicRequester, didUpdate result: Result<SwapQuote, Error>)
    func swapQuotePeriodicRequester(_ requester: SwapQuotePeriodicRequester, didCountDown value: Int)
}

final class SwapQuotePeriodicRequester {
    
    enum RequestError: Error {
        case invalidResponseAmount(String)
    }
    
    enum ResponseError: Error {
        case invalidAmount(AmountRange)
    }
    
    let session: SignedInSession
    
    let refreshInterval = 10
    
    var countDownIncludesZero = true
    
    weak var delegate: SwapQuotePeriodicRequesterDelegate?
    
    private let request: QuoteRequest
    private let quoteDraft: SwapQuoteDraft
    
    private var isRunning = false
    private var nextQuoteCountDown = 0
    
    private var lastRequest: Task<Void, Never>?
    private weak var timer: Timer?
    
    private var opaquePointer: UnsafeMutableRawPointer {
        Unmanaged<SwapQuotePeriodicRequester>.passUnretained(self).toOpaque()
    }
    
    init(
        session: SignedInSession,
        sendToken: BalancedSwapToken,
        sendAmount: Decimal,
        receiveToken: SwapToken,
        slippage: Decimal,
        source: RouteTokenSource
    ) {
        self.session = session
        let amount = sendAmount.formatted(
            sendToken.canonicalFormatStyle(source: source)
        )
        self.request = QuoteRequest(
            inputMint: sendToken.assetID,
            outputMint: receiveToken.assetID,
            amount: amount,
            slippage: Slippage(decimal: slippage).integral,
            source: source
        )
        self.quoteDraft = SwapQuoteDraft(
            sendToken: sendToken,
            sendAmount: sendAmount,
            receiveToken: receiveToken
        )
    }
    
    func start(delay: TimeInterval) {
        guard !isRunning else {
            return
        }
        session.client.logs.general.debug(category: "SwapQuote", message: "\(opaquePointer) Start")
        isRunning = true
        lastRequest = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, self.isRunning, !Task.isCancelled else {
                return
            }
            self.requestQuote()
        }
    }
    
    func stop() {
        session.client.logs.general.info(category: "SwapQuote", message: "\(opaquePointer) Stop")
        isRunning = false
        lastRequest?.cancel()
        timer?.invalidate()
    }
    
}

extension SwapQuotePeriodicRequester {
    
    struct AmountRange {
        
        let minimum: Decimal?
        let maximum: Decimal?
        
        init(extra: JSONValue) {
            if case let .string(string) = extra.value(at: ["data", "min"]),
               let decimal = Decimal(string: string, locale: .enUSPOSIX)
            {
                self.minimum = decimal
            } else {
                self.minimum = nil
            }
            
            if case let .string(string) = extra.value(at: ["data", "max"]),
               let decimal = Decimal(string: string, locale: .enUSPOSIX)
            {
                self.maximum = decimal
            } else {
                self.maximum = nil
            }
        }
        
    }
    
    private func requestQuote() {
        timer?.invalidate()
        delegate?.swapQuotePeriodicRequesterWillUpdate(self)
        session.client.logs.general.debug(category: "SwapQuote", message: "\(opaquePointer) Request quote")
        lastRequest?.cancel()
        lastRequest = Task { @MainActor [weak self, session, request, quoteDraft] in
            do {
                let response = try await session.route.spot.quote(request: request)
                guard let self, isRunning, !Task.isCancelled else {
                    return
                }
                guard let receiveAmount = Decimal(string: response.outAmount, locale: .enUSPOSIX) else {
                    let error = RequestError.invalidResponseAmount(response.outAmount)
                    delegate?.swapQuotePeriodicRequester(self, didUpdate: .failure(error))
                    return
                }
                let quote = SwapQuote(
                    draft: quoteDraft,
                    receiveAmount: receiveAmount,
                    source: response.source,
                    payload: response.payload,
                )
                delegate?.swapQuotePeriodicRequester(self, didUpdate: .success(quote))
                scheduleCountDownTimer()
            } catch {
                guard let self, isRunning, !Task.isCancelled, !MixinClientError.isLifecycleInterruption(error) else {
                    return
                }
                if case let BotAPIError.response(response) = error, response == .invalidQuoteAmount, let extra = response.extra {
                    let error = ResponseError.invalidAmount(AmountRange(extra: extra))
                    delegate?.swapQuotePeriodicRequester(self, didUpdate: .failure(error))
                } else {
                    delegate?.swapQuotePeriodicRequester(self, didUpdate: .failure(error))
                }
            }
        }
    }
    
    private func scheduleCountDownTimer() {
        let lastCountDown = countDownIncludesZero ? -1 : 0
        let timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] (timer) in
            guard let self, self.isRunning else {
                timer.invalidate()
                return
            }
            let countDown = self.nextQuoteCountDown
            if countDown == lastCountDown {
                self.requestQuote()
            } else {
                self.delegate?.swapQuotePeriodicRequester(self, didCountDown: countDown)
                self.nextQuoteCountDown = countDown - 1
            }
        }
        self.timer = timer
        nextQuoteCountDown = refreshInterval + lastCountDown
        timer.fire()
    }
    
}
