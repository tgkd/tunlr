import CoreGraphics

struct ToolbarMetrics: Sendable, Equatable {
    let rowHeight: CGFloat
    let keyHeight: CGFloat
    let keyFontSize: CGFloat
    let keyCornerRadius: CGFloat
    let glyphTarget: CGFloat
    let glyphPointSize: CGFloat
    let arrowPadSize: CGFloat
    let arrowPadGlyphPointSize: CGFloat
    let minimumScrollWidth: CGFloat
    let edgeFadeWidth: CGFloat
    let glyphGap: CGFloat

    static let phone = ToolbarMetrics(
        rowHeight: 48,
        keyHeight: 42,
        keyFontSize: 17,
        keyCornerRadius: 9,
        glyphTarget: 44,
        glyphPointSize: 17,
        arrowPadSize: 42,
        arrowPadGlyphPointSize: 11,
        minimumScrollWidth: 120,
        edgeFadeWidth: 16,
        glyphGap: 4
    )

    static let pad = ToolbarMetrics(
        rowHeight: 62,
        keyHeight: 56,
        keyFontSize: 19,
        keyCornerRadius: 12,
        glyphTarget: 58,
        glyphPointSize: 22,
        arrowPadSize: 56,
        arrowPadGlyphPointSize: 15,
        minimumScrollWidth: 180,
        edgeFadeWidth: 24,
        glyphGap: 6
    )

    static func metrics(isPad: Bool) -> ToolbarMetrics {
        isPad ? .pad : .phone
    }
}
