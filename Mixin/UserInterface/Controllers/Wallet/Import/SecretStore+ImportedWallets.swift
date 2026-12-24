import Foundation
import MixinClient

extension MixinClient.SecretStore {
    
    func importedWalletIDs() throws -> Set<String> {
        let mnemonics = try importedWallets(EncryptedBIP39Mnemonics.self, key: .importedWalletMnemonics)
        let keys = try importedWallets(EncryptedPrivateKey.self, key: .importedWalletPrivateKeys)
        return Set(mnemonics.keys).union(keys.keys)
    }
    
    func importedMnemonics(walletID: String) throws -> EncryptedBIP39Mnemonics? {
        try importedWallets(EncryptedBIP39Mnemonics.self, key: .importedWalletMnemonics)[walletID]
    }
    
    func importedPrivateKey(walletID: String) throws -> EncryptedPrivateKey? {
        try importedWallets(EncryptedPrivateKey.self, key: .importedWalletPrivateKeys)[walletID]
    }
    
    func setImportedMnemonics(_ mnemonics: EncryptedBIP39Mnemonics?, forWalletID id: String) throws {
        try updateImportedWallet(mnemonics, walletID: id, key: .importedWalletMnemonics)
    }
    
    func setImportedPrivateKey(_ privateKey: EncryptedPrivateKey?, forWalletID id: String) throws {
        try updateImportedWallet(privateKey, walletID: id, key: .importedWalletPrivateKeys)
    }
    
    private func importedWallets<Value: Codable>(
        _ type: Value.Type,
        key: MixinClient.SecretKey,
    ) throws -> [String: Value] {
        guard let data = try data(for: key) else {
            return [:]
        }
        return try PropertyListDecoder().decode([String: Value].self, from: data)
    }
    
    private func updateImportedWallet<Value: Codable>(
        _ value: Value?,
        walletID: String,
        key: MixinClient.SecretKey,
    ) throws {
        var wallets = try importedWallets(Value.self, key: key)
        wallets[walletID] = value
        try setData(PropertyListEncoder().encode(wallets), for: key)
    }
    
}
