import UIKit

func ceil(_ size: CGSize) -> CGSize {
    return CGSize(width: ceil(size.width), height: ceil(size.height))
}

func round(_ size: CGSize) -> CGSize {
    return CGSize(width: round(size.width), height: round(size.height))
}

func round(_ point: CGPoint) -> CGPoint {
    return CGPoint(x: round(point.x), y: round(point.y))
}

func floor(_ point: CGPoint) -> CGPoint {
    return CGPoint(x: floor(point.x), y: floor(point.y))
}

extension CGPoint {
    
    static prefix func -(point: CGPoint) -> CGPoint {
        return CGPoint(x: -point.x, y: -point.y)
    }
    
    static func +(lhs: CGPoint, rhs: CGPoint) -> CGPoint {
        return CGPoint(x: lhs.x + rhs.x, y: lhs.y + rhs.y)
    }
    
    static func -(lhs: CGPoint, rhs: CGPoint) -> CGPoint {
        return CGPoint(x: lhs.x - rhs.x, y: lhs.y - rhs.y)
    }
    
    static func *(lhs: CGPoint, rhs: CGFloat) -> CGPoint {
        return CGPoint(x: lhs.x * rhs, y: lhs.y * rhs)
    }
    
    static func /(lhs: CGPoint, rhs: CGFloat) -> CGPoint {
        return CGPoint(x: lhs.x / rhs, y: lhs.y / rhs)
    }
    
}

// Keep these in the app target. In MixinFoundation, public CGSize functions crash
// the Swift 6.4 optimizer when it deserializes them for the app's Release build.
extension CGSize {

    static let blurHashThumbnail = CGSize(width: 32, height: 32)

    static func +(lhs: CGSize, rhs: CGSize) -> CGSize {
        return CGSize(width: lhs.width + rhs.width, height: lhs.height + rhs.height)
    }

    static func -(lhs: CGSize, rhs: CGSize) -> CGSize {
        return CGSize(width: lhs.width - rhs.width, height: lhs.height - rhs.height)
    }

    static func *(lhs: CGSize, rhs: CGFloat) -> CGSize {
        return CGSize(width: lhs.width * rhs, height: lhs.height * rhs)
    }

    static func /(lhs: CGSize, rhs: CGFloat) -> CGSize {
        return CGSize(width: lhs.width / rhs, height: lhs.height / rhs)
    }

    func rect(fittingSize containerSize: CGSize) -> CGRect {
        let containerRatio = containerSize.width / containerSize.height
        let myRatio = width / height
        let size: CGSize, origin: CGPoint
        if myRatio > containerRatio {
            size = CGSize(width: containerSize.width, height: ceil(containerSize.width / myRatio))
            origin = CGPoint(x: 0, y: (containerSize.height - size.height) / 2)
        } else {
            size = CGSize(width: ceil(containerSize.height * myRatio), height: containerSize.height)
            origin = CGPoint(x: (containerSize.width - size.width) / 2, y: 0)
        }
        return CGRect(origin: origin, size: size)
    }

    func sizeThatFits(_ canvasSize: CGSize) -> CGSize {
        let containerRatio = canvasSize.width / canvasSize.height
        let myRatio = width / height
        let size: CGSize
        if myRatio > containerRatio {
            size = CGSize(width: canvasSize.width, height: round(canvasSize.width / myRatio))
        } else {
            size = CGSize(width: round(canvasSize.height * myRatio), height: canvasSize.height)
        }
        return size
    }

    func sizeThatFills(_ canvasSize: CGSize) -> CGSize {
        let containerRatio = canvasSize.width / canvasSize.height
        let myRatio = width / height
        let size: CGSize
        if myRatio > containerRatio {
            size = CGSize(width: round(canvasSize.height * myRatio), height: canvasSize.height)
        } else {
            size = CGSize(width: canvasSize.width, height: round(canvasSize.width / myRatio))
        }
        return size
    }

}

extension UIEdgeInsets {

    var horizontal: CGFloat {
        return left + right
    }
    
    var vertical: CGFloat {
        return top + bottom
    }
    
}

extension CGAffineTransform {
    
    static let italic = CGAffineTransform(a: 1, b: 0, c: tan(.pi / 14), d: 1, tx: 0, ty: 0).translatedBy(x: 0, y: -1)
    
    static func transform(from: CGRect, to: CGRect) -> CGAffineTransform {
        let scaleWidth = to.width / from.width
        let scaleHeight = to.height / from.height
        let transform = CGAffineTransform.identity.translatedBy(x: to.midX - from.midX, y: to.midY - from.midY)
        return transform.scaledBy(x: scaleWidth, y: scaleHeight)
    }
    
}
