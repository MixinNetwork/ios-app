import Foundation

struct AddressAssets: Decodable {
    let address: String
    let assets: [Web3Token]
}
