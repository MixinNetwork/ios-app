import Foundation

enum PerpsMarketDAO {
    
    enum UserInfoKey {
        static let market = "m"
        static let marketIDs = "mids"
        static let dataSource = "ds"
    }
    
    static let marketsDidUpdateNotification = Notification.Name(rawValue: "one.mixin.services.PerpsMarketDAO.Update")
    static let favoriteNotification = Notification.Name("one.mixin.service.PerpsMarketDAO.Favorite")
    static let unfavoriteNotification = Notification.Name("one.mixin.service.PerpsMarketDAO.Unfavorite")
    
}
