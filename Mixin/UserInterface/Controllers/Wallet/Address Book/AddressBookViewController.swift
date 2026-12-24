import UIKit
import MixinClient

final class AddressBookViewController: UIViewController {
    
    enum Intent {
        // Browse addresses of all networks, view details or add new ones
        case manage
        // Select an address for sending the token, adding with the token's network only
        case pickUp(token: any ValuableToken & OnChainToken, onSelect: (Address) -> Void)
    }
    
    private let session: SignedInSession
    private let intent: Intent
    
    private weak var searchBoxView: SearchBoxView!
    private weak var networkFilterView: AddressBookNetworkFilterView!
    private weak var collectionView: UICollectionView!
    
    private var networks: [AddressBookNetwork] = []
    private var selectedChainIDs: [String]
    private var addresses: [AddressItem] = []
    private var filteredAddresses: [AddressItem] = []
    
    private var selectedNetworks: [AddressBookNetwork] {
        selectedChainIDs.compactMap { chainID in
            networks.first { $0.chainID == chainID }
        }
    }
    
    init(session: SignedInSession, intent: Intent) {
        self.session = session
        self.intent = intent
        switch intent {
        case .manage:
            self.selectedChainIDs = []
        case let .pickUp(token, _):
            self.selectedChainIDs = [token.chainID]
        }
        super.init(nibName: nil, bundle: nil)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    deinit {
        NotificationCenter.default.removeObserver(self)
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = R.color.background_secondary()
        
        let searchWrapperView = UIView()
        view.addSubview(searchWrapperView)
        searchWrapperView.snp.makeConstraints { make in
            make.top.leading.trailing.equalToSuperview()
            make.height.equalTo(70)
        }
        let searchBoxView = SearchBoxView()
        searchBoxView.contentView.backgroundColor = R.color.background()
        searchBoxView.textField.placeholder = R.string.localizable.search_placeholder_address()
        searchBoxView.textField.addTarget(self, action: #selector(reloadFilteredAddresses), for: .editingChanged)
        searchWrapperView.addSubview(searchBoxView)
        searchBoxView.snp.makeConstraints { make in
            make.leading.equalToSuperview().offset(20)
            make.centerY.equalToSuperview()
            make.height.equalTo(40)
        }
        var cancelConfiguration: UIButton.Configuration = .plain()
        cancelConfiguration.baseForegroundColor = R.color.theme()
        cancelConfiguration.attributedTitle = AttributedString(
            R.string.localizable.cancel(),
            attributes: AttributeContainer([.font: UIFont.preferredFont(forTextStyle: .callout)])
        )
        cancelConfiguration.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20)
        let cancelButton = UIButton(configuration: cancelConfiguration)
        cancelButton.addTarget(self, action: #selector(close(_:)), for: .touchUpInside)
        searchWrapperView.addSubview(cancelButton)
        cancelButton.snp.makeConstraints { make in
            make.leading.equalTo(searchBoxView.snp.trailing)
            make.trailing.centerY.equalToSuperview()
            make.height.greaterThanOrEqualTo(44)
        }
        cancelButton.setContentHuggingPriority(.required, for: .horizontal)
        cancelButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        
        let networkFilterView = AddressBookNetworkFilterView()
        view.addSubview(networkFilterView)
        networkFilterView.snp.makeConstraints { make in
            make.top.equalTo(searchWrapperView.snp.bottom)
            make.leading.equalToSuperview().offset(20)
            make.trailing.lessThanOrEqualToSuperview().offset(-20)
        }
        networkFilterView.button.showsMenuAsPrimaryAction = false
        switch intent {
        case .manage:
            networkFilterView.button.addTarget(self, action: #selector(pickNetworks(_:)), for: .touchUpInside)
        case .pickUp:
            // Only addresses on the network of the sending token are selectable
            networkFilterView.button.isEnabled = false
            networkFilterView.dropdownImageView.isHidden = true
        }
        
        let addButton = UIButton(configuration: {
            var config: UIButton.Configuration = .filled()
            config.baseForegroundColor = .white
            config.baseBackgroundColor = R.color.theme()
            config.cornerStyle = .capsule
            config.attributedTitle = AttributedString(
                string: R.string.localizable.add_address(),
                textStyle: .callout
            )
            config.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 24, bottom: 12, trailing: 24)
            return config
        }())
        addButton.titleLabel?.adjustsFontForContentSizeCategory = true
        addButton.addTarget(self, action: #selector(addAddress(_:)), for: .touchUpInside)
        view.addSubview(addButton)
        addButton.snp.makeConstraints { make in
            make.centerX.equalToSuperview()
            make.bottom.equalTo(view.safeAreaLayoutGuide).offset(-20)
        }
        
        var listConfiguration = UICollectionLayoutListConfiguration(appearance: .plain)
        listConfiguration.backgroundColor = .clear
        listConfiguration.showsSeparators = false
        listConfiguration.trailingSwipeActionsConfigurationProvider = { [weak self] indexPath in
            self?.deleteAddressConfiguration(at: indexPath)
        }
        let layout = UICollectionViewCompositionalLayout { _, environment in
            let section = NSCollectionLayoutSection.list(using: listConfiguration, layoutEnvironment: environment)
            section.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 20, bottom: 10, trailing: 20)
            section.interGroupSpacing = 10
            return section
        }
        let collectionView = UICollectionView(frame: view.bounds, collectionViewLayout: layout)
        collectionView.backgroundColor = .clear
        collectionView.alwaysBounceVertical = true
        collectionView.keyboardDismissMode = .onDrag
        collectionView.register(AddressBookCell.self, forCellWithReuseIdentifier: AddressBookCell.reuseIdentifier)
        collectionView.dataSource = self
        collectionView.delegate = self
        view.addSubview(collectionView)
        collectionView.snp.makeConstraints { make in
            make.top.equalTo(networkFilterView.snp.bottom).offset(6)
            make.leading.trailing.equalToSuperview()
            make.bottom.equalTo(addButton.snp.top).offset(-16)
        }
        
        self.searchBoxView = searchBoxView
        self.networkFilterView = networkFilterView
        self.collectionView = collectionView
        
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(reloadLocalAddresses),
            name: UserStore.Addresses.didChangeNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(reloadLocalAddresses),
            name: UserStore.Chains.didChangeNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(reloadLocalAddresses),
            name: Web3Store.Addresses.addressDidChangeNotification,
            object: nil
        )
        reloadLocalAddresses()
        let tokenChainID: String? = switch intent {
        case .manage:
            nil
        case let .pickUp(token, _):
            token.chainID
        }
        let session = self.session
        Task {
            let syncingChainIDs: [String]
            if let tokenChainID {
                syncingChainIDs = [tokenChainID]
            } else {
                let rawValue = session.client.userDefaults.wallet[.lastSelectedWalletRawValue]
                if case let .common(walletID) = Wallet.Identifier(rawValue: rawValue),
                   let wallet = try? await session.web3Store.wallets.wallet(id: walletID)
                {
                    switch wallet.category.knownCase {
                    case .importedPrivateKey, .watchAddress:
                        let existingChainIDs = (try? await session.web3Store.addresses.chainIDs(walletID: walletID)) ?? []
                        if existingChainIDs.isEmpty {
                            do {
                                let addresses = try await session.route.web3.addresses(walletID: walletID)
                                try await session.web3Store.addresses.save(addresses: addresses)
                            } catch {
                                session.client.logs.general.error(category: "AddressBook", message: "Failed to sync wallet addresses: \(error)")
                            }
                        }
                    case .classic, .importedMnemonic, .none:
                        break
                    }
                }
                // Networks follow all chains, cached ones might be incomplete
                do {
                    let chains = try await session.client.http.walletChains()
                    try await session.client.userStore { store in
                        try await store.chains.save(chains)
                    }
                    try await session.web3Store.chains.save(chains)
                } catch {
                    session.client.logs.general.error(category: "AddressBook", message: "Failed to refresh chains: \(error)")
                }
                let allChains = (try? await session.client.userStore { try await $0.chains.fetchAll() }) ?? [:]
                let supportedChainIDs = await AddressBookNetwork.currentWalletChainIDs(session: session)
                syncingChainIDs = AddressBookNetwork.all(
                    chains: allChains,
                    supportedChainIDs: supportedChainIDs,
                ).map(\.chainID)
            }
            for chainID in syncingChainIDs {
                if let addresses = try? await session.client.http.withdrawalAddresses(chainID: chainID) {
                    try? await session.client.userStore { store in
                        try await store.saveWithdrawalAddresses(addresses)
                    }
                }
            }
        }
    }
    
    @objc private func close(_ sender: Any) {
        presentingViewController?.dismiss(animated: true)
    }
    
    @objc private func pickNetworks(_ sender: Any) {
        searchBoxView.textField.resignFirstResponder()
        let picker = AddressBookNetworkFilterPickerViewController(
            networks: networks,
            selectedNetworks: selectedNetworks
        )
        picker.onApply = { [weak self] networks in
            guard let self else {
                return
            }
            self.selectedChainIDs = networks.map(\.chainID)
            self.networkFilterView.reloadData(networks: networks)
            self.reloadFilteredAddresses()
        }
        present(picker, animated: true)
    }
    
    @objc private func addAddress(_ sender: Any) {
        searchBoxView.textField.resignFirstResponder()
        let session = self.session
        let intent = self.intent
        let presenter = presentingViewController
        let onFinish: () -> Void = { [weak presenter] in
            guard let presenter else {
                return
            }
            let book = AddressBookViewController(session: session, intent: intent)
            presenter.present(book, animated: true)
        }
        switch intent {
        case .manage:
            let networks = self.networks
            guard let network = AddressBookNetwork.defaultNetwork(
                selectedChainIDs: Set(selectedChainIDs),
                networks: networks
            ) else {
                return
            }
            presenter?.dismiss(animated: true) {
                // The native asset of a chain shares the chain's ID
                AddressBookTokenLoader.load(session: session, assetID: network.chainID, chain: network.chain) { token in
                    let input: AddressInfoInputViewController = .newAddress(
                        session: session,
                        token: token,
                        switchableNetworks: networks,
                        onFinish: onFinish,
                    )
                    UIApplication.shared.homeNavigationController?.pushViewController(input, animated: true)
                }
            }
        case let .pickUp(token, _):
            presenter?.dismiss(animated: true) {
                let input: AddressInfoInputViewController = .newAddress(
                    session: session,
                    token: token,
                    switchableNetworks: [],
                    onFinish: onFinish,
                )
                UIApplication.shared.homeNavigationController?.pushViewController(input, animated: true)
            }
        }
    }
    
    @objc private func reloadLocalAddresses() {
        // Sending tokens limits the network already, others follow the current wallet
        let usesCurrentWalletChains = switch intent {
        case .manage:
            true
        case .pickUp:
            false
        }
        let session = self.session
        Task { [weak self] in
            let supportedChainIDs = usesCurrentWalletChains
                ? await AddressBookNetwork.currentWalletChainIDs(session: session)
                : nil
            let allAddresses = (try? await session.client.userStore { try await $0.withdrawalAddressItems() }) ?? []
            let addresses = allAddresses.filter { address in
                (supportedChainIDs?.contains(address.chainId) ?? true)
            }
            let allChains = (try? await session.client.userStore { try await $0.chains.fetchAll() }) ?? [:]
            let networks = AddressBookNetwork.all(
                chains: allChains,
                supportedChainIDs: supportedChainIDs,
            )
            await MainActor.run {
                guard let self else {
                    return
                }
                self.addresses = addresses
                self.networks = networks
                self.networkFilterView.reloadData(networks: self.selectedNetworks)
                self.reloadFilteredAddresses()
            }
        }
    }
    
    @objc private func reloadFilteredAddresses() {
        let chainIDs = Set(selectedChainIDs)
        let keyword = searchBoxView.trimmedLowercaseText
        filteredAddresses = addresses.filter { address in
            (chainIDs.isEmpty || chainIDs.contains(address.chainId))
            && (keyword.isEmpty || address.matches(lowercasedKeyword: keyword))
        }
        collectionView.reloadData()
        collectionView.checkEmpty(
            dataCount: filteredAddresses.count,
            text: keyword.isEmpty ? R.string.localizable.no_records() : R.string.localizable.no_records_found(),
            photo: R.image.emptyIndicator.ic_data()!
        )
    }
    
    private func deleteAddressConfiguration(at indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        guard filteredAddresses.indices.contains(indexPath.item) else {
            return nil
        }
        let address = filteredAddresses[indexPath.item]
        let delete = UIContextualAction(
            style: .destructive,
            title: R.string.localizable.delete()
        ) { [weak self] (_, _, completionHandler) in
            guard let self else {
                completionHandler(false)
                return
            }
            self.searchBoxView.textField.resignFirstResponder()
            let presentPreview = { [weak self, session] (token: any OnChainToken) in
                let preview = EditAddressPreviewViewController(
                    session: session,
                    token: token,
                    label: address.label,
                    destination: address.destination,
                    tag: address.tag,
                    action: .delete(id: address.addressId),
                )
                self?.present(preview, animated: true)
            }
            switch self.intent {
            case .manage:
                let network = self.networks.first { $0.chainID == address.chainId }
                AddressBookTokenLoader.load(
                    session: self.session,
                    assetID: address.assetId,
                    chain: network?.chain,
                    completion: presentPreview
                )
            case let .pickUp(token, _):
                presentPreview(token)
            }
            completionHandler(true)
        }
        return UISwipeActionsConfiguration(actions: [delete])
    }
    
}

extension AddressBookViewController: UICollectionViewDataSource {
    
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        filteredAddresses.count
    }
    
    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: AddressBookCell.reuseIdentifier,
            for: indexPath,
        ) as! AddressBookCell
        let address = filteredAddresses[indexPath.item]
        cell.load(address: address, network: networks.first { $0.chainID == address.chainId })
        return cell
    }
    
}

extension AddressBookViewController: UICollectionViewDelegate {
    
    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        let address = filteredAddresses[indexPath.item]
        switch intent {
        case .manage:
            let network = networks.first { $0.chainID == address.chainId }
            presentingViewController?.dismiss(animated: true) {
                let detail = AddressViewController(session: self.session, address: address, network: network)
                UIApplication.shared.homeNavigationController?.pushViewController(detail, animated: true)
            }
        case let .pickUp(_, onSelect):
            onSelect(address)
        }
    }
    
}
