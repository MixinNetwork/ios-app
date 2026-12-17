import UIKit

final class AccountDeactivatedHintView: UIView {
    
    @IBOutlet weak var label: InsetLabel!
    
    override func awakeFromNib() {
        super.awakeFromNib()
        label.contentInset = UIEdgeInsets(top: 14, left: 12, bottom: 14, right: 12)
        label.setFont(
            scaledFor: .systemFont(ofSize: 13, weight: .medium),
            adjustForContentSize: true
        )
        label.layer.cornerRadius = 8
        label.layer.masksToBounds = true
        label.text = R.string.localizable.user_delete_hint()
    }
    
}
