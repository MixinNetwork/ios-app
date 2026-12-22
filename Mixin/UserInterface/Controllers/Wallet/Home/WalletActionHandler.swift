import UIKit
import MixinServices

protocol WalletActionHandler: WalletOverviewCell.Delegate {
    var perpsAction: UIAction? { get }
    func buy()
    func receive()
}

extension WalletActionHandler {
    var perpsAction: UIAction? { nil }
}
