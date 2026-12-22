import Foundation

struct SwapRequest: Encodable {
    
    let walletId: String?
    let payer: String
    let inputMint: String
    let inputAmount: String
    let outputMint: String
    let slippage: Int
    let source: RouteTokenSource
    let payload: String?
    let withdrawalDestination: String?
    let referral: String?
    
    init(
        payer: String,
        walletId: String?,
        sendToken: SwapToken,
        sendAmount: Decimal,
        receiveToken: SwapToken,
        source: RouteTokenSource,
        slippage: Decimal,
        payload: String,
        withdrawalDestination: String?,
        referral: String?,
    ) {
        self.walletId = walletId
        self.payer = payer
        self.inputMint = sendToken.assetID
        self.inputAmount = sendAmount.formatted(
            sendToken.canonicalFormatStyle(source: source)
        )
        self.outputMint = receiveToken.assetID
        self.slippage = Slippage(decimal: slippage).integral
        self.source = source
        self.payload = payload
        self.withdrawalDestination = withdrawalDestination
        self.referral = referral
    }
    
}
