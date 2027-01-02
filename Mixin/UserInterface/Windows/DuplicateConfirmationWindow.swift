import Foundation
import MixinClient

class DuplicateConfirmationWindow: AssetConfirmationWindow {
    
    enum Operation {
        case transfer(UserItem)
        case withdraw(WithdrawableAddress)
    }
    
    static func instance() -> DuplicateConfirmationWindow {
        return Bundle.main.loadNibNamed("DuplicateConfirmationWindow", owner: nil, options: nil)?.first as! DuplicateConfirmationWindow
    }
    
    func render(
        traceCreatedAt: String,
        asset: AssetItem,
        action: PayWindow.PinAction,
        amount: String,
        memo: String,
        fiatMoneyAmount: String?,
        currency: FiatCurrency,
        completion: @escaping CompletionHandler,
    ) -> BottomSheetView {
        let result = super.render(
            asset: asset,
            amount: amount,
            memo: memo,
            fiatMoneyAmount: fiatMoneyAmount,
            currency: currency,
            completion: completion,
        )
        switch action {
        case let .transfer(_, user, _, _):
            titleLabel.text = R.string.localizable.duplicate_transfer_confirmation()
            tipsLabel.text = R.string.localizable.wallet_transfer_recent_tip((Date(rfc3339: traceCreatedAt) ?? Date()).simpleTimeAgo(), user.fullName, amountLabel.text ?? "")
        default:
            break
        }
        return result
    }
    
    func render(
        token: MixinTokenItem,
        operation: Operation,
        amount: Decimal,
        fiatMoneyAmount: Decimal,
        currency: FiatCurrency,
        memo: String,
        traceCreatedAt: Date,
        completion: @escaping CompletionHandler,
    ) -> BottomSheetView {
        super.render(
            token: token,
            tokenAmount: amount,
            fiatMoneyAmount: fiatMoneyAmount,
            currency: currency,
            memo: memo,
            completion: completion,
        )
        switch operation {
        case let .transfer(opponent):
            titleLabel.text = R.string.localizable.duplicate_transfer_confirmation()
            tipsLabel.text = R.string.localizable.wallet_transfer_recent_tip(traceCreatedAt.simpleTimeAgo(), opponent.fullName, amountLabel.text ?? "")
        case let .withdraw(address):
            titleLabel.text = R.string.localizable.duplicate_transfer_confirmation()
            tipsLabel.text = R.string.localizable.wallet_withdrawal_recent_tip(traceCreatedAt.simpleTimeAgo(), address.compactRepresentation, amountLabel.text ?? "")
        }
        return self
    }
    
}
