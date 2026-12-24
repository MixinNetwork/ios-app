import UIKit
import MixinFoundation

final class UpdateViewController: UIViewController {
    
    @IBOutlet weak var descriptionLabel: UILabel!
    @IBOutlet weak var updateButton: UIButton!
    @IBOutlet weak var contactButton: UIButton!
    @IBOutlet weak var versionLabel: UILabel!
    
    private let logger: MixinLogger
    
    init(logger: MixinLogger) {
        self.logger = logger
        super.init(nibName: "UpdateView", bundle: nil)
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        logger.info(
            category: "UpdateViewController",
            message: "View did load",
        )
        navigationItem.rightBarButtonItem = .customerService(
            target: self,
            action: #selector(presentCustomerService(_:))
        )
        descriptionLabel.text = R.string.localizable.mixin_version_expired_description()
        updateButton.configuration?.attributedTitle = AttributedString(
            string: R.string.localizable.update(),
            scalingByFontSize: 16,
            weight: .medium
        )
        contactButton.configuration?.attributedTitle = AttributedString(
            string: R.string.localizable.wallet_home_contact_us(),
            scalingByFontSize: 16,
            weight: .medium
        )
        versionLabel.text = Bundle.main.fullVersion
        versionLabel.setFont(
            scaledFor: .systemFont(ofSize: 14),
            adjustForContentSize: true
        )
    }
    
    @IBAction func update(_ sender: Any) {
        UIApplication.shared.open(.mixinMessenger, options: [:], completionHandler: nil)
    }
    
    @IBAction func presentCustomerService(_ sender: Any) {
        let customerService = CustomerServiceViewController(
            environment: .login,
            presentLoginLogsOnLongPressingTitle: true,
            reportingTags: ["source": "update"],
        )
        present(customerService, animated: true)
    }
    
}
