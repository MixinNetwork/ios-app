import Foundation

class Counter {
    
    private(set) var value: Int
    
    var advancedValue: Int {
        value += 1
        return value
    }
    
    init(value: Int) {
        self.value = value
    }
    
}
