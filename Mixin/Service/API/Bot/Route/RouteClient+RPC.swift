import Foundation
import MixinClient

extension RouteClient {
    
    struct RPC: Sendable {
        
        struct EthereumFee: Decodable, Sendable {
            
            enum CodingKeys: String, CodingKey {
                case gasLimit = "gas_limit"
                case maxFeePerGas = "max_fee_per_gas"
                case maxPriorityFeePerGas = "max_priority_fee_per_gas"
            }
            
            let gasLimit: String
            let maxFeePerGas: String
            let maxPriorityFeePerGas: String
            
        }
        
        struct BitcoinNetworkInfo: Decodable, Sendable {
            
            enum CodingKeys: String, CodingKey {
                case feeRate = "fee_rate"
                case minFee = "min_fee"
            }
            
            let feeRate: String
            let decimalFeeRate: Decimal
            let minimalFee: Decimal
            let incrementalFee: Decimal = 1
            
            init(from decoder: any Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                let feeRate = try container.decode(String.self, forKey: .feeRate)
                let minFee = try container.decode(String.self, forKey: .minFee)
                guard let decimalFeeRate = Decimal(string: feeRate, locale: .enUSPOSIX) else {
                    throw DecodingError.dataCorruptedError(
                        forKey: CodingKeys.feeRate,
                        in: container,
                        debugDescription: "Invalid number",
                    )
                }
                guard let decimalMinimum = Decimal(string: minFee, locale: .enUSPOSIX) else {
                    throw DecodingError.dataCorruptedError(
                        forKey: CodingKeys.minFee,
                        in: container,
                        debugDescription: "Invalid number",
                    )
                }
                self.feeRate = feeRate
                self.decimalFeeRate = decimalFeeRate
                self.minimalFee = decimalMinimum
            }
            
        }
        
        struct SolanaAccountInfo: Decodable, Sendable {
            let owner: String
        }
        
        private let http: BotHTTPClient
        private let logger: MixinLogger
        
        init(
            http: BotHTTPClient,
            logger: MixinLogger,
        ) {
            self.http = http
            self.logger = logger
        }
        
        func bitcoinNetworkInfo(
            feeRate: String?,
        ) async throws(BotAPIError) -> BitcoinNetworkInfo {
            var parameters = [
                "chain_id": ChainID.bitcoin,
            ]
            if let feeRate {
                // Used in RBF transactions
                parameters["fee_rate"] = feeRate
            }
            return try await http.request(
                config: .route,
                method: .post,
                path: "/web3/estimate-fee",
                body: parameters,
                timeoutInterval: nil,
            )
        }
        
        func pearlNetworkInfo(
            feeRate: String?,
        ) async throws(BotAPIError) -> BitcoinNetworkInfo {
            var parameters = [
                "chain_id": ChainID.pearl,
            ]
            if let feeRate {
                // Used in RBF transactions
                parameters["fee_rate"] = feeRate
            }
            return try await http.request(
                config: .route,
                method: .post,
                path: "/web3/estimate-fee",
                body: parameters,
                timeoutInterval: nil,
            )
        }
        
        func estimatedEthereumFee(
            mixinChainID: String,
            from: String,
            to: String,
            value: String,
            data: String,
        ) async throws(BotAPIError) -> EthereumFee {
            try await http.request(
                config: .route,
                method: .post,
                path: "/web3/estimate-fee",
                body: [
                    "chain_id": mixinChainID,
                    "from": from,
                    "to": to,
                    "value": value,
                    "data": data,
                ],
                timeoutInterval: nil,
            )
        }
        
        func ethereumLatestTransactionCount(
            chainID: String,
            address: String,
        ) async throws(BotAPIError) -> String {
            var hexCount: String = try await http.request(
                config: .route,
                method: .post,
                path: "/web3/rpc?chain_id=\(chainID)",
                parameters: [
                    "method": "eth_getTransactionCount",
                    "params": [address, "latest"],
                ],
                timeoutInterval: nil,
            )
            if hexCount.hasPrefix("0x") {
                hexCount.removeFirst(2)
            }
            return hexCount
        }
        
        func solanaPriorityFee(
            base64Transaction: String,
        ) async throws(BotAPIError) -> PriorityFee {
            try await http.request(
                config: .route,
                method: .post,
                path: "/web3/estimate-fee",
                body: [
                    "chain_id": ChainID.solana,
                    "raw_transaction": base64Transaction,
                ],
                timeoutInterval: nil,
            )
        }
        
        func solanaLatestBlockhash() async throws(BotAPIError) -> String {
            struct Response: Decodable {
                let blockhash: String
            }
            let result: String = try await http.request(
                config: .route,
                method: .post,
                path: "/web3/rpc?chain_id=\(ChainID.solana)",
                parameters: ["method": "getLatestBlockhash"],
                timeoutInterval: nil,
            )
            guard let data = result.data(using: .utf8) else {
                logger.error(
                    category: BotServiceConfig.route.logCategory,
                    message: "Decode getLatestBlockhash failed: invalid UTF-8 response",
                )
                throw .decodingFailed("Invalid RPC response.")
            }
            do {
                let response = try JSONDecoder.default.decode(Response.self, from: data)
                return response.blockhash
            } catch {
                logger.error(
                    category: BotServiceConfig.route.logCategory,
                    message: "Decode getLatestBlockhash failed: \(error)",
                )
                throw .decodingFailed(error.localizedDescription)
            }
        }
        
        func solanaAccountExists(
            pubkey: String,
        ) async throws(BotAPIError) -> Bool {
            let result: String = try await http.request(
                config: .route,
                method: .post,
                path: "/web3/rpc?chain_id=\(ChainID.solana)",
                parameters: [
                    "method": "getAccountInfo",
                    "params": [
                        pubkey,
                        ["encoding": "jsonParsed"],
                    ],
                ],
                timeoutInterval: nil,
            )
            return result != "null"
        }
        
        func solanaGetAccountInfo(
            pubkey: String,
        ) async throws(BotAPIError) -> SolanaAccountInfo {
            let result: String = try await http.request(
                config: .route,
                method: .post,
                path: "/web3/rpc?chain_id=\(ChainID.solana)",
                parameters: [
                    "method": "getAccountInfo",
                    "params": [
                        pubkey,
                        [
                            "commitment": "finalized",
                            "encoding": "jsonParsed",
                        ],
                    ],
                ],
                timeoutInterval: nil,
            )
            guard let data = result.data(using: .utf8) else {
                logger.error(
                    category: BotServiceConfig.route.logCategory,
                    message: "Decode getAccountInfo failed: invalid UTF-8 response",
                )
                throw .decodingFailed("Invalid RPC response.")
            }
            do {
                return try JSONDecoder.default.decode(SolanaAccountInfo.self, from: data)
            } catch {
                logger.error(
                    category: BotServiceConfig.route.logCategory,
                    message: "Decode getAccountInfo failed: \(error)",
                )
                throw .decodingFailed(error.localizedDescription)
            }
        }
        
    }
    
}
