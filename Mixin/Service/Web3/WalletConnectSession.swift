import Foundation
import WalletConnectSign
import MixinClient

final class WalletConnectSession {
    
    enum Error: Swift.Error {
        case invalidParameters
        case mismatchedNamespaces
        case noTransaction
        case noChain(String)
        case noWallet
        case noAddress
        case mismatchedFromAddress
    }
    
    enum Method: String, CaseIterable {
        case personalSign = "personal_sign"
        case ethSign = "eth_sign"
        case ethSignTypedData = "eth_signTypedData"
        case ethSignTypedDataV4 = "eth_signTypedData_v4"
        case ethSignTransaction = "eth_signTransaction"
        case ethSendTransaction = "eth_sendTransaction"
        case solanaSignMessage = "solana_signMessage"
        case solanaSignTransaction = "solana_signTransaction"
    }
    
    var topic: String {
        session.topic
    }
    
    var iconURL: URL? {
        session.peer.icons.lazy
            .compactMap(URL.init(string:))
            .first
    }
    
    var name: String {
        session.peer.name
    }
    
    var url: URL? {
        URL(string: session.peer.url)
    }
    
    var host: String {
        url?.host ?? session.peer.url
    }
    
    private let session: WalletConnectSign.Session
    
    init(session: WalletConnectSign.Session) {
        self.session = session
    }
    
    func disconnect() async throws {
        try await Sign.instance.disconnect(topic: session.topic)
    }
    
    func handle(request: Request, in signedInSession: SignedInSession) {
        assert(Thread.isMainThread)
        switch Method(rawValue: request.method) {
        case .personalSign:
            requestPersonalSign(with: request, in: signedInSession)
        case .ethSign:
            rejectETHSign(with: request)
        case .ethSignTypedData, .ethSignTypedDataV4:
            requestETHSignTypedData(with: request, in: signedInSession)
        case .ethSignTransaction:
            let title = R.string.localizable.request_rejected()
            let message = R.string.localizable.method_not_supported(request.method)
            Web3PopupCoordinator.enqueue(popup: .rejection(title: title, message: message))
            signedInSession.client.logs.web3.warning(category: "Session", message: "eth_signTransaction rejected")
            Task {
                try await Sign.instance.respond(
                    topic: request.topic,
                    requestId: request.id,
                    response: .error(.init(code: 0, message: "Unsupported method"))
                )
            }
        case .ethSendTransaction:
            requestETHSendTransaction(with: request, in: signedInSession)
        case .solanaSignMessage:
            requestSolanaSignMessage(with: request, in: signedInSession)
        case .solanaSignTransaction:
            requestSolanaSignTransaction(with: request, in: signedInSession)
        case .none:
            let title = R.string.localizable.request_rejected()
            let message = R.string.localizable.method_not_supported(request.method)
            Web3PopupCoordinator.enqueue(popup: .rejection(title: title, message: message))
            signedInSession.client.logs.web3.warning(category: "Session", message: "Unknown method: \(request.method)")
            Task {
                try await Sign.instance.respond(
                    topic: request.topic,
                    requestId: request.id,
                    response: .error(.init(code: 0, message: "Unsupported method"))
                )
            }
        }
    }
    
    func updatedNamespaces(addresses: [Web3Address]) async throws -> [String: SessionNamespace] {
        let addresses: [Blockchain: String] = addresses.reduce(into: [:]) { result, address in
            if let chain = Web3Chain.chain(chainID: address.chainID) {
                result[chain.caip2] = address.destination
            }
        }
        return session.namespaces.reduce(into: [:]) { (result, pair) in
            var namespace = pair.value
            let newAccounts = namespace.accounts.compactMap { account in
                if let address = addresses[account.blockchain]  {
                    WalletConnectUtils.Account(
                        blockchain: account.blockchain,
                        address: address
                    )
                } else {
                    nil
                }
            }
            if !newAccounts.isEmpty {
                namespace.accounts = newAccounts
                result[pair.key] = namespace
            }
        }
    }
    
}

extension WalletConnectSession {
    
    private func requestPersonalSign(
        with request: Request,
        in signedInSession: SignedInSession,
    ) {
        assert(Thread.isMainThread)
        requestSigning(with: request, in: signedInSession) { request in
            try WalletConnectDecodedSigningRequest.ethPersonalSign(request: request)
        }
    }
    
    private func rejectETHSign(with request: Request) {
        assert(Thread.isMainThread)
        Task {
            try await Sign.instance.respond(
                topic: request.topic,
                requestId: request.id,
                response: .error(.methodNotFound)
            )
        }
        let title = R.string.localizable.request_rejected()
        let message = R.string.localizable.method_not_supported(request.method)
        Web3PopupCoordinator.enqueue(popup: .rejection(title: title, message: message))
    }
    
    private func requestETHSignTypedData(
        with request: Request,
        in signedInSession: SignedInSession,
    ) {
        assert(Thread.isMainThread)
        requestSigning(with: request, in: signedInSession) { request in
            try WalletConnectDecodedSigningRequest.ethSignTypedData(request: request)
        }
    }
    
    private func requestETHSendTransaction(
        with request: Request,
        in signedInSession: SignedInSession,
    ) {
        assert(Thread.isMainThread)
        let proposer = Web3DappProposer(name: name, host: host)
        Task { @MainActor in
            signedInSession.client.logs.web3.info(category: "Session", message: "Got tx: \(request.id)")
            do {
                let params = try request.params.get([ExternalEVMTransaction].self)
                guard let transactionPreview = params.first else {
                    throw Error.noTransaction
                }
                guard let chain = Web3Chain.chain(caip2: request.chainId) else {
                    throw Error.noChain(request.chainId.absoluteString)
                }
                let selectedWalletID = signedInSession.client.userDefaults.wallet[.dappConnectionWalletID]
                guard let wallet = try await signedInSession.web3Store.wallets.selectedWallet(walletID: selectedWalletID) else {
                    throw Error.noWallet
                }
                guard let address = try await signedInSession.web3Store.addresses.address(walletID: wallet.walletID, chainID: chain.chainID) else {
                    throw Error.noAddress
                }
                guard transactionPreview.from == (try EVM.Address(address.destination)) else {
                    throw Error.mismatchedFromAddress
                }
                let operation = try await Web3TransferWithWalletConnectOperation(
                    signedInSession: signedInSession,
                    wallet: wallet,
                    fromAddress: address,
                    transaction: transactionPreview,
                    chain: chain,
                    session: self,
                    request: request,
                )
                let fee = try await operation.reloadFee().selected
                let feeRequirement = BalanceRequirement(token: fee.token, amount: fee.amount)
                if feeRequirement.isSufficient {
                    await MainActor.run {
                        let transfer = Web3TransferPreviewViewController(
                            session: signedInSession,
                            operation: operation,
                            proposer: .dapp(proposer),
                        )
                        Web3PopupCoordinator.enqueue(popup: .request(transfer))
                    }
                } else {
                    await MainActor.run {
                        let insufficient = InsufficientBalanceViewController(
                            session: signedInSession,
                            intent: .externalWeb3Transaction(wallet: wallet, fee: feeRequirement),
                            receiver: .address(operation.toAddress, label: nil),
                        )
                        Web3PopupCoordinator.enqueue(popup: .request(insufficient))
                    }
                    let error = JSONRPCError(code: 0, message: "Insufficient Fee")
                    try await Sign.instance.respond(topic: request.topic, requestId: request.id, response: .error(error))
                }
            } catch {
                await MainActor.run {
                    signedInSession.client.logs.web3.error(category: "Session", message: "Failed to request tx: \(error)")
                    let title = R.string.localizable.request_rejected()
                    let message = R.string.localizable.unable_to_decode_the_request(error.localizedDescription)
                    Web3PopupCoordinator.enqueue(popup: .rejection(title: title, message: message))
                }
                let error = JSONRPCError(code: 0, message: "Local failed")
                try await Sign.instance.respond(topic: request.topic, requestId: request.id, response: .error(error))
            }
        }
    }
    
}

extension WalletConnectSession {
    
    private func requestSolanaSignMessage(
        with request: Request,
        in signedInSession: SignedInSession,
    ) {
        assert(Thread.isMainThread)
        requestSigning(with: request, in: signedInSession) { request in
            try WalletConnectDecodedSigningRequest.solanaSignMessage(request: request)
        }
    }
    
    private func requestSolanaSignTransaction(
        with request: Request,
        in signedInSession: SignedInSession,
    ) {
        assert(Thread.isMainThread)
        let proposer = Web3DappProposer(name: name, host: host)
        Task.detached {
            signedInSession.client.logs.web3.info(category: "Session", message: "Got tx: \(request.id)")
            do {
                struct RequestParams: Codable {
                    let transaction: String
                }
                let raw = try request.params.get(RequestParams.self).transaction
                guard let transaction = Solana.Transaction(string: raw, encoding: .base64) else {
                    throw Error.invalidParameters
                }
                guard let chain = Web3Chain.chain(caip2: request.chainId) else {
                    throw Error.noChain(request.chainId.absoluteString)
                }
                let selectedWalletID = signedInSession.client.userDefaults.wallet[.dappConnectionWalletID]
                guard let wallet = try await signedInSession.web3Store.wallets.selectedWallet(walletID: selectedWalletID) else {
                    throw Error.noWallet
                }
                guard let address = try await signedInSession.web3Store.addresses.address(walletID: wallet.walletID, chainID: ChainID.solana) else {
                    throw Error.noAddress
                }
                guard transaction.requiresSigner(address: address.destination) else {
                    throw Error.mismatchedFromAddress
                }
                let operation = try await SolanaTransferWithWalletConnectOperation(
                    signedInSession: signedInSession,
                    wallet: wallet,
                    transaction: transaction,
                    fromAddress: address,
                    chain: chain,
                    session: self,
                    request: request,
                )
                let fee = try await operation.reloadFee().selected
                let feeRequirement = BalanceRequirement(token: fee.token, amount: fee.amount)
                if feeRequirement.isSufficient {
                    await MainActor.run {
                        let transfer = Web3TransferPreviewViewController(
                            session: signedInSession,
                            operation: operation,
                            proposer: .dapp(proposer),
                        )
                        Web3PopupCoordinator.enqueue(popup: .request(transfer))
                    }
                } else {
                    await MainActor.run {
                        let insufficient = InsufficientBalanceViewController(
                            session: signedInSession,
                            intent: .externalWeb3Transaction(wallet: wallet, fee: feeRequirement),
                            receiver: .address(operation.toAddress, label: nil),
                        )
                        Web3PopupCoordinator.enqueue(popup: .request(insufficient))
                    }
                    let error = JSONRPCError(code: 0, message: "Insufficient Fee")
                    try await Sign.instance.respond(topic: request.topic, requestId: request.id, response: .error(error))
                }
            } catch {
                signedInSession.client.logs.web3.error(category: "Session", message: "Failed to request tx: \(error)")
                await MainActor.run {
                    let title = R.string.localizable.request_rejected()
                    let message = R.string.localizable.unable_to_decode_the_request(error.localizedDescription)
                    Web3PopupCoordinator.enqueue(popup: .rejection(title: title, message: message))
                }
                let error = JSONRPCError(code: 0, message: "Local failed")
                try await Sign.instance.respond(topic: request.topic, requestId: request.id, response: .error(error))
            }
        }
    }
    
}

extension WalletConnectSession {
    
    private func requestSigning(
        with request: WalletConnectSign.Request,
        in signedInSession: SignedInSession,
        decode: @escaping (WalletConnectSign.Request) throws -> (WalletConnectDecodedSigningRequest)
    ) {
        assert(Thread.isMainThread)
        Task { @MainActor in
            do {
                let decoded = try decode(request)
                let selectedWalletID = signedInSession.client.userDefaults.wallet[.dappConnectionWalletID]
                guard let wallet = try await signedInSession.web3Store.wallets.selectedWallet(walletID: selectedWalletID) else {
                    throw Error.noWallet
                }
                guard let chain = Web3Chain.chain(caip2: request.chainId) else {
                    throw Error.noChain(request.chainId.absoluteString)
                }
                guard let address = try await signedInSession.web3Store.addresses.address(walletID: wallet.walletID, chainID: chain.chainID) else {
                    throw Error.noAddress
                }
                guard decoded.address.caseInsensitiveCompare(address.destination) == .orderedSame else {
                    throw Error.mismatchedFromAddress
                }
                let operation = Web3SignWithWalletConnectOperation(
                    wallet: wallet,
                    chain: chain,
                    address: address,
                    session: self,
                    request: decoded,
                    logger: signedInSession.client.logs.web3,
                )
                let sign = Web3SignViewController(session: signedInSession, operation: operation)
                Web3PopupCoordinator.enqueue(popup: .request(sign))
            } catch {
                signedInSession.client.logs.web3.error(category: "Session", message: "Failed to sign: \(error)")
                let title = R.string.localizable.request_rejected()
                let message = R.string.localizable.unable_to_decode_the_request(error.localizedDescription)
                Web3PopupCoordinator.enqueue(popup: .rejection(title: title, message: message))
                let rpcError = JSONRPCError(code: 0, message: error.localizedDescription)
                try? await Sign.instance.respond(topic: request.topic, requestId: request.id, response: .error(rpcError))
            }
        }
    }
    
}
