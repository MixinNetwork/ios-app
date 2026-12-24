import UIKit
import os
import MixinFoundation

enum MarketColor: Codable {
    
    case rising
    case falling
    
    private static let cachedAppearance = OSAllocatedUnfairLock<MarketColorAppearance>(
        initialState: .greenUpRedDown
    )
    
    // TODO: Migrate to `UITraitDefinition` after the deployment target is updated to iOS 17.
    static var appearance: MarketColorAppearance {
        get {
            cachedAppearance.withLock { $0 }
        }
        set {
            cachedAppearance.withLock { $0 = newValue }
        }
    }
    
    var uiColor: UIColor {
        switch self {
        case .rising:
            switch Self.appearance {
            case .greenUpRedDown:
                R.color.market_green()!
            case .redUpGreenDown:
                R.color.market_red()!
            }
        case .falling:
            switch Self.appearance {
            case .greenUpRedDown:
                R.color.market_red()!
            case .redUpGreenDown:
                R.color.market_green()!
            }
        }
    }
    
    static func byValue(_ decimal: Decimal) -> MarketColor {
        decimal >= 0 ? .rising : .falling
    }
    
}
