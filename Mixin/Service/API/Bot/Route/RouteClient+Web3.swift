import Foundation
import MixinClient

extension RouteClient {
    
    struct Web3: Sendable {
        
        private let http: BotHTTPClient
        
        init(http: BotHTTPClient) {
            self.http = http
        }
        
        func dapps() async throws(BotAPIError) -> [Web3ChainUpdate] {
            try await http.request(
                config: .route,
                method: .get,
                path: "/web3/dapps",
                timeoutInterval: nil,
            )
        }
        
        func wallets() async throws(BotAPIError) -> [CreateWalletResponse] {
            try await http.request(
                config: .route,
                method: .get,
                path: "/wallets",
                timeoutInterval: nil,
            )
        }
        
        func createWallet<Request: CreateWalletRequest>(
            _ wallet: Request,
        ) async throws(BotAPIError) -> CreateWalletResponse {
            try await http.request(
                config: .route,
                method: .post,
                path: "/wallets",
                body: wallet,
                timeoutInterval: nil,
            )
        }
        
        func renameWallet(
            id: String,
            name: String,
        ) async throws(BotAPIError) -> Web3Wallet {
            try await http.request(
                config: .route,
                method: .post,
                path: "/wallets/\(id)",
                body: ["name": name],
                timeoutInterval: nil,
            )
        }
        
        func updateWallet(
            id: String,
            appendingAddresses addresses: [CreateSigningWalletRequest.SignedAddress],
        ) async throws(BotAPIError) -> [Web3Address] {
            struct Response: Decodable {
                let addresses: [Web3Address]
            }
            let response: Response = try await http.request(
                config: .route,
                method: .post,
                path: "/wallets/\(id)",
                body: ["addresses": addresses],
                timeoutInterval: nil,
            )
            return response.addresses
        }
        
        func deleteWallet(id: String) async throws(BotAPIError) {
            let _: HTTPClient.EmptyResponse = try await http.request(
                config: .route,
                method: .post,
                path: "/wallets/\(id)/delete",
                timeoutInterval: nil,
            )
        }
        
        func assets(walletID: String) async throws(BotAPIError) -> [Web3Token] {
            try await http.request(
                config: .route,
                method: .get,
                path: "/wallets/\(walletID)/assets",
                timeoutInterval: nil,
            )
        }
        
        func assets(
            searchAddresses addresses: [String],
        ) async throws(BotAPIError) -> [AddressAssets] {
            try await http.request(
                config: .route,
                method: .post,
                path: "/assets/search/address",
                body: ["addresses": addresses],
                timeoutInterval: nil,
            )
        }
        
        func asset(
            assetID: String,
            address: String,
        ) async throws(BotAPIError) -> Web3Token {
            try await http.request(
                config: .route,
                method: .get,
                path: "/assets/\(assetID)?address=\(address)",
                timeoutInterval: nil,
            )
        }
        
        func addresses(walletID: String) async throws(BotAPIError) -> [Web3Address] {
            try await http.request(
                config: .route,
                method: .get,
                path: "/wallets/\(walletID)/addresses",
                timeoutInterval: nil,
            )
        }
        
        func transactions(
            address: String,
            offset: String?,
            limit: Int,
        ) async throws(BotAPIError) -> [Web3Transaction] {
            var path = "/transactions?address=\(address)&limit=\(limit)"
            if let offset {
                path.append("&offset=\(offset)")
            }
            return try await http.request(
                config: .route,
                method: .get,
                path: path,
                timeoutInterval: nil,
            )
        }
        
        func transaction(
            chainID: String,
            hash: String,
        ) async throws(BotAPIError) -> Web3RawTransaction {
            try await http.request(
                config: .route,
                method: .get,
                path: "/web3/transactions/\(hash)?chain_id=\(chainID)",
                timeoutInterval: nil,
            )
        }
        
        func simulateEthereumTransaction(
            chainID: String,
            from: String,
            rawTransaction: String,
        ) async throws(BotAPIError) -> TransactionSimulation {
            try await http.request(
                config: .route,
                method: .post,
                path: "/web3/transactions/simulate",
                body: [
                    "chain_id": chainID,
                    "from": from,
                    "raw_transaction": rawTransaction,
                ],
                timeoutInterval: nil,
            )
        }
        
        func simulateSolanaTransaction(
            from: String,
            rawTransaction: String,
        ) async throws(BotAPIError) -> TransactionSimulation {
            try await http.request(
                config: .route,
                method: .post,
                path: "/web3/transactions/simulate",
                body: [
                    "chain_id": ChainID.solana,
                    "from": from,
                    "raw_transaction": rawTransaction,
                ],
                timeoutInterval: nil,
            )
        }
        
        func postTransaction(
            chainID: String,
            from: String,
            rawTransaction: String,
            feeType: FeeType?,
        ) async throws(BotAPIError) -> RichWeb3RawTransaction {
            var parameters = [
                "chain_id": chainID,
                "from": from,
                "raw_transaction": rawTransaction,
            ]
            if let feeType {
                parameters["fee_type"] = feeType.rawValue
            }
            return try await http.request(
                config: .route,
                method: .post,
                path: "/web3/transactions",
                body: parameters,
                timeoutInterval: nil,
            )
        }
        
        func userAddressDestination(
            userID: String,
            chainID: String,
        ) async throws(BotAPIError) -> String {
            struct UserAddressView: Decodable {
                let destination: String
            }
            let view: UserAddressView = try await http.request(
                config: .route,
                method: .get,
                path: "/users/\(userID)/address?chain_id=\(chainID)",
                timeoutInterval: nil,
            )
            return view.destination
        }
        
        func walletOutputs(
            assetID: String,
            address: String,
        ) async throws(BotAPIError) -> [Web3Output] {
            try await http.request(
                config: .route,
                method: .get,
                path: "/wallets/outputs?asset_id=\(assetID)&address=\(address)",
                timeoutInterval: nil,
            )
        }
        
        func gaslessFees(
            from: String,
            to: String,
            assetID: String,
            chainID: String,
        ) async throws -> [GaslessFee] {
#if DEBUG
            if await Web3Diagnostic.disableGasless {
                throw Web3Diagnostic.DiagnosticError.gaslessDisabled
            }
#endif
            struct Response: Decodable {
                let fees: [GaslessFee]
            }
            let response: Response = try await http.request(
                config: .route,
                method: .post,
                path: "/web3/gasless/fees",
                body: [
                    "from": from,
                    "to": to,
                    "asset_id": assetID,
                    "chain_id": chainID,
                ],
                timeoutInterval: nil,
            )
            return response.fees
        }
        
        func gaslessPrepare(
            from: String,
            to: String,
            assetID: String,
            amount: String,
            feeAssetID: String,
            feeAmount: String?,
            chainID: String,
        ) async throws -> GaslessTransactionProposal {
#if DEBUG
            if await Web3Diagnostic.disableGasless {
                throw Web3Diagnostic.DiagnosticError.gaslessDisabled
            }
#endif
            var parameters = [
                "from": from,
                "to": to,
                "asset_id": assetID,
                "amount": amount,
                "fee_asset_id": feeAssetID,
                "chain_id": chainID,
            ]
            if let feeAmount {
                parameters["fee_amount"] = feeAmount
            }
            return try await http.request(
                config: .route,
                method: .post,
                path: "/web3/gasless/prepare",
                body: parameters,
                timeoutInterval: nil,
            )
        }
        
        func gaslessSubmit(
            transaction: SignedEVMGaslessTransactionProposal,
        ) async throws(BotAPIError) -> String {
            struct Response: Decodable {
                let sponsor_tx_id: String
            }
            let response: Response = try await http.request(
                config: .route,
                method: .post,
                path: "/web3/gasless/submit",
                body: transaction,
                timeoutInterval: nil,
            )
            return response.sponsor_tx_id
        }
        
        func gaslessTransaction(
            id: String,
        ) async throws(BotAPIError) -> GaslessTransaction {
            try await http.request(
                config: .route,
                method: .get,
                path: "/web3/gasless/transactions/" + id,
                timeoutInterval: nil,
            )
        }
        
    }
    
}
