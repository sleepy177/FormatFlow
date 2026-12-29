import SwiftUI
enum LayoutMetrics {
    static let pageInset: CGFloat = 24
    static let gap: CGFloat = 12
    static let sectionGap: CGFloat = 24
    static let cardInset: CGFloat = 16
    static let cardRadius: CGFloat = 24
    static let contentWidth: CGFloat = 680
    static let iconSize: CGFloat = 32
    static let controlHeight: CGFloat = 44
    static func innerRadius(outer: CGFloat, inset: CGFloat) -> CGFloat { max(0, outer - inset) }
    static var cardShape: RoundedRectangle { RoundedRectangle(cornerRadius: cardRadius, style: .continuous) }
}
