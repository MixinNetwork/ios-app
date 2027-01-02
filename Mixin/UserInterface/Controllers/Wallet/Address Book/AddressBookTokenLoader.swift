import Foundation
import MixinClient

enum AddressBookTokenLoader {
    
    static func load(
        session: SignedInSession,
        assetID: String,
        chain: Chain?,
        completion: @escaping (MixinTokenItem) -> Void,
    ) {
        let hud = Hud()
        hud.show(style: .busy, text: "")
        Task {
            func report(error: Error) async {
                await MainActor.run {
                    hud.set(style: .error, text: error.localizedDescription)
                    hud.scheduleAutoHidden()
                }
            }
            
            do {
                var token: MixinTokenItem
                if let localToken = try await session.client.userStore({ try await $0.tokenItem(assetID: assetID) }) {
                    token = localToken
                } else {
                    let remoteToken = try await session.client.http.safeToken(id: assetID)
                    try await session.client.userStore { store in
                        try await store.tokens.save([remoteToken])
                    }
                    token = MixinTokenItem(token: remoteToken, balance: "0", isHidden: false, chain: nil)
                }
                if token.chain == nil {
                    let tokenChain: Chain
                    if let chain {
                        tokenChain = chain
                    } else if let localChain = try await session.client.userStore({ try await $0.chains.fetch(id: token.chainID) }) {
                        tokenChain = localChain
                    } else {
                        let remoteChain = try await Chain(session.client.http.networkChains(id: token.chainID))
                        try await session.client.userStore { store in
                            try await store.chains.save([remoteChain])
                        }
                        try await session.web3Store.chains.save([remoteChain])
                        tokenChain = remoteChain
                    }
                    token = MixinTokenItem(token: token.token, balance: token.balance, isHidden: token.isHidden, chain: tokenChain)
                }
                await MainActor.run {
                    hud.hide()
                    completion(token)
                }
            } catch {
                await report(error: error)
            }
        }
    }
    
}
