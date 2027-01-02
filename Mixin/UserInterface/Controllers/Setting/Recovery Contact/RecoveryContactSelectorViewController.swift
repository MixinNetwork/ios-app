import UIKit
import MixinClient

final class RecoveryContactSelectorViewController: UserItemPeerViewController<PeerCell> {
    
    private let session: SignedInSession
    private let pin: String
    
    private lazy var hud = Hud()
    
    init(session: SignedInSession, pin: String) {
        self.session = session
        self.pin = pin
        super.init(client: session.client)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        title = R.string.localizable.select_emergency_contact()
    }
    
    override func catalog(users: [UserItem]) -> (titles: [String], models: [UserItem]) {
        let contacts = users.filter { !$0.isBot }
        return ([], contacts)
    }
    
    override func configure(cell: PeerCell, at indexPath: IndexPath) {
        super.configure(cell: cell, at: indexPath)
        cell.peerInfoViewLeadingConstraint?.constant = 36
        if !isSearching {
            cell.peerInfoView.descriptionLabel.text = user(at: indexPath).identityNumber
            cell.peerInfoView.descriptionLabel.isHidden = false
        }
    }
    
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let identityNumber = user(at: indexPath).identityNumber
        let alert = UIAlertController(title: R.string.localizable.setting_emergency_set_message(identityNumber), message: nil, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: R.string.localizable.cancel(), style: .cancel, handler: nil))
        alert.addAction(UIAlertAction(title: R.string.localizable.confirm(), style: .default, handler: { (_) in
            self.setEmergencyContact(identityNumber: identityNumber)
        }))
        present(alert, animated: true, completion: nil)
    }

    private func setEmergencyContact(identityNumber: String) {
        guard navigationController != nil else {
            return
        }
        let hud = self.hud
        hud.show(style: .busy, text: "")
        Task { [weak self, client] in
            do {
                let response = try await client.http.createEmergencyContactVerification(identityNumber: identityNumber)
                hud.hide()
                guard let self else {
                    return
                }
                let controller = CreateRecoveryContactVerificationCodeViewController(
                    session: session,
                    pin: pin,
                    verificationID: response.id,
                    identityNumber: identityNumber,
                )
                navigationController?.pushViewController(controller, animated: true)
            } catch {
                guard !MixinClientError.isLifecycleInterruption(error) else {
                    hud.hide()
                    return
                }
                hud.set(style: .error, text: error.localizedDescription)
                hud.scheduleAutoHidden()
            }
        }
    }
    
}
