import Foundation
import MixinServices

enum SequentialWalletPathGenerator {
    
    enum GenerationError: Error {
        case missingDefaultWallet
        case invalidPath
        case mismatchIndex
    }
    
    private enum ChainPath {
        case evm
        case solana
        case bitcoin
        case pearl
        case tron
        case litecoin
    }
    
    static func walletIndex(paths: [String]) throws -> Int {
        guard !paths.isEmpty else {
            throw GenerationError.invalidPath
        }
        let parsed = try parse(paths: paths)
        var resolvedIndex: Int?
        for item in parsed {
            if let existing = resolvedIndex {
                guard existing == item.index else {
                    throw GenerationError.mismatchIndex
                }
            } else {
                resolvedIndex = item.index
            }
        }
        guard let resolvedIndex else {
            throw GenerationError.invalidPath
        }
        return resolvedIndex
    }
    
    static func maxIndex(paths: [String]) throws -> Int {
        guard !paths.isEmpty else {
            throw GenerationError.invalidPath
        }
        let parsed = try parse(paths: paths)
        var maxIndices: [ChainPath: Int] = [:]
        for item in parsed {
            if let existing = maxIndices[item.chain] {
                maxIndices[item.chain] = max(existing, item.index)
            } else {
                maxIndices[item.chain] = item.index
            }
        }
        let coreIndices = [maxIndices[.evm], maxIndices[.solana]].compactMap { $0 }
        let optionalIndices = [
            maxIndices[.bitcoin],
            maxIndices[.pearl],
            maxIndices[.tron],
            maxIndices[.litecoin],
        ].compactMap { $0 }
        if let coreMax = coreIndices.first {
            guard coreIndices.allSatisfy({ $0 == coreMax }) else {
                throw GenerationError.mismatchIndex
            }
            guard optionalIndices.allSatisfy({ $0 <= coreMax }) else {
                throw GenerationError.mismatchIndex
            }
            return coreMax
        } else if let firstOptional = optionalIndices.first {
            guard optionalIndices.allSatisfy({ $0 == firstOptional }) else {
                throw GenerationError.mismatchIndex
            }
            return firstOptional
        } else {
            throw GenerationError.invalidPath
        }
    }
    
    static func nextPathIndex(walletCategory category: Web3Wallet.Category) throws -> Int {
        let pathsByWallet = Web3AddressDAO.shared.pathsByWalletID(walletCategory: category)
        if pathsByWallet.isEmpty {
            throw GenerationError.missingDefaultWallet
        }
        let walletIndices = try pathsByWallet.values.map(walletIndex(paths:))
        guard let maxWalletIndex = walletIndices.max() else {
            throw GenerationError.missingDefaultWallet
        }
        return maxWalletIndex + 1
    }
    
    private static func parse(paths: [String]) throws -> [(chain: ChainPath, index: Int)] {
        let matchers: [(ChainPath, NSRegularExpression)] = [
            (.evm, try DerivationPath.evmPathRegex()),
            (.solana, try DerivationPath.solanaPathRegex()),
            (.bitcoin, try DerivationPath.bitcoinPathRegex()),
            (.pearl, try DerivationPath.pearlPathRegex()),
            (.tron, try DerivationPath.tronPathRegex()),
            (.litecoin, try DerivationPath.litecoinPathRegex()),
        ]
        return try paths.map { path in
            let full = NSRange(path.startIndex..<path.endIndex, in: path)
            for (chain, regex) in matchers {
                if let match = regex.firstMatch(in: path, range: full),
                   let indexRange = Range(match.range(at: 1), in: path),
                   let index = Int(path[indexRange])
                {
                    return (chain, index)
                }
            }
            throw GenerationError.invalidPath
        }
    }
    
}
