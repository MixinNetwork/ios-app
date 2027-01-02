import Foundation
import MixinFoundation
import MixinClient

enum Solana {
    
    enum SignatureFormat {
        case base58
        case hex
    }
    
    enum SolanaError: Error {
        case nullResult
        case code(SolanaErrorCode)
    }
    
    enum ExportError: Error {
        case invalidPublicKey
    }
    
    static let lamportsPerSOL = Decimal(SOLANA_LAMPORTS_PER_SOL)
    static let microLamportsPerLamport: Decimal = 1_000_000
    static let accountCreationCost: Decimal = 0.002_039_28
    static let privateKeyCount = 32
    static let keyPairCount = 64
    
    static func publicKey(seed: Data) throws -> String {
        try seed.withUnsafeBytes { seed in
            try withSolanaStringPointer { key in
                solana_public_key_from_seed(seed.baseAddress, seed.count, &key)
            }
        }
    }
    
    static func isValidPublicKey(string: String) -> Bool {
        string.withCString { string in
            solana_is_valid_public_key(string)
        }
    }
    
    static func sign(
        message: Data,
        withPrivateKeyFrom seed: Data,
        format: SignatureFormat,
    ) throws -> String {
        let formatValue = switch format {
        case .base58:
            SolanaSignatureFormatBase58
        case .hex:
            SolanaSignatureFormatHex
        }
        return try message.withUnsafeBytes { message in
            try seed.withUnsafeBytes { seed in
                try withSolanaStringPointer { signature in
                    solana_sign_message(
                        seed.baseAddress,
                        seed.count,
                        message.baseAddress,
                        message.count,
                        formatValue,
                        &signature
                    )
                }
            }
        }
    }
    
    static func tokenAssociatedAccount(
        walletAddress: String,
        mint: String,
        tokenProgramID: String
    ) throws -> String {
        try walletAddress.withCString { address in
            try mint.withCString { mint in
                try tokenProgramID.withCString { id in
                    try withSolanaStringPointer { account in
                        solana_associated_token_account(address, mint, id, &account)
                    }
                }
            }
        }
    }
    
    static func keyPair(derivation: BIP39Mnemonics.Derivation) throws -> String {
        guard let publicKey = Data(base58EncodedString: derivation.address) else {
            throw ExportError.invalidPublicKey
        }
        return (derivation.privateKey + publicKey).base58EncodedString()
    }
    
    static func keyPair(privateKey: Data) throws -> String {
        guard let publicKey = Data(base58EncodedString: try publicKey(seed: privateKey)) else {
            throw ExportError.invalidPublicKey
        }
        return (privateKey + publicKey).base58EncodedString()
    }
    
    fileprivate static func withSolanaStringPointer(_ assignment: (inout UnsafePointer<CChar>?) -> SolanaErrorCode) throws -> String {
        var pointer: UnsafePointer<CChar>?
        let result = assignment(&pointer)
        guard result == SolanaErrorCodeSuccess else {
            throw SolanaError.code(result)
        }
        guard let pointer else {
            throw SolanaError.nullResult
        }
        let string = String(cString: UnsafePointer(pointer))
        solana_free_string(pointer)
        return string
    }
    
    fileprivate static func withOptionalUnsafePointer<T, Result>(
        to value: T?,
        _ body: (UnsafePointer<T>?) throws -> Result
    ) rethrows -> Result {
        if let value {
            try withUnsafePointer(to: value) { pointer in
                try body(pointer)
            }
        } else {
            try body(nil)
        }
    }
    
}

extension Solana {
    
    struct SignedTransaction {
        let rawTransaction: String
        let signature: String // Base58 signature of the signing account
        let isFullySigned: Bool
    }
    
    final class Transaction {
        
        enum Encoding {
            case base64
            case base64URL
        }
        
        let rawTransaction: String
        let feePayer: String
        
        var requiresRecentBlockhash: Bool {
            solana_transaction_requires_blockhash(pointer)
        }
        
        private let pointer: UnsafeRawPointer
        
        init?(string: String, encoding: Encoding) {
            let transactionData = switch encoding {
            case .base64:
                Data(base64Encoded: string)
            case .base64URL:
                Data(base64URLEncoded: string)
            }
            guard let transactionData else {
                return nil
            }
            let pointer = transactionData.withUnsafeBytes { data in
                solana_deserialize_transaction(data.baseAddress, data.count)
            }
            guard let pointer else {
                return nil
            }
            
            let feePayer = try? Solana.withSolanaStringPointer { result in
                solana_transaction_fee_payer(pointer, &result)
            }
            guard let feePayer else {
                solana_free_transaction(pointer)
                return nil
            }
            
            self.rawTransaction = switch encoding {
            case .base64:
                string
            case .base64URL:
                transactionData.base64EncodedString()
            }
            self.feePayer = feePayer
            self.pointer = pointer
        }
        
        init(
            from: String,
            to: String,
            createAssociatedTokenAccountForReceiver createAccount: Bool,
            tokenProgramID: String,
            mint: String,
            amount: UInt64,
            decimals: UInt8,
            priorityFee: PriorityFee?,
            token: Web3Token
        ) throws {
            let isSendingSOL = token.chainID == ChainID.solana && token.assetKey == Web3Token.AssetKey.sol
            let solanaPriorityFee: SolanaPriorityFee? = if let fee = priorityFee {
                SolanaPriorityFee(price: fee.unitPrice, limit: fee.unitLimit)
            } else {
                nil
            }
            var transaction: UnsafeRawPointer?
            let result = from.withCString { from in
                to.withCString { to in
                    withOptionalUnsafePointer(to: solanaPriorityFee) { priorityFee in
                        if isSendingSOL {
                            solana_new_sol_transaction(
                                from,
                                to,
                                amount,
                                priorityFee,
                                &transaction
                            )
                        } else {
                            tokenProgramID.withCString { tokenProgramID in
                                token.assetKey.withCString { mint in
                                    solana_new_spl_token_transaction(
                                        from,
                                        to,
                                        createAccount,
                                        tokenProgramID,
                                        mint,
                                        amount,
                                        decimals,
                                        priorityFee,
                                        &transaction
                                    )
                                }
                            }
                        }
                    }
                }
            }
            guard result == SolanaErrorCodeSuccess else {
                throw SolanaError.code(result)
            }
            guard let transaction else {
                throw SolanaError.nullResult
            }
            let rawTransaction = try withSolanaStringPointer { rawTransaction in
                solana_base64_encode_transaction(transaction, &rawTransaction)
            }
            
            self.rawTransaction = rawTransaction
            self.feePayer = from
            self.pointer = transaction
        }
        
        deinit {
            solana_free_transaction(pointer)
        }
        
        func requiresSigner(address: String) -> Bool {
            address.withCString { address in
                solana_transaction_requires_signer(pointer, address)
            }
        }
        
        func priorityFee() throws(SolanaError) -> Decimal {
            var lamports: UInt64 = 0
            let result = solana_transaction_priority_fee(pointer, &lamports)
            guard result == SolanaErrorCodeSuccess else {
                throw .code(result)
            }
            return Decimal(lamports) / Solana.lamportsPerSOL
        }
        
        func containsSetAuthority() -> Bool {
            solana_transaction_contains_set_authority(pointer)
        }
        
        func sign(
            withPrivateKeyFrom seed: Data,
            recentBlockhash: Data?,
        ) throws(SolanaError) -> SignedTransaction {
            var transaction: UnsafePointer<CChar>?
            var signature: UnsafePointer<CChar>?
            var isFullySigned = false
            defer {
                if let transaction {
                    solana_free_string(transaction)
                }
                if let signature {
                    solana_free_string(signature)
                }
            }
            let result = seed.withUnsafeBytes { seed in
                if let recentBlockhash {
                    recentBlockhash.withUnsafeBytes { recentBlockhash in
                        solana_sign_transaction(
                            pointer,
                            recentBlockhash.baseAddress,
                            recentBlockhash.count,
                            seed.baseAddress,
                            seed.count,
                            &transaction,
                            &signature,
                            &isFullySigned,
                        )
                    }
                } else {
                    solana_sign_transaction(
                        pointer,
                        nil,
                        0,
                        seed.baseAddress,
                        seed.count,
                        &transaction,
                        &signature,
                        &isFullySigned,
                    )
                }
            }
            guard result == SolanaErrorCodeSuccess else {
                throw .code(result)
            }
            guard let transaction, let signature else {
                throw .nullResult
            }
            return SignedTransaction(
                rawTransaction: String(cString: transaction),
                signature: String(cString: signature),
                isFullySigned: isFullySigned,
            )
        }
        
        func fee(lamportsPerSignature: UInt64) throws -> Decimal {
            var lamports: UInt64 = 0
            let result = solana_calculate_fee(pointer, lamportsPerSignature, &lamports)
            if result == SolanaErrorCodeSuccess {
                return Decimal(lamports) / Solana.lamportsPerSOL
            } else {
                throw SolanaError.code(result)
            }
        }
        
    }
    
}

extension Solana {
    
    enum RentExemptionFailedReason {
        
        case reserveSOLForRent(Decimal)
        case sendSOLForRent(Decimal)
        case insufficientSOL(requiredAmount: Decimal)
        
        var localizedDescription: String {
            switch self {
            case .reserveSOLForRent(let amount):
                R.string.localizable.reserve_sol_for_rent(
                    CurrencyFormatter.localizedString(
                        from: amount,
                        format: .precision,
                        sign: .never
                    )
                )
            case .sendSOLForRent(let amount):
                R.string.localizable.send_sol_for_rent(
                    CurrencyFormatter.localizedString(
                        from: amount,
                        format: .precision,
                        sign: .never
                    )
                )
            case .insufficientSOL(let requiredAmount):
                R.string.localizable.insufficient_sol_for_sending_spl_token(
                    CurrencyFormatter.localizedString(
                        from: requiredAmount,
                        format: .precision,
                        sign: .never
                    )
                )
            }
        }
        
    }
    
    enum RentExemptionValue {
        static let systemAccount: Decimal = 0.00089088
        static let tokenAccount: Decimal = 0.00203928
    }
    
    static func checkRentExemptionForSOLTransfer(
        senderSOLBalance: Decimal,
        sendAmount: Decimal,
        fee: Web3DisplayFee,
        receiverAccountExists: Bool
    ) -> RentExemptionFailedReason? {
        var balanceAfterSending = senderSOLBalance - sendAmount
        if fee.gasless {
            if fee.token.assetID == AssetID.sol {
                balanceAfterSending -= fee.amount
            }
            if balanceAfterSending < RentExemptionValue.systemAccount && balanceAfterSending != 0 {
                return .reserveSOLForRent(RentExemptionValue.systemAccount)
            }
        } else {
            balanceAfterSending -= fee.amount
            if balanceAfterSending < RentExemptionValue.systemAccount {
                return .reserveSOLForRent(RentExemptionValue.systemAccount)
            }
        }
        if !receiverAccountExists && sendAmount < RentExemptionValue.systemAccount {
            return .sendSOLForRent(RentExemptionValue.systemAccount)
        }
        return nil
    }
    
    static func checkRentExemptionForSPLTokenTransfer(
        senderSOLBalance: Decimal,
        fee: Web3DisplayFee,
        receiverAccountExists: Bool
    ) -> RentExemptionFailedReason? {
        if fee.gasless && fee.token.assetID == AssetID.sol {
            let solBalanceAfterSending = senderSOLBalance - fee.amount
            if solBalanceAfterSending < RentExemptionValue.systemAccount && solBalanceAfterSending != 0 {
                return .insufficientSOL(requiredAmount: fee.amount + RentExemptionValue.systemAccount)
            }
        } else if !fee.gasless {
            var minBalance = fee.amount + RentExemptionValue.systemAccount
            if !receiverAccountExists {
                minBalance += RentExemptionValue.tokenAccount
            }
            if senderSOLBalance < minBalance {
                return .insufficientSOL(requiredAmount: minBalance)
            }
        }
        return nil
    }
    
}
