import XCTest

/// Pins `SegmentSymbol.spacing`: the space around a segment's glyph only ever comes out of slack.
final class SegmentSymbolTests: XCTestCase {
    private func spacing(slack: CGFloat) -> (before: CGFloat, after: CGFloat) {
        let glyph = CGFloat(10)
        let label = CGFloat(20)
        return SegmentSymbol.spacing(glyphWidth: glyph, labelWidth: label, availableWidth: glyph + SegmentSymbol.appKitGap + label + slack)
    }

    func testNoSlackGivesNoSpace() {
        XCTAssertEqual(spacing(slack: 0).before, 0)
        XCTAssertEqual(spacing(slack: 0).after, 0)
    }

    func testNegativeSlackNeverGivesNegativeSpace() {
        XCTAssertEqual(spacing(slack: -5).before, 0)
        XCTAssertEqual(spacing(slack: -5).after, 0)
    }

    func testPlentyOfSlackGivesTheMarginsAndTheExtraGap() {
        let s = spacing(slack: 100)
        XCTAssertEqual(s.before, SegmentSymbol.margin)
        XCTAssertEqual(s.after, SegmentSymbol.margin + SegmentSymbol.extraGap)
    }

    func testSmallSlackIsSplitEvenly() {
        XCTAssertEqual(spacing(slack: 1).before, 0.5)
        XCTAssertEqual(spacing(slack: 1).after, 0.5)
    }

    func testSpaceNeverExceedsTheSlack() {
        for slack in stride(from: CGFloat(0), through: 6, by: 0.25) {
            let s = spacing(slack: slack)
            XCTAssertLessThanOrEqual(s.before + s.after, slack)
        }
    }
}
