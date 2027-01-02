import Foundation

class SharedMediaCategorizer<ItemType: SharedMediaItem> {
    
    class var itemGroupIsAscending: Bool {
        return false
    }
    
    var categorizedMessageIds = Set<String>()
    var dates = [String]()
    var itemGroups = [String: [ItemType]]()
    var wantsMoreInput = true
    
    required init() {
        
    }
    
    static func groupTitle(for item: ItemType) -> String {
        return DateFormatter.dateSimple.string(fromRFC3339: item.createdAt) ?? ""
    }
    
    func input(items: [ItemType], didLoadEarliest: Bool) {
        categorizedMessageIds = Set(items.map({ $0.messageId }))
        for item in items {
            let title = type(of: self).groupTitle(for: item)
            if itemGroups[title] != nil {
                itemGroups[title]!.append(item)
            } else {
                dates.append(title)
                itemGroups[title] = [item]
            }
        }
        wantsMoreInput = false
    }
    
}
