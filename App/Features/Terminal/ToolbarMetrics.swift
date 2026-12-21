import CoreGraphics

struct ToolbarMetrics: Sendable, Equatable {
    let rowHeight: CGFloat
    let slotSize: CGFloat
    let keyFontSize: CGFloat
    let glyphPointSize: CGFloat
    let arrowPadGlyphPointSize: CGFloat
    let minimumScrollWidth: CGFloat
    let edgeFadeWidth: CGFloat

    static let sideMargin: CGFloat = 8
    static let capsuleGap: CGFloat = 6

    static let phone = ToolbarMetrics(
        rowHeight: 56,
        slotSize: 44,
        keyFontSize: 17,
        glyphPointSize: 17,
        arrowPadGlyphPointSize: 11,
        minimumScrollWidth: 132,
        edgeFadeWidth: 28
    )

    static let pad = ToolbarMetrics(
        rowHeight: 72,
        slotSize: 58,
        keyFontSize: 19,
        glyphPointSize: 22,
        arrowPadGlyphPointSize: 15,
        minimumScrollWidth: 174,
        edgeFadeWidth: 36
    )

    static func metrics(isPad: Bool) -> ToolbarMetrics {
        isPad ? .pad : .phone
    }
}
