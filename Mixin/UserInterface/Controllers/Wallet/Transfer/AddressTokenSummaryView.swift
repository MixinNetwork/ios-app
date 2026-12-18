import UIKit
import MixinServices

final class AddressTokenSummaryView: UIStackView {
    
    @IBOutlet private weak var tokenIconView: PlainTokenIconView!
    @IBOutlet private weak var tokenNameLabel: UILabel!
    @IBOutlet private weak var tokenChainLabel: InsetLabel!
    @IBOutlet private weak var tokenBalanceLabel: UILabel!
    
    override func awakeFromNib() {
        super.awakeFromNib()
        tokenChainLabel.contentInset = UIEdgeInsets(top: 1, left: 4, bottom: 1, right: 4)
        tokenChainLabel.layer.cornerRadius = 4
        tokenChainLabel.layer.masksToBounds = true
    }
    
    func load(token: any OnChainToken & ValuableToken) {
        tokenIconView.setIcon(token: token)
        tokenNameLabel.text = token.name
        if let tag = token.chainTag {
            tokenChainLabel.text = tag
            tokenChainLabel.isHidden = false
        } else {
            tokenChainLabel.isHidden = true
        }
        tokenBalanceLabel.text = R.string.localizable.balance_abbreviation(token.localizedBalanceWithSymbol)
    }
    
    func load(web3Token token: Web3Token) {
        tokenIconView.setIcon(token: token)
        tokenNameLabel.text = token.name
        tokenChainLabel.isHidden = true
        tokenBalanceLabel.text = R.string.localizable.balance_abbreviation(token.localizedBalanceWithSymbol)
    }
    
}
