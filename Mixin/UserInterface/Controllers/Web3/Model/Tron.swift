import Foundation
import CryptoKit
import MixinServices
import TIP

enum Tron {
    
    enum Error: Swift.Error {
        case invalidPrivateKey
        case invalidAddress
        case invalidSignature
        case invalidAmount
        case invalidFeeLimit
        case invalidBlockReference
        case invalidTransaction
        case mismatchedOwner
        case mismatchedTransfer
        case expiredTransaction
        case tipError(NSError)
    }
    
    struct BlockReference: Equatable {
        
        let blockNumber: Int64
        let blockHash: Data
        let timestampMilliseconds: Int64
        
        init(
            blockNumber: Int64,
            blockHash: Data,
            timestampMilliseconds: Int64,
        ) throws(Tron.Error) {
            guard blockNumber >= 0, blockHash.count == 32, timestampMilliseconds > 0 else {
                throw .invalidBlockReference
            }
            self.blockNumber = blockNumber
            self.blockHash = blockHash
            self.timestampMilliseconds = timestampMilliseconds
        }
        
        static func parse(jsonString: String) throws(Tron.Error) -> BlockReference {
            guard let data = jsonString.data(using: .utf8) else {
                throw .invalidBlockReference
            }
            return try parse(jsonData: data)
        }
        
        static func parse(jsonData: Data) throws(Tron.Error) -> BlockReference {
            guard let object = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any] else {
                throw .invalidBlockReference
            }
            return try parse(jsonObject: object)
        }
        
        static func parse(jsonObject: [String: Any]) throws(Tron.Error) -> BlockReference {
            guard let blockIDRaw = jsonObject["blockID"] as? String,
                  let header = jsonObject["block_header"] as? [String: Any],
                  let rawData = header["raw_data"] as? [String: Any],
                  let blockNumber = Tron.parseInt64(rawData["number"]),
                  let timestampMilliseconds = Tron.parseInt64(rawData["timestamp"])
            else {
                throw .invalidBlockReference
            }
            let cleanedHash = Tron.cleanHexPrefix(blockIDRaw)
            guard cleanedHash.count == 64,
                  cleanedHash.allSatisfy(Tron.isHexCharacter),
                  let blockHash = Data(hexEncodedString: cleanedHash),
                  blockHash.count == 32
            else {
                throw .invalidBlockReference
            }
            return try BlockReference(
                blockNumber: blockNumber,
                blockHash: blockHash,
                timestampMilliseconds: timestampMilliseconds,
            )
        }
        
    }
    
    struct TransactionReview: Equatable {
        
        let type: String
        let ownerAddress: String
        let toAddress: String?
        let contractAddress: String?
        let assetID: String?
        let amountString: String?
        let callValueString: String?
        let functionSelector: String?
        let isTRC20Transfer: Bool
        let expirationMilliseconds: Int64
        let txID: String
        
    }
    
    static let privateKeyLength = 32
    static let defaultTRC20FeeLimitSun: Int64 = 30_000_000
    static let defaultExpirationDurationMilliseconds: Int64 = Int64(TimeInterval(1 * .hour) * Double(MSEC_PER_SEC))
    static let defaultExpiryBufferMilliseconds: Int64 = Int64(15 * MSEC_PER_SEC)
    
    private static let trc20TransferSelector = "a9059cbb"
    private static let contractTypeTransfer: Int64 = 1
    private static let contractTypeTriggerSmart: Int64 = 31
    private static let contractTypes: [Int64: String] = [
        1: "TransferContract",
        2: "TransferAssetContract",
        4: "VoteWitnessContract",
        10: "AccountUpdateContract",
        31: "TriggerSmartContract",
        33: "UpdateSettingContract",
        45: "UpdateEnergyLimitContract",
        46: "AccountPermissionUpdateContract",
        48: "ClearABIContract",
        54: "FreezeBalanceV2Contract",
        55: "UnfreezeBalanceV2Contract",
        56: "WithdrawExpireUnfreezeContract",
        57: "DelegateResourceContract",
        58: "UnDelegateResourceContract",
        59: "CancelAllUnfreezeV2Contract",
    ]
    
    static func isValidAddress(_ address: String) -> Bool {
        TronAddress.isValid(address)
    }
    
    static func parsePrivateKey(_ string: String) throws(Error) -> Data {
        let cleaned = cleanHexPrefix(string)
        guard cleaned.count == 64,
              cleaned.allSatisfy(isHexCharacter),
              let data = Data(hexEncodedString: cleaned),
              data.count == privateKeyLength
        else {
            throw .invalidPrivateKey
        }
        _ = try address(privateKey: data)
        return data
    }
    
    static func formatExportedPrivateKey(_ privateKey: Data) throws(Error) -> String {
        _ = try address(privateKey: privateKey)
        return "0x" + privateKey.hexEncodedString()
    }
    
    static func address(privateKey: Data) throws(Error) -> String {
        guard privateKey.count == privateKeyLength else {
            throw .invalidPrivateKey
        }
        let evmAddress: EVM.Address
        do {
            evmAddress = try EVM.address(privateKey: privateKey)
        } catch {
            throw .invalidPrivateKey
        }
        guard let address = TronAddress.encode(address20: evmAddress.data) else {
            throw .invalidAddress
        }
        var error: NSError?
        let tipAddress = BlockchainGenerateTronAddressFromPrivateKey(privateKey.hexEncodedString(), &error)
        if let error {
            throw .tipError(error)
        }
        guard tipAddress == address else {
            throw .invalidAddress
        }
        return address
    }
    
    static func signMessageV2(_ message: String, privateKey: Data) throws(Error) -> String {
        _ = try address(privateKey: privateKey)
        let payload = Data("\u{19}TRON Signed Message:\n\(message.utf8.count)\(message)".utf8)
        let digest = Web3CryptoProvider().keccak256(payload)
        let nativeSignature: String
        do {
            nativeSignature = try EVM.signHash(digest, privateKey: privateKey)
        } catch {
            throw .invalidSignature
        }
        guard nativeSignature.hasPrefix("0x"), nativeSignature.count == 132 else {
            throw .invalidSignature
        }
        var error: NSError?
        let tipSignature = BlockchainSignTronMessageV2(privateKey.hexEncodedString(), message, &error)
        if let error {
            throw .tipError(error)
        }
        guard tipSignature.caseInsensitiveCompare(nativeSignature) == .orderedSame else {
            throw .invalidSignature
        }
        return nativeSignature
    }
    
    static func encodeTRC20TransferData(
        toAddress: String,
        rawAmountDecimalString: String,
    ) throws(Error) -> String {
        guard let decoded = TronAddress.decode(toAddress) else {
            throw .invalidAddress
        }
        guard !rawAmountDecimalString.isEmpty,
              rawAmountDecimalString.allSatisfy({ $0.isASCII && $0 >= "0" && $0 <= "9" }),
              let quantity = EVMQuantity(rawAmountDecimalString)
        else {
            throw .invalidAmount
        }
        let recipientHex = String(repeating: "0", count: 24) + decoded.dropFirst().hexEncodedString()
        let amountHex = quantity.bigEndian.hexEncodedString()
        let encodedNoPrefix = trc20TransferSelector + recipientHex + amountHex
        var error: NSError?
        let tipEncoded = BlockchainEncodeTrc20TransferData(toAddress, rawAmountDecimalString, &error)
        if let error {
            throw .tipError(error)
        }
        guard tipEncoded.lowercased() == encodedNoPrefix else {
            throw .invalidTransaction
        }
        return "0x" + encodedNoPrefix
    }
    
    static func buildTransferTransaction(
        fromAddress: String,
        toAddress: String,
        amountSun: Int64,
        blockReference: BlockReference,
        timestampMilliseconds: Int64,
        expirationMilliseconds: Int64,
    ) throws(Error) -> String {
        guard amountSun > 0 else {
            throw .invalidAmount
        }
        guard let ownerBytes = TronAddress.decode(fromAddress),
              let toBytes = TronAddress.decode(toAddress)
        else {
            throw .invalidAddress
        }
        var contractValue = ProtoWriter()
        contractValue.writeBytes(field: 1, data: ownerBytes)
        contractValue.writeBytes(field: 2, data: toBytes)
        contractValue.writeVarint(field: 3, value: amountSun)
        let valueJSON: [String: Any] = [
            "amount": amountSun,
            "owner_address": fromAddress,
            "to_address": toAddress,
        ]
        return try buildUnsignedTransaction(
            contractTypeEnum: contractTypeTransfer,
            contractTypeName: "TransferContract",
            contractValueBytes: contractValue.data,
            valueJSON: valueJSON,
            blockReference: blockReference,
            timestampMilliseconds: timestampMilliseconds,
            expirationMilliseconds: expirationMilliseconds,
            feeLimitSun: nil,
        )
    }
    
    static func buildTRC20TransferTransaction(
        fromAddress: String,
        contractAddress: String,
        toAddress: String,
        rawAmountDecimalString: String,
        feeLimitSun: Int64,
        blockReference: BlockReference,
        timestampMilliseconds: Int64,
        expirationMilliseconds: Int64,
    ) throws(Error) -> String {
        guard !rawAmountDecimalString.isEmpty,
              rawAmountDecimalString.allSatisfy({ $0.isASCII && $0 >= "0" && $0 <= "9" }),
              normalizeUnsignedIntegerString(rawAmountDecimalString) != "0"
        else {
            throw .invalidAmount
        }
        guard feeLimitSun > 0 else {
            throw .invalidFeeLimit
        }
        guard let ownerBytes = TronAddress.decode(fromAddress),
              let contractBytes = TronAddress.decode(contractAddress)
        else {
            throw .invalidAddress
        }
        let dataHexWithPrefix = try encodeTRC20TransferData(
            toAddress: toAddress,
            rawAmountDecimalString: rawAmountDecimalString,
        )
        let dataHex = String(dataHexWithPrefix.dropFirst(2))
        guard let dataBytes = Data(hexEncodedString: dataHex) else {
            throw .invalidTransaction
        }
        var contractValue = ProtoWriter()
        contractValue.writeBytes(field: 1, data: ownerBytes)
        contractValue.writeBytes(field: 2, data: contractBytes)
        contractValue.writeBytes(field: 4, data: dataBytes)
        let valueJSON: [String: Any] = [
            "owner_address": fromAddress,
            "contract_address": contractAddress,
            "data": dataHex,
        ]
        return try buildUnsignedTransaction(
            contractTypeEnum: contractTypeTriggerSmart,
            contractTypeName: "TriggerSmartContract",
            contractValueBytes: contractValue.data,
            valueJSON: valueJSON,
            blockReference: blockReference,
            timestampMilliseconds: timestampMilliseconds,
            expirationMilliseconds: expirationMilliseconds,
            feeLimitSun: feeLimitSun,
        )
    }
    
    static func parseTransactionReview(transactionJSON: String) -> TransactionReview? {
        guard let verified = try? parseVerifiedTransaction(transactionJSON: transactionJSON) else {
            return nil
        }
        return buildReview(parsed: verified.parsed, txIDHex: verified.txID.hexEncodedString())
    }
    
    static func isTransactionExpiringSoon(
        transactionJSON: String,
        nowMilliseconds: Int64,
        bufferMilliseconds: Int64,
    ) -> Bool {
        guard let verified = try? parseVerifiedTransaction(transactionJSON: transactionJSON) else {
            return true
        }
        return verified.parsed.expirationMilliseconds <= 0
            || nowMilliseconds + bufferMilliseconds >= verified.parsed.expirationMilliseconds
    }
    
    static func verifyMatchingTransfer(
        transactionJSON: String,
        expectedOwnerAddress: String,
        toAddress: String,
        rawAmountDecimalString: String,
        contractAddress: String?,
    ) throws(Error) -> TransactionReview {
        let verified = try parseVerifiedTransaction(transactionJSON: transactionJSON)
        let review = buildReview(parsed: verified.parsed, txIDHex: verified.txID.hexEncodedString())
        guard review.ownerAddress == expectedOwnerAddress else {
            throw .mismatchedOwner
        }
        let normalizedExpectedAmount = normalizeUnsignedIntegerString(rawAmountDecimalString)
        let matches: Bool
        if let contractAddress {
            matches = review.isTRC20Transfer
                && review.contractAddress == contractAddress
                && review.toAddress == toAddress
                && review.amountString == normalizedExpectedAmount
                && review.callValueString == "0"
        } else {
            matches = review.type == "TransferContract"
                && review.toAddress == toAddress
                && review.amountString == normalizedExpectedAmount
        }
        guard matches else {
            throw .mismatchedTransfer
        }
        return review
    }
    
    static func signTransaction(
        privateKey: Data,
        transactionJSON: String,
    ) throws(Error) -> (signedJSON: String, txID: String) {
        let verified = try parseVerifiedTransaction(transactionJSON: transactionJSON)
        let signerAddress = try address(privateKey: privateKey)
        guard verified.parsed.ownerAddress == signerAddress else {
            throw .mismatchedOwner
        }
        let rawSignature: String
        do {
            rawSignature = try EVM.signHash(verified.txID, privateKey: privateKey)
        } catch {
            throw .invalidSignature
        }
        let signatureHex = cleanHexPrefix(rawSignature).lowercased()
        guard signatureHex.count == 130 else {
            throw .invalidSignature
        }
        
        var transaction = verified.jsonObject
        var signatures = (transaction["signature"] as? [String]) ?? []
        if !signatures.contains(where: { $0.caseInsensitiveCompare(signatureHex) == .orderedSame }) {
            signatures.append(signatureHex)
        }
        transaction["signature"] = signatures
        
        guard let outputData = try? JSONSerialization.data(
            withJSONObject: transaction,
            options: [.withoutEscapingSlashes],
        ),
            let outputString = String(data: outputData, encoding: .utf8)
        else {
            throw .invalidTransaction
        }
        return (signedJSON: outputString, txID: verified.txID.hexEncodedString())
    }
    
}

extension Tron {
    
    private struct ParsedRawContract {
        let type: String
        let ownerAddress: String
        let toAddress: String?
        let contractAddress: String?
        let assetID: String?
        let amountString: String?
        let callValueString: String?
        let dataHex: String?
        let expirationMilliseconds: Int64
    }
    
    private struct VerifiedTransaction {
        let jsonObject: [String: Any]
        let txID: Data
        let parsed: ParsedRawContract
    }
    
    private static func buildUnsignedTransaction(
        contractTypeEnum: Int64,
        contractTypeName: String,
        contractValueBytes: Data,
        valueJSON: [String: Any],
        blockReference: BlockReference,
        timestampMilliseconds: Int64,
        expirationMilliseconds: Int64,
        feeLimitSun: Int64?,
    ) throws(Error) -> String {
        guard timestampMilliseconds > 0, expirationMilliseconds > blockReference.timestampMilliseconds else {
            throw .invalidTransaction
        }
        let refBlockBytes = Data([
            UInt8((UInt64(bitPattern: blockReference.blockNumber) >> 8) & 0xFF),
            UInt8(UInt64(bitPattern: blockReference.blockNumber) & 0xFF),
        ])
        let refBlockHash = Data(blockReference.blockHash[8..<16])
        let typeURL = "type.googleapis.com/protocol.\(contractTypeName)"
        
        var anyWriter = ProtoWriter()
        anyWriter.writeBytes(field: 1, data: Data(typeURL.utf8))
        anyWriter.writeBytes(field: 2, data: contractValueBytes)
        
        var contractWriter = ProtoWriter()
        contractWriter.writeVarint(field: 1, value: contractTypeEnum)
        contractWriter.writeBytes(field: 2, data: anyWriter.data)
        
        var rawDataWriter = ProtoWriter()
        rawDataWriter.writeBytes(field: 1, data: refBlockBytes)
        rawDataWriter.writeBytes(field: 4, data: refBlockHash)
        rawDataWriter.writeVarint(field: 8, value: expirationMilliseconds)
        rawDataWriter.writeBytes(field: 11, data: contractWriter.data)
        rawDataWriter.writeVarint(field: 14, value: timestampMilliseconds)
        if let feeLimitSun, feeLimitSun > 0 {
            rawDataWriter.writeVarint(field: 18, value: feeLimitSun)
        }
        
        let rawDataBytes = rawDataWriter.data
        let rawDataHex = rawDataBytes.hexEncodedString()
        let txID = Data(SHA256.hash(data: rawDataBytes)).hexEncodedString()
        var error: NSError?
        let tipTxID = BlockchainTronTransactionID(rawDataHex, &error)
        if let error {
            throw .tipError(error)
        }
        guard tipTxID.lowercased() == txID else {
            throw .invalidTransaction
        }
        
        var rawDataJSON: [String: Any] = [
            "contract": [
                [
                    "parameter": [
                        "value": valueJSON,
                        "type_url": typeURL,
                    ],
                    "type": contractTypeName,
                ],
            ],
            "ref_block_bytes": refBlockBytes.hexEncodedString(),
            "ref_block_hash": refBlockHash.hexEncodedString(),
            "expiration": expirationMilliseconds,
            "timestamp": timestampMilliseconds,
        ]
        if let feeLimitSun, feeLimitSun > 0 {
            rawDataJSON["fee_limit"] = feeLimitSun
        }
        let transactionJSON: [String: Any] = [
            "visible": true,
            "txID": txID,
            "raw_data": rawDataJSON,
            "raw_data_hex": rawDataHex,
        ]
        guard let encoded = try? JSONSerialization.data(
            withJSONObject: transactionJSON,
            options: [.withoutEscapingSlashes],
        ),
            let string = String(data: encoded, encoding: .utf8)
        else {
            throw .invalidTransaction
        }
        return string
    }
    
    private static func parseVerifiedTransaction(
        transactionJSON: String,
    ) throws(Error) -> VerifiedTransaction {
        guard let data = transactionJSON.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let txIDRaw = object["txID"] as? String,
              let rawDataHexRaw = object["raw_data_hex"] as? String
        else {
            throw .invalidTransaction
        }
        let cleanedTxID = cleanHexPrefix(txIDRaw)
        let cleanedRawDataHex = cleanHexPrefix(rawDataHexRaw)
        guard cleanedTxID.count == 64,
              cleanedTxID.allSatisfy(isHexCharacter),
              let txIDData = Data(hexEncodedString: cleanedTxID),
              !cleanedRawDataHex.isEmpty,
              cleanedRawDataHex.count.isMultiple(of: 2),
              cleanedRawDataHex.allSatisfy(isHexCharacter),
              let rawDataBytes = Data(hexEncodedString: cleanedRawDataHex)
        else {
            throw .invalidTransaction
        }
        // The signature covers txID only, so bind it to the exact protobuf bytes being signed.
        let computedTxID = Data(SHA256.hash(data: rawDataBytes))
        guard computedTxID == txIDData else {
            throw .invalidTransaction
        }
        let parsed = try decodeRawDataProtobuf(rawDataBytes)
        if let rawDataJSON = object["raw_data"] {
            guard let rawDataDict = rawDataJSON as? [String: Any] else {
                throw .invalidTransaction
            }
            let visible = (object["visible"] as? Bool) ?? false
            try verifyRawDataJSON(rawDataDict, visible: visible, matches: parsed)
        }
        return VerifiedTransaction(jsonObject: object, txID: txIDData, parsed: parsed)
    }
    
    private static func buildReview(
        parsed: ParsedRawContract,
        txIDHex: String,
    ) -> TransactionReview {
        let data = parsed.dataHex
        let selector: String? = if let data, data.count >= 8 {
            String(data.prefix(8))
        } else {
            nil
        }
        let isTRC20Transfer: Bool
        let toAddress: String?
        let amountString: String?
        if parsed.type == "TriggerSmartContract",
           let data,
           data.count == 136,
           selector == trc20TransferSelector,
           data.allSatisfy(isHexCharacter),
           data.dropFirst(8).prefix(24).allSatisfy({ $0 == "0" }),
           let recipientBytes = Data(hexEncodedString: String(data.dropFirst(32).prefix(40))),
           let decodedRecipient = TronAddress.encode(address20: recipientBytes),
           let quantity = EVMQuantity(hex: "0x" + String(data.dropFirst(72))),
           let decodedAmount = try? quantity.decimalString()
        {
            isTRC20Transfer = true
            toAddress = decodedRecipient
            amountString = decodedAmount
        } else {
            isTRC20Transfer = false
            toAddress = parsed.toAddress
            amountString = parsed.amountString
        }
        return TransactionReview(
            type: parsed.type,
            ownerAddress: parsed.ownerAddress,
            toAddress: toAddress,
            contractAddress: parsed.contractAddress,
            assetID: parsed.assetID,
            amountString: amountString,
            callValueString: parsed.callValueString,
            functionSelector: selector,
            isTRC20Transfer: isTRC20Transfer,
            expirationMilliseconds: parsed.expirationMilliseconds,
            txID: txIDHex,
        )
    }
    
    private static func verifyRawDataJSON(
        _ rawDataJSON: [String: Any],
        visible: Bool,
        matches parsed: ParsedRawContract,
    ) throws(Error) {
        guard let contracts = rawDataJSON["contract"] as? [[String: Any]],
              contracts.count == 1,
              let contract = contracts.first,
              let jsonType = contract["type"] as? String,
              jsonType == parsed.type,
              let parameter = contract["parameter"] as? [String: Any],
              let value = parameter["value"] as? [String: Any],
              let rawOwner = value["owner_address"] as? String,
              formatTronAddress(rawOwner) == parsed.ownerAddress
        else {
            throw .invalidTransaction
        }
        switch parsed.type {
        case "TransferContract":
            let jsonTo = (value["to_address"] as? String)
                .flatMap { $0.isEmpty ? nil : formatTronAddress($0) }
            let jsonAmount = try parseOptionalUnsignedIntegerString(value["amount"])
            guard jsonTo == parsed.toAddress, jsonAmount == parsed.amountString else {
                throw .invalidTransaction
            }
        case "TransferAssetContract":
            let jsonTo = (value["to_address"] as? String)
                .flatMap { $0.isEmpty ? nil : formatTronAddress($0) }
            let jsonAsset = (value["asset_name"] as? String)
                .flatMap { $0.isEmpty ? nil : formatAssetName($0, visible: visible) }
            let jsonAmount = try parseOptionalUnsignedIntegerString(value["amount"])
            guard jsonTo == parsed.toAddress,
                  jsonAsset == parsed.assetID,
                  jsonAmount == parsed.amountString
            else {
                throw .invalidTransaction
            }
        case "TriggerSmartContract":
            let jsonContract = (value["contract_address"] as? String)
                .flatMap { $0.isEmpty ? nil : formatTronAddress($0) }
            let jsonCallValue = try parseOptionalUnsignedIntegerString(value["call_value"])
            let jsonData = (value["data"] as? String).flatMap { raw -> String? in
                let cleaned = cleanHexPrefix(raw).lowercased()
                return cleaned.isEmpty ? nil : cleaned
            }
            guard jsonContract == parsed.contractAddress,
                  jsonCallValue == parsed.callValueString,
                  jsonData == parsed.dataHex
            else {
                throw .invalidTransaction
            }
        default:
            break
        }
    }
    
    private static func decodeRawDataProtobuf(_ rawData: Data) throws(Error) -> ParsedRawContract {
        var reader = ProtoReader(data: rawData)
        var expirationMilliseconds: Int64 = 0
        var contractBytes: Data?
        while reader.hasRemaining {
            let (field, wireType) = try reader.readTag()
            switch field {
            case 8:
                guard wireType == 0 else {
                    throw .invalidTransaction
                }
                expirationMilliseconds = Int64(bitPattern: try reader.readVarint())
            case 11:
                guard wireType == 2, contractBytes == nil else {
                    throw .invalidTransaction
                }
                contractBytes = try reader.readBytes()
            default:
                try reader.skip(wireType: wireType)
            }
        }
        guard let contractBytes else {
            throw .invalidTransaction
        }
        
        var contractReader = ProtoReader(data: contractBytes)
        var contractTypeEnum: Int64 = -1
        var parameterBytes: Data?
        while contractReader.hasRemaining {
            let (field, wireType) = try contractReader.readTag()
            switch field {
            case 1:
                guard wireType == 0 else {
                    throw .invalidTransaction
                }
                contractTypeEnum = Int64(bitPattern: try contractReader.readVarint())
            case 2:
                guard wireType == 2 else {
                    throw .invalidTransaction
                }
                parameterBytes = try contractReader.readBytes()
            default:
                try contractReader.skip(wireType: wireType)
            }
        }
        guard let typeName = contractTypes[contractTypeEnum], let parameterBytes else {
            throw .invalidTransaction
        }
        
        var anyReader = ProtoReader(data: parameterBytes)
        var typeURL: String?
        var valueBytes: Data?
        while anyReader.hasRemaining {
            let (field, wireType) = try anyReader.readTag()
            switch field {
            case 1:
                guard wireType == 2 else {
                    throw .invalidTransaction
                }
                let bytes = try anyReader.readBytes()
                guard let decoded = String(data: bytes, encoding: .utf8) else {
                    throw .invalidTransaction
                }
                typeURL = decoded
            case 2:
                guard wireType == 2 else {
                    throw .invalidTransaction
                }
                valueBytes = try anyReader.readBytes()
            default:
                try anyReader.skip(wireType: wireType)
            }
        }
        let expectedTypeURL = "type.googleapis.com/protocol.\(typeName)"
        if let typeURL, !typeURL.isEmpty, typeURL != expectedTypeURL {
            throw .invalidTransaction
        }
        guard let valueBytes else {
            throw .invalidTransaction
        }
        
        var valueReader = ProtoReader(data: valueBytes)
        switch typeName {
        case "TransferContract":
            var owner: String?
            var to: String?
            var amount: Int64 = 0
            while valueReader.hasRemaining {
                let (field, wireType) = try valueReader.readTag()
                switch field {
                case 1:
                    guard wireType == 2 else {
                        throw .invalidTransaction
                    }
                    owner = try encodeAddressBytes(try valueReader.readBytes())
                case 2:
                    guard wireType == 2 else {
                        throw .invalidTransaction
                    }
                    to = try encodeAddressBytes(try valueReader.readBytes())
                case 3:
                    guard wireType == 0 else {
                        throw .invalidTransaction
                    }
                    amount = Int64(bitPattern: try valueReader.readVarint())
                default:
                    try valueReader.skip(wireType: wireType)
                }
            }
            guard let owner, amount >= 0 else {
                throw .invalidTransaction
            }
            return ParsedRawContract(
                type: typeName,
                ownerAddress: owner,
                toAddress: to,
                contractAddress: nil,
                assetID: nil,
                amountString: String(amount),
                callValueString: nil,
                dataHex: nil,
                expirationMilliseconds: expirationMilliseconds,
            )
        case "TransferAssetContract":
            var assetName: String?
            var owner: String?
            var to: String?
            var amount: Int64 = 0
            while valueReader.hasRemaining {
                let (field, wireType) = try valueReader.readTag()
                switch field {
                case 1:
                    guard wireType == 2 else {
                        throw .invalidTransaction
                    }
                    assetName = formatAssetNameBytes(try valueReader.readBytes())
                case 2:
                    guard wireType == 2 else {
                        throw .invalidTransaction
                    }
                    owner = try encodeAddressBytes(try valueReader.readBytes())
                case 3:
                    guard wireType == 2 else {
                        throw .invalidTransaction
                    }
                    to = try encodeAddressBytes(try valueReader.readBytes())
                case 4:
                    guard wireType == 0 else {
                        throw .invalidTransaction
                    }
                    amount = Int64(bitPattern: try valueReader.readVarint())
                default:
                    try valueReader.skip(wireType: wireType)
                }
            }
            guard let owner, amount >= 0 else {
                throw .invalidTransaction
            }
            return ParsedRawContract(
                type: typeName,
                ownerAddress: owner,
                toAddress: to,
                contractAddress: nil,
                assetID: assetName,
                amountString: String(amount),
                callValueString: nil,
                dataHex: nil,
                expirationMilliseconds: expirationMilliseconds,
            )
        case "TriggerSmartContract":
            var owner: String?
            var contract: String?
            var callValue: Int64 = 0
            var dataHex: String?
            while valueReader.hasRemaining {
                let (field, wireType) = try valueReader.readTag()
                switch field {
                case 1:
                    guard wireType == 2 else {
                        throw .invalidTransaction
                    }
                    owner = try encodeAddressBytes(try valueReader.readBytes())
                case 2:
                    guard wireType == 2 else {
                        throw .invalidTransaction
                    }
                    contract = try encodeAddressBytes(try valueReader.readBytes())
                case 3:
                    guard wireType == 0 else {
                        throw .invalidTransaction
                    }
                    callValue = Int64(bitPattern: try valueReader.readVarint())
                case 4:
                    guard wireType == 2 else {
                        throw .invalidTransaction
                    }
                    let bytes = try valueReader.readBytes()
                    dataHex = bytes.isEmpty ? nil : bytes.hexEncodedString().lowercased()
                default:
                    try valueReader.skip(wireType: wireType)
                }
            }
            guard let owner, callValue >= 0 else {
                throw .invalidTransaction
            }
            return ParsedRawContract(
                type: typeName,
                ownerAddress: owner,
                toAddress: nil,
                contractAddress: contract,
                assetID: nil,
                amountString: nil,
                callValueString: String(callValue),
                dataHex: dataHex,
                expirationMilliseconds: expirationMilliseconds,
            )
        default:
            var owner: String?
            while valueReader.hasRemaining {
                let (field, wireType) = try valueReader.readTag()
                switch field {
                case 1:
                    guard wireType == 2 else {
                        throw .invalidTransaction
                    }
                    owner = try encodeAddressBytes(try valueReader.readBytes())
                default:
                    try valueReader.skip(wireType: wireType)
                }
            }
            guard let owner else {
                throw .invalidTransaction
            }
            return ParsedRawContract(
                type: typeName,
                ownerAddress: owner,
                toAddress: nil,
                contractAddress: nil,
                assetID: nil,
                amountString: nil,
                callValueString: nil,
                dataHex: nil,
                expirationMilliseconds: expirationMilliseconds,
            )
        }
    }
    
    private static func encodeAddressBytes(_ bytes: Data) throws(Error) -> String {
        guard let encoded = TronAddress.encode(payload: bytes) else {
            throw .invalidTransaction
        }
        return encoded
    }
    
    private static func formatTronAddress(_ address: String) -> String {
        let cleaned = cleanHexPrefix(address)
        if cleaned.count == 42,
           cleaned.prefix(2).caseInsensitiveCompare("41") == .orderedSame,
           cleaned.allSatisfy(isHexCharacter),
           let payload = Data(hexEncodedString: cleaned),
           let encoded = TronAddress.encode(payload: payload)
        {
            return encoded
        }
        return address
    }
    
    private static func formatAssetNameBytes(_ bytes: Data) -> String {
        if !bytes.isEmpty && bytes.allSatisfy({ $0 >= 0x30 && $0 <= 0x39 }) {
            return String(decoding: bytes, as: UTF8.self)
        }
        return bytes.hexEncodedString().lowercased()
    }
    
    private static func formatAssetName(_ raw: String, visible: Bool) -> String {
        if !visible,
           raw.count.isMultiple(of: 2),
           raw.allSatisfy(isHexCharacter),
           let bytes = Data(hexEncodedString: raw),
           !bytes.isEmpty,
           bytes.allSatisfy({ $0 >= 0x30 && $0 <= 0x39 })
        {
            return String(decoding: bytes, as: UTF8.self)
        }
        return raw
    }
    
    private static func parseInt64(_ raw: Any?) -> Int64? {
        if let number = raw as? NSNumber {
            guard CFGetTypeID(number) != CFBooleanGetTypeID(),
                  !CFNumberIsFloatType(number as CFNumber)
            else {
                return nil
            }
            return number.int64Value
        } else if let string = raw as? String {
            return Int64(string)
        } else {
            return nil
        }
    }
    
    private static func parseOptionalUnsignedIntegerString(_ raw: Any?) throws(Error) -> String {
        if raw == nil || raw is NSNull {
            return "0"
        }
        guard let parsed = parseUnsignedIntegerString(raw) else {
            throw .invalidTransaction
        }
        return parsed
    }
    
    private static func parseUnsignedIntegerString(_ raw: Any?) -> String? {
        if let number = raw as? NSNumber {
            guard CFGetTypeID(number) != CFBooleanGetTypeID(),
                  !CFNumberIsFloatType(number as CFNumber)
            else {
                return nil
            }
            let string = number.description(withLocale: Locale.enUSPOSIX)
            guard !string.isEmpty, string.allSatisfy({ $0.isASCII && $0 >= "0" && $0 <= "9" }) else {
                return nil
            }
            return normalizeUnsignedIntegerString(string)
        } else if let string = raw as? String {
            guard !string.isEmpty, string.allSatisfy({ $0.isASCII && $0 >= "0" && $0 <= "9" }) else {
                return nil
            }
            return normalizeUnsignedIntegerString(string)
        } else {
            return nil
        }
    }
    
    private static func normalizeUnsignedIntegerString(_ string: String) -> String {
        let trimmed = String(string.drop(while: { $0 == "0" }))
        return trimmed.isEmpty ? "0" : trimmed
    }
    
    private static func cleanHexPrefix(_ string: String) -> String {
        if string.hasPrefix("0x") || string.hasPrefix("0X") {
            return String(string.dropFirst(2))
        }
        return string
    }
    
    private static func isHexCharacter(_ character: Character) -> Bool {
        guard let ascii = character.asciiValue else {
            return false
        }
        return (ascii >= 0x30 && ascii <= 0x39)
            || (ascii >= 0x41 && ascii <= 0x46)
            || (ascii >= 0x61 && ascii <= 0x66)
    }
    
}

extension Tron {
    
    private struct ProtoWriter {
        
        private(set) var data = Data()
        
        mutating func writeVarint(field: UInt64, value: Int64) {
            writeVarint((field << 3) | 0)
            writeVarint(UInt64(bitPattern: value))
        }
        
        mutating func writeBytes(field: UInt64, data bytes: Data) {
            writeVarint((field << 3) | 2)
            writeVarint(UInt64(bytes.count))
            data.append(bytes)
        }
        
        private mutating func writeVarint(_ value: UInt64) {
            var remaining = value
            while true {
                if (remaining & ~0x7F) == 0 {
                    data.append(UInt8(remaining))
                    return
                }
                data.append(UInt8((remaining & 0x7F) | 0x80))
                remaining >>= 7
            }
        }
        
    }
    
    private struct ProtoReader {
        
        private let bytes: [UInt8]
        private var position = 0
        
        var hasRemaining: Bool {
            position < bytes.count
        }
        
        init(data: Data) {
            self.bytes = Array(data)
        }
        
        mutating func readTag() throws(Tron.Error) -> (field: Int, wireType: Int) {
            let tag = try readVarint()
            // Protobuf truncates tags to 32 bits, so an oversized tag could hide a field.
            guard tag <= 0xFFFF_FFFF else {
                throw .invalidTransaction
            }
            let fieldNumber = Int(tag >> 3)
            let wireType = Int(tag & 0x7)
            guard fieldNumber > 0 else {
                throw .invalidTransaction
            }
            return (fieldNumber, wireType)
        }
        
        mutating func readVarint() throws(Tron.Error) -> UInt64 {
            var result: UInt64 = 0
            var shift = 0
            while shift < 64 {
                guard position < bytes.count else {
                    throw .invalidTransaction
                }
                let byte = bytes[position]
                position += 1
                if shift == 63 && (byte & 0xFE) != 0 {
                    throw .invalidTransaction
                }
                result |= UInt64(byte & 0x7F) << shift
                if (byte & 0x80) == 0 {
                    return result
                }
                shift += 7
            }
            throw .invalidTransaction
        }
        
        mutating func readBytes() throws(Tron.Error) -> Data {
            let lengthRaw = try readVarint()
            let remaining = UInt64(bytes.count - position)
            guard lengthRaw <= remaining else {
                throw .invalidTransaction
            }
            let length = Int(lengthRaw)
            let slice = Data(bytes[position..<(position + length)])
            position += length
            return slice
        }
        
        mutating func skip(wireType: Int) throws(Tron.Error) {
            switch wireType {
            case 0:
                _ = try readVarint()
            case 1:
                guard bytes.count - position >= 8 else {
                    throw .invalidTransaction
                }
                position += 8
            case 2:
                _ = try readBytes()
            case 5:
                guard bytes.count - position >= 4 else {
                    throw .invalidTransaction
                }
                position += 4
            default:
                throw .invalidTransaction
            }
        }
        
    }
    
}
