import Foundation
import Testing

@testable import LivermoreKit

// Slice F1 (T6): what a treemap tile has room to say, and how many tiles show
// their move for six, seven and eight stocks at the default and the largest
// text size.

@Suite struct TileTextTests {
    @Test func thresholdsAtTheDefaultSize() {
        #expect(TileText.fitting(width: 120, height: 90) == .full)
        #expect(TileText.fitting(width: 80, height: 60) == .symbolAndMove)
        #expect(TileText.fitting(width: 42, height: 87) == .symbolAndMove)   // the narrow AAPL tile of T6
        #expect(TileText.fitting(width: 39, height: 87) == .symbolOnly)
        #expect(TileText.fitting(width: 130, height: 28) == .wide)
        #expect(TileText.fitting(width: 60, height: 28) == .symbolOnly)
    }

    @Test func thresholdsGrowWithTextSize() {
        // Roomy at the default size is not roomy at three times the text size.
        #expect(TileText.fitting(width: 120, height: 90, scale: 1) == .full)
        #expect(TileText.fitting(width: 120, height: 90, scale: 3) == .symbolOnly)
        #expect(TileText.fitting(width: 130, height: 110, scale: 3) == .symbolAndMove)
    }

    /// The block is the full width less Today's insets (361 pt on a 390 pt
    /// phone) by a quarter of the screen (211 pt on the 17e). Weights are the
    /// demo list's: MSFT 1.0, NVDA 0.8, TSLA 0.7, GOOGL 0.5, AAPL 0.3, and
    /// three at the minimum (a stale normal day, or none).
    @Test func tilesShowingTheirMove() {
        let weights = [1.0, 0.8, 0.7, 0.5, 0.3, 0.25, 0.25, 0.25]
        let bounds = TileLayout.Rect(x: 0, y: 0, width: 361, height: 211)
        var report: [String] = []
        for count in [6, 7, 8] {
            for (label, scale) in [("default", 1.0), ("AX5", 40.0 / 12.0)] {
                // At accessibility sizes the block is twice as tall.
                let tall = TileLayout.Rect(x: 0, y: 0, width: 361, height: scale > 1 ? 422 : 211)
                let rects = TileLayout.squarify(Array(weights.prefix(count)), in: tall)
                let showing = rects.filter { TileText.fitting(width: $0.width, height: $0.height, scale: scale).showsMove }.count
                report.append("\(count) stocks, \(label): \(showing) of \(count) show the move")
            }
        }
        print(report.joined(separator: "\n"))
        let rects6 = TileLayout.squarify(Array(weights.prefix(6)), in: bounds)
        #expect(rects6.allSatisfy { TileText.fitting(width: $0.width, height: $0.height).showsMove })
    }
}
