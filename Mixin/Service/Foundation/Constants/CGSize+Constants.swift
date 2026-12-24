import Foundation

extension CGSize {
    
    static let avatar = CGSize(width: 1024, height: 1024)

}

func imageWithRatioMaybeAnArticle(_ ratio: CGSize) -> Bool {
    ratio.height / ratio.width > 3
}
