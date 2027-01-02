import UIKit

protocol WalletActionHandler: WalletOverviewCell.Delegate {
    func buy()
    func receive()
}
