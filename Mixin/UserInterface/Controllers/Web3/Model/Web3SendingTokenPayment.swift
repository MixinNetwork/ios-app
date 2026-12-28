import Foundation
import MixinServices

class Web3SendingTokenPayment {
    
    let wallet: Web3Wallet
    let chain: Web3Chain
    let token: Web3TokenItem
    let fromAddress: Web3Address
    let sendingNativeToken: Bool
    
    init(
        wallet: Web3Wallet,
        chain: Web3Chain,
        token: Web3TokenItem,
        fromAddress: Web3Address
    ) {
        self.wallet = wallet
        self.chain = chain
        self.token = token
        self.fromAddress = fromAddress
        self.sendingNativeToken = if token.chainID == ChainID.tron {
            token.assetID == AssetID.trx
        } else {
            switch (token.chainID, token.assetKey) {
            case (ChainID.solana,           Web3Token.AssetKey.sol),
                (ChainID.ethereum,          Web3Token.AssetKey.eth),
                (ChainID.base,              "0x0000000000000000000000000000000000000000"),
                (ChainID.arbitrumOne,       "0x0000000000000000000000000000000000000000"),
                (ChainID.opMainnet,         "0x0000000000000000000000000000000000000000"),
                (ChainID.polygon,           "0x0000000000000000000000000000000000000000"),
                (ChainID.bnbSmartChain,     "0x0000000000000000000000000000000000000000"),
                (ChainID.avalancheCChain,   "0x0000000000000000000000000000000000000000"),
                (ChainID.hyperEVM,          "0x0000000000000000000000000000000000000000"),
                (ChainID.xLayer,            "0x0000000000000000000000000000000000000000"),
                (ChainID.robinhood,         "0x0000000000000000000000000000000000000000"),
                (ChainID.arc,               "0x0000000000000000000000000000000000000000"),
                (ChainID.bitcoin,           "c6d0c728-2624-429b-8e0d-d9d19b6592fa"),
                (ChainID.pearl,             "e1bf305c-0d49-397d-85bd-55b9eaadafba"):
                true
            default:
                false
            }
        }
    }
    
}

final class Web3SendingTokenToAddressPayment: Web3SendingTokenPayment {
    
    let toAddress: String // Always the receiver, not the contract address
    let toAddressLabel: AddressLabel?
    let toAddressCompactRepresentation: String
    
    init(
        chain: Web3Chain,
        token: Web3TokenItem,
        fromWallet: Web3Wallet,
        fromAddress: Web3Address,
        toAddress: String,
        toAddressLabel: AddressLabel?,
    ) {
        self.toAddress = toAddress
        self.toAddressLabel = toAddressLabel
        self.toAddressCompactRepresentation = Address.compactRepresentation(of: toAddress)
        super.init(
            wallet: fromWallet,
            chain: chain,
            token: token,
            fromAddress: fromAddress
        )
    }
    
    init(payment: Web3SendingTokenPayment, toAddress: String, toAddressLabel: AddressLabel?) {
        self.toAddress = toAddress
        self.toAddressLabel = toAddressLabel
        self.toAddressCompactRepresentation = Address.compactRepresentation(of: toAddress)
        super.init(
            wallet: payment.wallet,
            chain: payment.chain,
            token: payment.token,
            fromAddress: payment.fromAddress
        )
    }
    
    func markAddressUsed() {
        AddressDAO.shared.markAddressUsed(
            chainID: chain.chainID,
            destination: toAddress,
            tag: "",
            usedAt: Date(),
        )
    }
    
}
