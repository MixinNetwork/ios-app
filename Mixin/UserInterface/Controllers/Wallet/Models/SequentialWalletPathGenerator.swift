import Foundation
import MixinClient

enum SequentialWalletPathGenerator {
    
    enum GenerationError: Error {
        case missingDefaultWallet
        case invalidPath
        case mismatchIndex
    }
    
    static func maxIndex(paths: [String]) throws -> Int {
        let evmPathRegex = try DerivationPath.evmPathRegex()
        let solanaPathRegex = try DerivationPath.solanaPathRegex()
        let bitcoinPathRegex = try DerivationPath.bitcoinPathRegex()
        let pearlPathRegex = try DerivationPath.pearlPathRegex()
        
        var maxEVMIndex: Int = 0
        var maxSolanaIndex: Int = 0
        var maxBitcoinIndex: Int?
        var maxPearlIndex: Int?
        for path in paths {
            let full = NSRange(path.startIndex..<path.endIndex, in: path)
            if let match = evmPathRegex.firstMatch(in: path, range: full) {
                guard let indexRange = Range(match.range(at: 1), in: path) else {
                    throw GenerationError.invalidPath
                }
                guard let index = Int(path[indexRange]) else {
                    throw GenerationError.invalidPath
                }
                maxEVMIndex = max(maxEVMIndex, index)
            } else if let match = solanaPathRegex.firstMatch(in: path, range: full) {
                guard let indexRange = Range(match.range(at: 1), in: path) else {
                    throw GenerationError.invalidPath
                }
                guard let index = Int(path[indexRange]) else {
                    throw GenerationError.invalidPath
                }
                maxSolanaIndex = max(maxSolanaIndex, index)
            } else if let match = bitcoinPathRegex.firstMatch(in: path, range: full) {
                guard let indexRange = Range(match.range(at: 1), in: path) else {
                    throw GenerationError.invalidPath
                }
                guard let index = Int(path[indexRange]) else {
                    throw GenerationError.invalidPath
                }
                maxBitcoinIndex = if let maxBitcoinIndex {
                    max(maxBitcoinIndex, index)
                } else {
                    index
                }
            } else if let match = pearlPathRegex.firstMatch(in: path, range: full) {
                guard let indexRange = Range(match.range(at: 1), in: path) else {
                    throw GenerationError.invalidPath
                }
                guard let index = Int(path[indexRange]) else {
                    throw GenerationError.invalidPath
                }
                maxPearlIndex = if let maxPearlIndex {
                    max(maxPearlIndex, index)
                } else {
                    index
                }
            } else {
                throw GenerationError.invalidPath
            }
        }
        
        guard maxEVMIndex == maxSolanaIndex
                && (maxBitcoinIndex == nil || maxEVMIndex == maxBitcoinIndex)
                && (maxPearlIndex == nil || maxEVMIndex == maxPearlIndex)
        else {
            throw GenerationError.mismatchIndex
        }
        return maxEVMIndex
    }
    
    static func nextPathIndex(store: Web3Store, walletCategory category: Web3Wallet.Category) async throws -> Int {
        let paths = try await store.addresses.paths(walletCategory: category)
        if paths.isEmpty {
            throw GenerationError.missingDefaultWallet
        }
        let index = try maxIndex(paths: paths)
        return index + 1
    }
    
}
