import UIKit
import MixinClient
import Combine

class InputOnChainInfoViewController: UIViewController {
    
    @IBOutlet weak var contentView: UIView!
    @IBOutlet weak var contentStackView: UIStackView!
    @IBOutlet weak var networkSelectorView: NetworkSelectorView!
    @IBOutlet weak var inputBackgroundView: UIView!
    @IBOutlet weak var inputTextView: UITextView!
    @IBOutlet weak var inputPlaceholderLabel: InsetLabel!
    @IBOutlet weak var deleteInputButton: UIButton!
    @IBOutlet weak var pasteInputButton: UIButton!
    @IBOutlet weak var scanInputButton: UIButton!
    @IBOutlet weak var errorDescriptionLabel: UILabel!
    @IBOutlet weak var continueButton: ConfigurationBasedBusyButton!
    
    let session: SignedInSession
    
    var selectedChain: Web3Chain = .ethereum {
        didSet {
            reloadViews(chain: selectedChain)
            detectInput()
        }
    }
    
    private weak var contentHeightConstraint: NSLayoutConstraint!
    
    private var inputChangeObserver: AnyCancellable?
    
    init(session: SignedInSession) {
        self.session = session
        let nib = R.nib.inputOnChainInfoView
        super.init(nibName: nib.name, bundle: nib.bundle)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        navigationItem.rightBarButtonItem = .customerService(
            target: self,
            action: #selector(presentCustomerService(_:))
        )
        
        let contentLayoutGuide = UILayoutGuide()
        view.addLayoutGuide(contentLayoutGuide)
        contentLayoutGuide.snp.makeConstraints { make in
            make.top.equalTo(view.safeAreaLayoutGuide.snp.top)
            make.leading.trailing.equalToSuperview()
            make.bottom.equalTo(view.keyboardLayoutGuide.snp.top)
        }
        contentHeightConstraint = contentView.heightAnchor.constraint(equalTo: contentLayoutGuide.heightAnchor, multiplier: 1)
        contentHeightConstraint.isActive = true
        
        inputBackgroundView.layer.cornerRadius = 8
        inputBackgroundView.layer.masksToBounds = true
        networkSelectorView.addTarget(self, action: #selector(selectNetwork(_:)), for: .touchUpInside)
        reloadViews(chain: selectedChain)
        inputTextView.textContainerInset = .zero
        inputTextView.textContainer.lineFragmentPadding = 0
        inputTextView.font = UIFontMetrics.default.scaledFont(
            for: .monospacedSystemFont(ofSize: 16, weight: .regular)
        )
        inputTextView.delegate = self
        inputChangeObserver = NotificationCenter.default
            .publisher(for: UITextView.textDidChangeNotification, object: inputTextView)
            .debounce(for: .seconds(0.5), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                self?.detectInput()
            }
        errorDescriptionLabel.setFont(scaledFor: .systemFont(ofSize: 14), adjustForContentSize: true)
        continueButton.titleLabel?.adjustsFontForContentSizeCategory = true
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(rearrangeInputButtons(_:)),
            name: UITextView.textDidChangeNotification,
            object: inputTextView
        )
    }
    
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(layoutContentByKeyboard(_:)),
            name: UIResponder.keyboardWillShowNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(layoutContentByKeyboard(_:)),
            name: UIResponder.keyboardWillHideNotification,
            object: nil
        )
    }
    
    @IBAction func deleteInput(_ sender: Any) {
        inputTextView.text = ""
        rearrangeInputButtons(sender)
        detectInput()
    }
    
    @IBAction func pasteInput(_ sender: Any) {
        inputTextView.text = UIPasteboard.general.string
        rearrangeInputButtons(sender)
        detectInput()
    }
    
    @IBAction func scanInput(_ sender: Any) {
        let scanner = QRCodeScannerViewController()
        scanner.delegate = self
        navigationController?.pushViewController(scanner, animated: true)
    }
    
    @IBAction func continueToNext(_ sender: Any) {
        
    }
    
    func reloadViews(chain: Web3Chain) {
        networkSelectorView.name = chain.name
    }
    
    func detectInput() {
        inputPlaceholderLabel.isHidden = !inputTextView.text.isEmpty
    }
    
    @objc private func presentCustomerService(_ sender: Any) {
        CustomerServiceViewController.invoke(session: session, reportingTags: ["source": "input_private_key"])
    }
    
    @objc private func selectNetwork(_ sender: Any) {
        let session = self.session
        let selectedChainID = selectedChain.chainID
        Task { [weak self] in
            let chains = (try? await session.web3Store.chains.chains(chainIDs: Web3Chain.all.map(\.chainID))) ?? [:]
            let networks = Web3Chain.all.map { chain in
                AddressBookNetwork(
                    chainID: chain.chainID,
                    name: chain.name,
                    chain: chains[chain.chainID],
                )
            }
            await MainActor.run {
                guard let self else {
                    return
                }
                let selector = AddressBookNetworkSelectorViewController(
                    networks: networks,
                    selectedChainID: selectedChainID,
                )
                selector.onSelect = { [weak self] network in
                    self?.dismiss(animated: true)
                    if let chain = Web3Chain.all.first(where: { $0.chainID == network.chainID }) {
                        self?.selectedChain = chain
                    }
                }
                self.present(selector, animated: true)
            }
        }
    }
    
    @objc private func rearrangeInputButtons(_ sender: Any) {
        if inputTextView.text.isEmpty {
            deleteInputButton.isHidden = true
            pasteInputButton.isHidden = false
            scanInputButton.isHidden = false
        } else {
            deleteInputButton.isHidden = false
            pasteInputButton.isHidden = true
            scanInputButton.isHidden = true
        }
    }
    
    @objc private func layoutContentByKeyboard(_ notification: Notification) {
        switch notification.name {
        case UIResponder.keyboardWillShowNotification:
            contentHeightConstraint.priority = .defaultHigh
        case UIResponder.keyboardWillHideNotification:
            contentHeightConstraint.priority = .defaultLow
        default:
            return
        }
        UIView.animate(
            withDuration: 0.5,
            delay: 0,
            options: .overdampedCurve,
            animations: view.layoutIfNeeded
        )
    }
    
}

extension InputOnChainInfoViewController: UITextViewDelegate {
    
    func textViewDidChange(_ textView: UITextView) {
        continueButton.isEnabled = false
        inputPlaceholderLabel.isHidden = !textView.text.isEmpty
    }
    
    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        if text == "\n" {
            textView.resignFirstResponder()
            return false
        } else {
            return true
        }
    }
    
}

extension InputOnChainInfoViewController: QRCodeScannerViewControllerDelegate {
    
    func qrCodeScannerViewController(_ controller: QRCodeScannerViewController, didScan string: String) {
        inputTextView.text = string
        rearrangeInputButtons(controller)
        detectInput()
    }
    
}
