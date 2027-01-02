import Foundation

enum Web3WalletDAO {
    
    enum UserInfoKey {
        static let wallets = "w"
        static let walletID = "id"
    }
    
    static let walletsDidSaveNotification = Notification.Name("one.mixin.services.Web3WalletDAO.Save")
    static let walletsDidDeleteNotification = Notification.Name("one.mixin.services.Web3WalletDAO.Delete")
    
}
