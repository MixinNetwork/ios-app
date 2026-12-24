import Foundation
import MixinClient

struct AddressBookNetwork {
    let chainID: String
    let name: String
    let chain: Chain?    
}

extension AddressBookNetwork {
    
    private static let pinned: [(chainID: String, name: String)] = [
        (ChainID.bitcoin, "Bitcoin"),
        (ChainID.lightning, "Lightning Network"),
        (ChainID.ethereum, "Ethereum"),
        (ChainID.solana, "Solana"),
        (ChainID.litecoin, "Litecoin"),
        (ChainID.bnbSmartChain, "BNB Smart Chain"),
        (ChainID.ripple, "Ripple"),
        (ChainID.tron, "TRON"),
        (ChainID.dogecoin, "Dogecoin"),
    ]
    
    // Pinned networks keep the design order, the remaining chains follow by name.
    // Pass nil `supportedChainIDs` to include networks of all chains.
    static func all(
        chains: [String: Chain],
        supportedChainIDs: Set<String>?,
    ) -> [AddressBookNetwork] {
        let pinnedChainIDs = Set(pinned.map(\.chainID))
        let pinnedNetworks = pinned.map { item in
            AddressBookNetwork(
                chainID: item.chainID,
                name: item.name,
                chain: chains[item.chainID]
            )
        }
        let cachedNetworks = chains.values
            .filter { !pinnedChainIDs.contains($0.chainID) }
            .map { AddressBookNetwork(chainID: $0.chainID, name: $0.name, chain: $0) }
        let uncachedNetworks = Web3Chain.all
            .filter {
                !pinnedChainIDs.contains($0.chainID)
                && chains[$0.chainID] == nil
            }
            .map { AddressBookNetwork(chainID: $0.chainID, name: $0.name, chain: nil) }
        let otherNetworks = (cachedNetworks + uncachedNetworks)
            .sorted { $0.name.lowercased() < $1.name.lowercased() }
        let networks = pinnedNetworks + otherNetworks
        if let supportedChainIDs {
            return networks.filter { supportedChainIDs.contains($0.chainID) }
        } else {
            return networks
        }
    }
    
    static func currentWalletChainIDs(session: SignedInSession) async -> Set<String>? {
        let rawValue = session.client.userDefaults.wallet[.lastSelectedWalletRawValue]
        guard let identifier = Wallet.Identifier(rawValue: rawValue) else {
            return nil
        }
        switch identifier {
        case let .common(id):
            guard let wallet = try? await session.web3Store.wallets.wallet(id: id) else {
                return nil
            }
            let addressChainIDs = (try? await session.web3Store.addresses.chainIDs(walletID: id)) ?? []
            return walletChainIDs(
                category: wallet.category.knownCase,
                addressChainIDs: addressChainIDs,
            )
        case .privacy, .safe:
            return nil
        }
    }
    
    static func walletChainIDs(
        category: Web3Wallet.Category?,
        addressChainIDs: Set<String>,
    ) -> Set<String> {
        switch category {
        case .classic, .importedMnemonic:
            return Set(Web3Chain.all.map(\.chainID)).union(addressChainIDs)
        case .importedPrivateKey, .watchAddress:
            // Each address identifies its chain family, e.g. an EVM address works on all EVM chains.
            // Keep the address chains as well, some of them are not in `Web3Chain`,
            // e.g. Litecoin addresses imported on Android.
            let familyChainIDs = addressChainIDs
                .compactMap { Web3Chain.chain(chainID: $0) }
                .flatMap { $0.kind.chains.map(\.chainID) }
            return addressChainIDs.union(familyChainIDs)
        case .none:
            return []
        }
    }
    
    static func name(chainID: String, chain: Chain?) -> String {
        pinned.first { $0.chainID == chainID }?.name
            ?? chain?.name
            ?? Web3Chain.chain(chainID: chainID)?.name
            ?? ""
    }
    
    // All networks: Ethereum. Otherwise the first selected one in display order.
    // Falls back to the first network when Ethereum is not supported.
    static func defaultNetwork(
        selectedChainIDs: Set<String>,
        networks: [AddressBookNetwork]
    ) -> AddressBookNetwork? {
        networks.first { selectedChainIDs.contains($0.chainID) }
            ?? networks.first { $0.chainID == ChainID.ethereum }
            ?? networks.first
    }
    
}
