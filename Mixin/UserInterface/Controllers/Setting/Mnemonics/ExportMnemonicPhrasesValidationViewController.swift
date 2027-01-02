import UIKit
import MixinClient

final class ExportMnemonicPhrasesValidationViewController: ErrorReportingPINValidationViewController {
    
    private let session: SignedInSession
    
    init(session: SignedInSession) {
        self.session = session
        super.init()
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func continueAction(_ sender: Any) {
        isBusy = true
        let pin = pinField.text
        let client = session.client
        Task {
            do {
                let salt = try await session.tip.salt(pin: pin)
                let mnemonics = try MixinMnemonics(entropy: salt)
                let master = try MasterKey.key(from: mnemonics)
                let publicKey = master.publicKey.rawRepresentation.hexEncodedString()
                let signature = try master.signature(for: Data(client.userID.utf8)).hexEncodedString()
                let account = try await session.tip.encrypt(
                    pin: pin,
                    body: .exportPrivate(userID: client.userID),
                ) { encryptedPIN, _ in
                    try await client.http.exportSalt(
                        encryptedPIN: encryptedPIN,
                        publicKey: publicKey,
                        signature: signature,
                    )
                }
                try await client.updateAccount(account)
                let reveal = ViewMnemonicsViewController(mnemonics: mnemonics)
                navigationController?.pushViewController(replacingCurrent: reveal, animated: true)
            } catch {
                handle(error: error)
            }
        }
    }
    
}
