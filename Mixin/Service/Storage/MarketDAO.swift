import Foundation

enum MarketDAO {
    
    enum DataSource {
        case all
        case favorite
        case categorized(Market.DatabaseCategory)
        case other
    }
    
    enum UserInfoKey {
        static let coinID = "cid"
        static let coinIDs = "cids"
        static let dataSource = "ds"
    }
    
    static let favoriteNotification = Notification.Name("one.mixin.service.MarketDAO.Favorite")
    static let unfavoriteNotification = Notification.Name("one.mixin.service.MarketDAO.Unfavorite")
    static let didUpdateNotification = Notification.Name("one.mixin.service.MarketDAO.Update")
    
}
