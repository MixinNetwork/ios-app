import UIKit
import MixinClient

struct AssetSearchResult {
    
    let asset: MixinTokenItem
    let attributedSymbol: NSAttributedString?
    
    init(asset: MixinTokenItem, keyword: String) {
        self.asset = asset
        let range = (asset.symbol as NSString).range(of: keyword, options: .caseInsensitive)
        if range.location != NSNotFound {
            let text = NSMutableAttributedString(string: asset.symbol, attributes: AssetCell.symbolAttributes)
            text.addAttribute(.foregroundColor, value: UIColor.highlightedText, range: range)
            self.attributedSymbol = text
        } else {
            self.attributedSymbol = nil
        }
    }
    
}
