import Foundation

struct TIPGas {
    
    let chainID: String
    let safeGasPrice: String
    let proposeGasPrice: String
    let fastGasPrice: String
    let gasLimit: String
    
}

extension TIPGas: Decodable {
    
    enum CodingKeys: String, CodingKey {
        case chainID = "chain_id"
        case safeGasPrice = "safe_gas_price"
        case proposeGasPrice = "propose_gas_price"
        case fastGasPrice = "fast_gas_price"
        case gasLimit = "gas_limit"
    }
    
}
