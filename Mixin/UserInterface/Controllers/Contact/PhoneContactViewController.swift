import UIKit
import MessageUI
import MixinClient

class PhoneContactViewController: PeerViewController<[PhoneContact], PhoneContactCell, PhoneContactSearchResult> {
    
    private var initialContacts: [PhoneContact]?
    
    init(client: MixinClient, initialContacts: [PhoneContact]?) {
        self.initialContacts = initialContacts
        super.init(client: client)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        title = R.string.localizable.add_by_phone_contacts()
        tableView.allowsSelection = false
        searchBoxView.textField.placeholder = R.string.localizable.name_or_phone_number()
    }
    
    override func initData() {
        let initialContacts = self.initialContacts
        self.initialContacts = nil
        Task { [weak self, client] in
            do {
                let users = try await client.users.fetchContacts()
                let numbers = Set(users.filter { $0.appID == nil && !$0.isBot }.compactMap(\.phone))
                let phoneContacts: [PhoneContact]
                if let initialContacts {
                    phoneContacts = initialContacts
                } else {
                    phoneContacts = try await PhoneContact.fetchAll()
                }
                guard let self else {
                    return
                }
                self.initDataOperation.addExecutionBlock { [weak self] in
                    let contacts = phoneContacts.filter { !numbers.contains($0.phoneNumber) }
                    let (titles, groups) = UILocalizedIndexedCollation.current().catalog(
                        contacts,
                        usingSelector: #selector(getter: PhoneContact.fullName),
                    )
                    DispatchQueue.main.async {
                        guard let self else {
                            return
                        }
                        self.sectionTitles = titles
                        self.models = groups
                        if let keyword = self.searchingKeyword {
                            self.search(keyword: keyword)
                        } else {
                            self.tableView.reloadData()
                            self.tableView.checkEmpty(
                                dataCount: groups.count,
                                text: R.string.localizable.no_contacts(),
                                photo: R.image.emptyIndicator.ic_data()!,
                            )
                        }
                    }
                }
                self.queue.addOperation(self.initDataOperation)
                if initialContacts == nil, phoneContacts.isEmpty, client.userDefaults.user[.autoUploadsContacts] {
                    try await client.http.uploadContacts([])
                }
            } catch {
                showAutoHiddenHud(style: .error, text: error.localizedDescription)
            }
        }
    }
    
    override func search(keyword: String) {
        queue.operations
            .filter({ $0 != initDataOperation })
            .forEach({ $0.cancel() })
        let op = BlockOperation()
        let users = self.models
        op.addExecutionBlock { [unowned op, weak self] in
            guard self != nil, !op.isCancelled else {
                return
            }
            let searchResult = users.flatMap({ $0 })
                .filter({ $0.matches(lowercasedKeyword: keyword) })
                .map({ PhoneContactSearchResult(contact: $0, keyword: keyword) })
            DispatchQueue.main.sync {
                guard let self = self, !op.isCancelled else {
                    return
                }
                self.searchingKeyword = keyword
                self.searchResults = [searchResult]
                self.tableView.reloadData()
                self.reloadTableViewSelections()
            }
        }
        queue.addOperation(op)
    }
    
    override func configure(cell: PhoneContactCell, at indexPath: IndexPath) {
        super.configure(cell: cell, at: indexPath)
        cell.delegate = self
        if isSearching {
            let result = searchResults[indexPath.section][indexPath.row]
            cell.render(result: result)
        } else {
            let contact = models[indexPath.section][indexPath.row]
            cell.render(phoneContact: contact)
        }
    }
    
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        isSearching ? searchResults[section].count : models[section].count
    }
    
    override func numberOfSections(in tableView: UITableView) -> Int {
        isSearching ? 1 : sectionTitles.count
    }
    
    override func sectionIndexTitles(for tableView: UITableView) -> [String]? {
        isSearching ? nil : sectionTitles
    }
    
}

extension PhoneContactViewController: PhoneContactCellDelegate {
    
    func phoneContactCellDidSelectInvite(_ cell: PhoneContactCell) {
        if MFMessageComposeViewController.canSendText() {
            guard let indexPath = tableView.indexPath(for: cell) else {
                return
            }
            let phoneContact: PhoneContact
            if isSearching {
                phoneContact = searchResults[indexPath.section][indexPath.row].contact
            } else {
                phoneContact = models[indexPath.section][indexPath.row]
            }
            let controller = MFMessageComposeViewController()
            controller.body = R.string.localizable.contact_invite_content()
            controller.recipients = [phoneContact.phoneNumber]
            controller.messageComposeDelegate = self
            present(controller, animated: true, completion: nil)
        } else {
            let controller = UIActivityViewController(activityItems: [R.string.localizable.contact_invite_content()],
                                                      applicationActivities: nil)
            present(controller, animated: true, completion: nil)
        }
    }
    
}

extension PhoneContactViewController: MFMessageComposeViewControllerDelegate {
    
    func messageComposeViewController(_ controller: MFMessageComposeViewController, didFinishWith result: MessageComposeResult) {
        controller.dismiss(animated: true, completion: nil)
    }
    
}
