import UIKit
import MixinClient

class AddWalletInputOnChainInfoViewController: InputOnChainInfoViewController {
    
    private(set) var importedAddresses: Set<String>?
    
    override func viewDidLoad() {
        super.viewDidLoad()
        Task { [session] in
            do {
                self.importedAddresses = try await session.web3Store.addresses.allDestinations()
                self.detectInput()
            } catch {
                session.client.logs.reportWalletError(error, category: "AddWalletInputOnChainInfoViewController")
            }
        }
    }
    
}
