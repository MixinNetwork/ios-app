import Foundation

class SafeSet<Element> where Element : Hashable {

    private let queue = DispatchQueue(label: "one.mixin.services.set", attributes: .concurrent)
    private var elements = Set<Element>()

    init() {

    }

    init(_ arrayLiteral: [Element]) {
        queue.async(flags: .barrier) {
            self.elements = Set<Element>(arrayLiteral)
        }
    }

    func insert(_ newElement: Element) {
        queue.async(flags: .barrier) {
            self.elements.insert(newElement)
        }
    }

    func formUnion<S>(_ other: S) where Element == S.Element, S : Sequence {
        queue.async(flags: .barrier) {
            self.elements.formUnion(other)
        }
    }

    var count: Int {
        var result = 0
        queue.sync {
            result = self.elements.count
        }
        return result
    }

}

extension SafeSet where Element: Equatable {

    func contains(_ element: Element) -> Bool {
        var result = false
        queue.sync {
            result = self.elements.contains(element)
        }
        return result
    }

    func remove(_ element: Element) {
        queue.async(flags: .barrier) {
            self.elements.remove(element)
        }
   }
}

