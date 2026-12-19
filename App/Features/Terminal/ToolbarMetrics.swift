import CoreGraphics

struct ToolbarMetrics: Sendable, Equatable {
    let rowHeight: CGFloat
    let keyHeight: CGFloat
    let keyFontSize: CGFloat
    let keyCornerRadius: CGFloat
    let glyphTarget: CGFloat
    let glyphPointSize: CGFloat

    static let phone = ToolbarMetrics(
        rowHeight: 48,
        keyHeight: 42,
        keyFontSize: 17,
        keyCornerRadius: 9,
        glyphTarget: 44,
        glyphPointSize: 17
    )

    static let pad = ToolbarMetrics(
        rowHeight: 62,
        keyHeight: 56,
        keyFontSize: 19,
        keyCornerRadius: 12,
        glyphTarget: 58,
        glyphPointSize: 22
    )

    static func metrics(isPad: Bool) -> ToolbarMetrics {
        isPad ? .pad : .phone
    }
}
