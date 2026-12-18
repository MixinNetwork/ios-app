import UIKit

final class AddressInfoInputHeaderView: UIView {
    
    protocol Delegate: AnyObject {
        func addressInfoInputHeaderView(_ headerView: AddressInfoInputHeaderView, didUpdateContent content: String)
        func addressInfoInputHeaderViewWantsToScanContent(_ headerView: AddressInfoInputHeaderView)
    }
    
    @IBOutlet weak var contentStackView: UIStackView!
    @IBOutlet weak var textViewBackgroundView: UIView!
    @IBOutlet weak var textView: UITextView!
    @IBOutlet weak var placeholderLabel: UILabel!
    @IBOutlet weak var actionButton: UIButton!
    @IBOutlet weak var contentBottomConstraint: NSLayoutConstraint!
    @IBOutlet weak var contentTopConstraint: NSLayoutConstraint!
    
    weak var delegate: Delegate?
    
    var inputPlaceholder: String? {
        didSet {
            placeholderLabel.text = inputPlaceholder
        }
    }
    
    var trimmedContent: String {
        textView.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    
    private weak var tokenInfoView: AddressTokenSummaryView?
    private weak var networkSelectorView: NetworkSelectorView?
    
    override func awakeFromNib() {
        super.awakeFromNib()
        textViewBackgroundView.layer.cornerRadius = 8
        textViewBackgroundView.layer.masksToBounds = true
        textView.textContainerInset = .zero
        textView.textContainer.lineFragmentPadding = 0
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(textViewDidChange(_:)),
            name: UITextView.textDidChangeNotification,
            object: textView
        )
        updateActionButton()
    }
    
    func loadTokenSummaryView() -> AddressTokenSummaryView {
        networkSelectorView?.removeFromSuperview()
        if let tokenInfoView, tokenInfoView.superview != nil {
            return tokenInfoView
        }
        let summary = R.nib.addressTokenSummaryView(withOwner: nil)!
        contentStackView.insertArrangedSubview(summary, at: 0)
        tokenInfoView = summary
        return summary
    }
    
    func loadNetworkSelectorView() -> NetworkSelectorView {
        tokenInfoView?.removeFromSuperview()
        if let networkSelectorView, networkSelectorView.superview != nil {
            return networkSelectorView
        }
        let selector = NetworkSelectorView(frame: .zero)
        contentStackView.insertArrangedSubview(selector, at: 0)
        networkSelectorView = selector
        return selector
    }
    
    func setContent(_ content: String) {
        textView.text = content
        placeholderLabel.isHidden = !content.isEmpty
        updateActionButton()
        delegate?.addressInfoInputHeaderView(self, didUpdateContent: trimmedContent)
    }
    
    @objc private func textViewDidChange(_ notification: Notification) {
        placeholderLabel.isHidden = !textView.text.isEmpty
        updateActionButton()
        delegate?.addressInfoInputHeaderView(self, didUpdateContent: trimmedContent)
    }
    
    @objc private func clearInput(_ sender: Any) {
        setContent("")
    }
    
    @objc private func scanQRCode(_ sender: Any) {
        delegate?.addressInfoInputHeaderViewWantsToScanContent(self)
    }
    
    private func updateActionButton() {
        if textView.text.isEmpty {
            actionButton.setImage(R.image.explore.web3_send_scan(), for: .normal)
            actionButton.removeTarget(self, action: nil, for: .touchUpInside)
            actionButton.addTarget(self, action: #selector(scanQRCode(_:)), for: .touchUpInside)
        } else {
            actionButton.setImage(R.image.explore.web3_send_delete(), for: .normal)
            actionButton.removeTarget(self, action: nil, for: .touchUpInside)
            actionButton.addTarget(self, action: #selector(clearInput(_:)), for: .touchUpInside)
        }
    }
    
}
