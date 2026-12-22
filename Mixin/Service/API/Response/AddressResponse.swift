struct AddressResponse: Decodable, Sendable {
    let destination: String
    let tag: String?
}
