import UIKit
import MixinClient

final class AddWalletInputAddressViewController: AddWalletInputOnChainInfoViewController {
    
    private enum LoadAddressError: Error, LocalizedError {
        
        case invalidAddress
        case alreadyImported
        
        var errorDescription: String? {
            switch self {
            case .invalidAddress:
                R.string.localizable.invalid_format()
            case .alreadyImported:
                R.string.localizable.wallet_already_added()
            }
        }
        
    }
    
    private var address: CreateWatchWalletRequest.Address? {
        didSet {
            continueButton.isEnabled = address != nil
        }
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        title = R.string.localizable.add_watch_address()
        inputPlaceholderLabel.text = R.string.localizable.type_your_wallet_address()
        continueButton.configuration?.title = R.string.localizable.add()
    }
    
    override func continueToNext(_ sender: Any) {
        guard let address else {
            return
        }
        continueButton.isBusy = true
        Task {
            defer { continueButton.isBusy = false }
            do {
                let index = try await SequentialWalletNameGenerator.nextNameIndex(store: session.web3Store, category: .watch)
                let request = CreateWatchWalletRequest(
                    name: R.string.localizable.watch_wallet_index("\(index)"),
                    addresses: [address],
                )
                let response = try await session.route.web3.createWallet(request)
                try Task.checkCancellation()
                try await session.web3Store.wallets.save(
                    wallets: [response.wallet],
                    addresses: response.addresses,
                )
                let walletID = response.wallet.walletID
                session.managedTasks.submit(RefreshWeb3WalletTokenTask(walletID: walletID))
                session.managedTasks.submit(SyncWeb3TransactionTask(walletID: walletID))
                navigationController?.popToRootViewController(animated: true)
            } catch BotAPIError.response(.tooManyWallets) {
                let error = AddWalletErrorViewController(session: session, error: .tooManyWatchWallets)
                navigationController?.pushViewController(error, animated: true)
            } catch BotAPIError.response(.unsupportedWatchAddress) {
                let error = AddWalletErrorViewController(session: session, error: .unsupportedWatchAddress)
                error.onUseAnotherAddress = { [weak self] in
                    self?.inputTextView.text = ""
                    self?.detectInput()
                }
                navigationController?.pushViewController(error, animated: true)
            } catch {
                errorDescriptionLabel.text = error.localizedDescription
            }
        }
    }
    
    override func detectInput() {
        super.detectInput()
        let input = (inputTextView.text ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty, let importedAddresses else {
            address = nil
            errorDescriptionLabel.text = nil
            return
        }
        do {
            switch selectedChain.kind {
            case .bitcoin:
                if importedAddresses.contains(input) {
                    throw LoadAddressError.alreadyImported
                } else if Bitcoin.isValidAddress(address: input)  {
                    address = .init(destination: input, chainID: ChainID.bitcoin, path: nil)
                    errorDescriptionLabel.text = nil
                } else {
                    throw LoadAddressError.invalidAddress
                }
            case .pearl:
                if importedAddresses.contains(input) {
                    throw LoadAddressError.alreadyImported
                } else if Pearl.isValidAddress(address: input) {
                    address = .init(destination: input, chainID: ChainID.pearl, path: nil)
                    errorDescriptionLabel.text = nil
                } else {
                    throw LoadAddressError.invalidAddress
                }
            case .evm:
                guard input.hasPrefix("0x"), input.count == 42 else {
                    throw LoadAddressError.invalidAddress
                }
                guard let inputAddress = try? EVM.Address(input), !inputAddress.isZero else {
                    throw LoadAddressError.invalidAddress
                }
                let checksumAddress = inputAddress.checksumString
                if importedAddresses.contains(checksumAddress) {
                    throw LoadAddressError.alreadyImported
                }
                address = .init(destination: checksumAddress, chainID: ChainID.ethereum, path: nil)
                errorDescriptionLabel.text = nil
            case .solana:
                if importedAddresses.contains(input) {
                    throw LoadAddressError.alreadyImported
                } else if Solana.isValidPublicKey(string: input)  {
                    address = .init(destination: input, chainID: ChainID.solana, path: nil)
                    errorDescriptionLabel.text = nil
                } else {
                    throw LoadAddressError.invalidAddress
                }
            }
        } catch {
            address = nil
            errorDescriptionLabel.text = error.localizedDescription
        }
    }
    
}
