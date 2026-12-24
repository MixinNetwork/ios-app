import UIKit
import MixinClient

class AddPeopleViewController: KeyboardBasedLayoutViewController {
    
    @IBOutlet weak var searchBoxView: SearchBoxView!
    @IBOutlet weak var myIdLabel: UILabel!
    @IBOutlet weak var searchButton: RoundedButton!
    
    @IBOutlet weak var keyboardPlaceholderHeightConstraint: NSLayoutConstraint!
    
    private let session: SignedInSession
    private let legalKeywordCharactersSet = Set("+0123456789")
    
    private var client: MixinClient {
        session.client
    }
    
    private var keywordTextField: UITextField {
        return searchBoxView.textField
    }
    
    private var keyword: String {
        return keywordTextField.text ?? ""
    }
    
    init(session: SignedInSession) {
        self.session = session
        let nib = R.nib.addPeopleView
        super.init(nibName: nib.name, bundle: nib.bundle)
        extendedLayoutIncludesOpaqueBars = true
    }
    
    required init?(coder: NSCoder) {
        fatalError("Use init(session:)")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        title = R.string.localizable.search_contacts()
        myIdLabel.text = R.string.localizable.my_mixin_id(client.identityNumber)
        searchButton.isEnabled = false
        keywordTextField.keyboardType = .phonePad
        keywordTextField.placeholder = R.string.localizable.mixin_id_or_phone()
        keywordTextField.addTarget(self, action: #selector(checkKeywordAction), for: .editingChanged)
        keywordTextField.becomeFirstResponder()
    }
    
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if !keywordTextField.isFirstResponder {
            keywordTextField.becomeFirstResponder()
        }
    }
    
    override func layout(for keyboardFrame: CGRect) {
        keyboardPlaceholderHeightConstraint.constant = view.frame.height - keyboardFrame.origin.y
        view.layoutIfNeeded()
    }
    
    @objc func checkKeywordAction(_ sender: Any) {
        let filteredKeyword = String(keyword.filter(legalKeywordCharactersSet.contains))
        keywordTextField.text = filteredKeyword
        searchButton.isEnabled = isLegalKeyword(filteredKeyword)
    }
    
    @IBAction func searchAction(_ sender: Any) {
        searchButton.isBusy = true
        Task { [weak self, session, keyword] in
            let client = session.client
            defer {
                self?.searchButton.isBusy = false
            }
            do {
                let user = try await client.http.searchUser(keyword: keyword)
                try await client.users.upsertProfiles([user])
                guard let userItem = try await client.users.fetchItem(id: user.userID), let self else {
                    return
                }
                let vc = UserProfileViewController(session: session, user: userItem)
                vc.updateUserFromRemoteAfterReloaded = false
                self.present(vc, animated: true, completion: nil)
            } catch HTTPClient.HTTPClientError.response(.notFound) {
                showAutoHiddenHud(style: .error, text: R.string.localizable.user_not_found())
            } catch {
                showAutoHiddenHud(style: .error, text: error.localizedDescription)
            }
        }
    }
    
    private func isLegalKeyword(_ keyword: String) -> Bool {
        guard keyword.count >= 4 else {
            return false
        }
        if keyword.hasPrefix("+") {
            return PhoneNumberValidator.global.isValid(keyword)
        } else {
            return true
        }
    }
    
}
