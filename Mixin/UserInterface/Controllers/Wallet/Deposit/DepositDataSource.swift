import Foundation
import MixinClient
import MixinFoundation

class DepositDataSource {
    
    protocol Delegate: AnyObject {
        func depositDataSource(_ dataSource: DepositDataSource, didUpdateViewModel viewModel: DepositViewModel, hint: WalletHintViewController?)
        func depositDataSource(_ dataSource: DepositDataSource, reportsDepositSuspendedWith suspendedView: DepositSuspendedView)
    }
    
    let session: SignedInSession
    let wallet: Wallet
    let assetID: String
    let symbol: String
    
    weak var delegate: Delegate?
    
    fileprivate init(session: SignedInSession, wallet: Wallet, assetID: String, symbol: String) {
        self.session = session
        self.wallet = wallet
        self.assetID = assetID
        self.symbol = symbol
    }
    
    func reload() {
        
    }
    
    func cancel() {
        
    }
    
    func dataSource(bySwitchingTo token: DepositViewModel.SwitchableToken) -> DepositDataSource {
        switch wallet {
        case .privacy:
            MixinDepositDataSource(session: session, assetID: token.assetID, symbol: token.symbol)
        case .common(let wallet):
            Web3DepositDataSource(session: session, wallet: wallet, assetID: token.assetID, symbol: token.symbol)
        case .safe:
            fatalError("Never deposit to safe wallets")
        }
    }
    
    fileprivate static func withAutoRetrying<Result>(
        execute block: () async throws -> Result
    ) async throws -> Result {
        while true {
            try Task.checkCancellation()
            do {
                return try await block()
            } catch {
                guard !MixinClientError.isLifecycleInterruption(error) else {
                    throw error
                }
                switch error {
                case HTTPClient.HTTPClientError.unauthorized, HTTPClient.HTTPClientError.response(.addressGenerating):
                    throw error
                default:
                    try await Task.sleep(nanoseconds: 3 * NSEC_PER_SEC)
                }
            }
        }
    }
    
}

final class MixinDepositDataSource: DepositDataSource {
    
    private var token: MixinTokenItem?
    private var task: Task<Void, Error>?
    
    init(session: SignedInSession, assetID: String, symbol: String) {
        self.token = nil
        super.init(session: session, wallet: .privacy, assetID: assetID, symbol: symbol)
    }
    
    init(session: SignedInSession, token: MixinTokenItem) {
        self.token = token
        super.init(session: session, wallet: .privacy, assetID: token.assetID, symbol: token.symbol)
    }
    
    override func reload() {
        task = Task.detached { [session, weak delegate, assetID, preloadedToken=token] in
            var token: MixinTokenItem
            if let preloadedToken {
                token = preloadedToken
            } else if let localToken = try await session.client.tokenItem(assetID: assetID) {
                token = localToken
            } else {
                let remoteToken = try await Self.withAutoRetrying {
                    MixinToken(try await session.client.http.safeAssets(id: assetID))
                }
                try Task.checkCancellation()
                try await session.client.tokens.save(remoteToken)
                token = MixinTokenItem(token: remoteToken, balance: "0", isHidden: false, chain: nil)
                try Task.checkCancellation()
            }
            
            let chain: Chain
            if let tokenChain = token.chain {
                chain = tokenChain
            } else if let localChain = try await session.client.chains.fetch(id: token.chainID) {
                chain = localChain
            } else {
                chain = try await Self.withAutoRetrying {
                    Chain(try await session.client.http.networkChains(id: token.chainID))
                }
                try Task.checkCancellation()
                try await session.client.chains.save(chain)
                try await session.web3Store.chains.save([chain])
                try Task.checkCancellation()
            }
            if token.chain == nil {
                token = MixinTokenItem(
                    token: token.token,
                    balance: token.balance,
                    isHidden: token.isHidden,
                    chain: chain
                )
            }
            
            let localEntry = try await session.client.primaryDepositEntry(chainID: chain.chainID)
            try Task.checkCancellation()
            if let localEntry {
                let viewModel = DepositViewModel(session: session, token: token, entry: localEntry)
                try await MainActor.run { [weak delegate] in
                    try Task.checkCancellation()
                    delegate?.depositDataSource(self, didUpdateViewModel: viewModel, hint: nil)
                }
            }
            
            do {
                let remoteEntries = try await Self.withAutoRetrying {
                    try await session.client.http.depositEntries(assetID: token.assetID, chainID: chain.chainID, amount: nil)
                }
                try Task.checkCancellation()
                try await session.client.replaceDepositEntries(remoteEntries, chainID: token.chainID)
                let remoteEntry = remoteEntries.first { entry in
                    entry.isPrimary && entry.chainID == chain.chainID
                }
                if let remoteEntry {
                    let viewModel = DepositViewModel(session: session, token: token, entry: remoteEntry)
                    let hasChanged: Bool = if let localEntry {
                        localEntry.destination != remoteEntry.destination
                            || localEntry.tag != remoteEntry.tag
                    } else {
                        false
                    }
                    try await MainActor.run { [weak delegate, token] in
                        try Task.checkCancellation()
                        let hint: WalletHintViewController? = if hasChanged {
                            WalletHintViewController(content: .addressUpdated(token))
                        } else {
                            nil
                        }
                        delegate?.depositDataSource(self, didUpdateViewModel: viewModel, hint: hint)
                    }
                }
            } catch HTTPClient.HTTPClientError.response(.addressGenerating) {
                try await MainActor.run { [weak delegate, token] in
                    try Task.checkCancellation()
                    let suspended = R.nib.depositSuspendedView(withOwner: nil)!
                    suspended.symbol = if token.assetID == AssetID.omniUSDT {
                        "OMNI - USDT"
                    } else {
                        token.symbol
                    }
                    suspended.isHidden = false
                    delegate?.depositDataSource(self, reportsDepositSuspendedWith: suspended)
                }
            } catch {
                // Only `addressGenerating` and `unauthorized` could be thrown
                // Do nothing when encountered
            }
        }
    }
    
    override func cancel() {
        task?.cancel()
    }
    
}

final class Web3DepositDataSource: DepositDataSource {
    
    private let walletID: String
    
    private var token: Web3TokenItem?
    
    init(session: SignedInSession, wallet: Web3Wallet, token: Web3TokenItem) {
        self.walletID = wallet.walletID
        self.token = token
        super.init(session: session, wallet: .common(wallet), assetID: token.assetID, symbol: token.symbol)
    }
    
    init(session: SignedInSession, wallet: Web3Wallet, assetID: String, symbol: String) {
        self.walletID = wallet.walletID
        self.token = nil
        super.init(session: session, wallet: .common(wallet), assetID: assetID, symbol: symbol)
    }
    
    override func reload() {
        Task.detached { [session, weak delegate, walletID, assetID, preloadedToken=token] in
            do {
                var token: Web3TokenItem
                if let preloadedToken {
                    token = preloadedToken
                } else if let localToken = try await session.web3Store.tokens.token(walletID: walletID, assetID: assetID) {
                    token = localToken
                } else {
                    let mixinToken = try await Self.withAutoRetrying {
                        MixinToken(try await session.client.http.safeAssets(id: assetID))
                    }
                    token = Web3TokenItem(
                        token: Web3Token(
                            walletID: walletID,
                            assetID: mixinToken.assetID,
                            chainID: mixinToken.chainID,
                            assetKey: mixinToken.assetKey,
                            kernelAssetID: mixinToken.kernelAssetID,
                            symbol: mixinToken.symbol,
                            name: mixinToken.name,
                            precision: mixinToken.precision,
                            iconURL: mixinToken.iconURL,
                            amount: "0",
                            usdPrice: mixinToken.usdPrice,
                            usdChange: mixinToken.usdChange,
                            level: Web3Reputation.Level.unknown.rawValue,
                        ),
                        hidden: false,
                        chain: nil
                    )
                    try Task.checkCancellation()
                }
                
                let chain: Chain
                if let tokenChain = token.chain {
                    chain = tokenChain
                } else if let localChain = try await session.web3Store.chains.chain(chainID: token.chainID) {
                    chain = localChain
                } else {
                    chain = try await Self.withAutoRetrying {
                        Chain(try await session.client.http.networkChains(id: token.chainID))
                    }
                    try Task.checkCancellation()
                    try await session.client.chains.save(chain)
                    try await session.web3Store.chains.save([chain])
                    try Task.checkCancellation()
                }
                if token.chain == nil {
                    token = Web3TokenItem(token: token, hidden: token.isHidden, chain: chain)
                }
                
                let address = try await session.web3Store.addresses.address(
                    walletID: token.walletID,
                    chainID: token.chainID
                )
                let switchableChainIDs = try await session.web3Store.addresses.chainIDs(walletID: token.walletID)
                guard let address else {
                    return
                }
                let viewModel = DepositViewModel(
                    session: session,
                    token: token,
                    address: address.destination,
                    switchableChainIDs: switchableChainIDs
                )
                try await MainActor.run { [weak delegate] in
                    try Task.checkCancellation()
                    delegate?.depositDataSource(self, didUpdateViewModel: viewModel, hint: nil)
                }
            } catch {
                session.client.logs.reportWalletError(error, category: "DepositDataSource")
            }
        }
    }
    
}
