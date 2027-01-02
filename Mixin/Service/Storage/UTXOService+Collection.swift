import Foundation
import MixinClient

extension UTXOService {
    
    private static let maxSpendingOutputsCount = 256
    
    struct OutputCollection: Sendable, CustomDebugStringConvertible {
        
        private struct Input: Encodable {
            let index: Int
            let hash: String
            let amount: String
        }
        
        let outputs: [Output]
        let lastOutput: Output
        let amount: Decimal
        
        var debugDescription: String {
            "<OutputCollection outputs: \(outputs.count), amount: \(amount)>"
        }
        
        init(outputs: [Output], amount: Decimal) {
            self.outputs = outputs
            self.lastOutput = outputs.last!
            self.amount = amount
        }
        
        init?(output: Output) {
            guard let amount = output.decimalAmount else {
                return nil
            }
            self.outputs = [output]
            self.lastOutput = output
            self.amount = amount
        }
        
        func encodeAsInputData() throws -> Data {
            let inputs = outputs.map { (utxo) in
                Input(index: utxo.outputIndex, hash: utxo.transactionHash, amount: utxo.amount)
            }
            return try JSONEncoder.default.encode(inputs)
        }
        
        func encodedKeys() throws -> String? {
            let data = try JSONEncoder.default.encode(outputs.map(\.keys))
            return String(data: data, encoding: .utf8)
        }
        
    }
    
    enum CollectingError: Error, LocalizedError {
        
        case invalidAmount
        
        var errorDescription: String? {
            switch self {
            case .invalidAmount:
                "Invalid Amount"
            }
        }
        
    }
    
    enum CollectingResult: Sendable {
        case success(OutputCollection)
        case insufficientBalance
        case maxSpendingCountExceeded
    }
    
    func collectAvailableOutputs(
        kernelAssetID: String,
        amount: Decimal,
    ) async throws -> CollectingResult {
        // Select 1 more output to see if there's more outputs available
        var availableOutputs = try await database.availableOutputs(
            asset: kernelAssetID,
            limit: Self.maxSpendingOutputsCount + 1,
        )
        let hasMoreAvailableOutput = availableOutputs.count > Self.maxSpendingOutputsCount
        if hasMoreAvailableOutput {
            availableOutputs.removeLast()
        }
        
        var outputs: [Output] = []
        var outputsAmount: Decimal = 0
        outputs.reserveCapacity(availableOutputs.count)
        while outputsAmount < amount, !availableOutputs.isEmpty {
            let spending = availableOutputs.removeFirst()
            guard let spendingAmount = spending.decimalAmount else {
                logger.error(category: "UTXOService", message: "Invalid amount: \(spending.amount), id: \(spending.id)")
                throw CollectingError.invalidAmount
            }
            outputs.append(spending)
            outputsAmount += spendingAmount
        }
        if !outputs.isEmpty, outputsAmount >= amount {
            let collection = OutputCollection(outputs: outputs, amount: outputsAmount)
            return .success(collection)
        } else {
            if hasMoreAvailableOutput {
                return .maxSpendingCountExceeded
            } else {
                return .insufficientBalance
            }
        }
    }
    
    func collectConsolidationOutputs(kernelAssetID: String) async throws -> OutputCollection? {
        let availableOutputs = try await database.availableOutputs(
            asset: kernelAssetID,
            limit: Self.maxSpendingOutputsCount,
        )
        
        var amount: Decimal = 0
        let outputs = availableOutputs.compactMap { output in
            if let outputAmount = output.decimalAmount {
                amount += outputAmount
                return output
            } else {
                logger.error(category: "UTXOService", message: "Invalid amount: \(output.amount)")
                return nil
            }
        }
        
        guard !outputs.isEmpty else {
            return nil
        }
        return OutputCollection(outputs: outputs, amount: amount)
    }
    
}
