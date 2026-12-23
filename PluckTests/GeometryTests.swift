import CoreGraphics
import Testing
@testable import Pluck

@Suite("Coordinate conversion")
struct ScreenCoordinateSpaceTests {
    let space = ScreenCoordinateSpace(primaryDisplayHeight: 1080)

    @Test func flipsAroundThePrimaryDisplay() {
        let ax = CGRect(x: 100, y: 100, width: 50, height: 20)
        let appKit = space.appKitRect(fromAccessibility: ax)
        #expect(appKit == CGRect(x: 100, y: 960, width: 50, height: 20))
        #expect(space.accessibilityRect(fromAppKit: appKit) == ax)
        #expect(space.appKitPoint(fromAccessibility: CGPoint(x: 10, y: 0)) == CGPoint(x: 10, y: 1080))
        #expect(space.accessibilityPoint(fromAppKit: CGPoint(x: 10, y: 1080)) == CGPoint(x: 10, y: 0))
    }

    @Test func displayAboveThePrimaryHasNegativeAccessibilityY() {
        // Secondary display stacked above the primary: AppKit y 1080…2520.
        let ax = CGRect(x: 100, y: -1400, width: 10, height: 10)
        let appKit = space.appKitRect(fromAccessibility: ax)
        #expect(appKit.minY == 2470)
        #expect(CGRect(x: 0, y: 1080, width: 2560, height: 1440).contains(appKit))
    }

    @Test func displayToTheLeftKeepsNegativeX() {
        let ax = CGRect(x: -1800, y: 200, width: 40, height: 18)
        let appKit = space.appKitRect(fromAccessibility: ax)
        #expect(appKit.minX == -1800)
        #expect(CGRect(x: -1920, y: 0, width: 1920, height: 1080).contains(appKit))
    }
}

@Suite("Selection geometry validation")
struct SelectionGeometryResolverTests {
    let resolver = SelectionGeometryResolver(
        coordinateSpace: ScreenCoordinateSpace(primaryDisplayHeight: 1080),
        displays: [DisplayGeometry(frame: CGRect(x: 0, y: 0, width: 1920, height: 1080), visibleFrame: CGRect(x: 0, y: 0, width: 1920, height: 1050), backingScaleFactor: 2)]
    )

    @Test func acceptsBelievableBounds() {
        let anchor = resolver.anchor(for: .init(selectionBounds: CGRect(x: 200, y: 300, width: 120, height: 18)), pointer: .zero)
        #expect(anchor == .selection(bounds: CGRect(x: 200, y: 762, width: 120, height: 18), firstLine: nil, lastLine: nil))
    }

    @Test func rejectsBogusBoundsAndFallsBack() {
        #expect(resolver.validated(.zero) == nil)
        #expect(resolver.validated(CGRect(x: 0, y: 0, width: 1, height: 1)) == nil)
        #expect(resolver.validated(CGRect(x: 5000, y: 5000, width: 10, height: 10)) == nil)
        #expect(resolver.validated(CGRect(x: 0, y: 0, width: 1920, height: 9000)) == nil)
        #expect(resolver.validated(CGRect(x: CGFloat.nan, y: 0, width: 10, height: 10)) == nil)
        let pointer = CGPoint(x: 50, y: 60)
        #expect(resolver.anchor(for: .init(selectionBounds: .zero), pointer: pointer) == .pointer(pointer))
    }

    @Test func fallsBackToCaret() {
        let anchor = resolver.anchor(for: .init(selectionBounds: nil, caretBounds: CGRect(x: 300, y: 400, width: 0, height: 16)), pointer: .zero)
        #expect(anchor == .caret(CGRect(x: 300, y: 664, width: 0, height: 16)))
    }
}

@Suite("Quick Strip placement")
struct QuickStripPlacementTests {
    let placement = QuickStripPlacement()
    let size = CGSize(width: 250, height: 44)
    let primary = DisplayGeometry(frame: CGRect(x: 0, y: 0, width: 1920, height: 1080), visibleFrame: CGRect(x: 0, y: 70, width: 1920, height: 985), backingScaleFactor: 2)

    @Test func prefersAboveTheSelection() throws {
        let selection = CGRect(x: 800, y: 500, width: 100, height: 18)
        let result = try #require(placement.place(stripSize: size, anchor: .selection(bounds: selection, firstLine: nil, lastLine: nil), pointer: CGPoint(x: 850, y: 505), displays: [primary], preference: .automatic))
        #expect(result.edge == .above)
        #expect(result.stripFrame.minY == selection.maxY + placement.gap)
        #expect(result.stripFrame.midX == selection.midX)
        #expect(!result.stripFrame.intersects(selection))
    }

    @Test func goesBelowWhenThereIsNoRoomAbove() throws {
        let selection = CGRect(x: 800, y: 1030, width: 100, height: 18)
        let result = try #require(placement.place(stripSize: size, anchor: .selection(bounds: selection, firstLine: nil, lastLine: nil), pointer: .zero, displays: [primary], preference: .automatic))
        #expect(result.edge == .below)
        #expect(result.stripFrame.maxY == selection.minY - placement.gap)
    }

    @Test func honorsBelowPreferenceUnlessItDoesNotFit() throws {
        let selection = CGRect(x: 800, y: 500, width: 100, height: 18)
        let below = try #require(placement.place(stripSize: size, anchor: .selection(bounds: selection, firstLine: nil, lastLine: nil), pointer: .zero, displays: [primary], preference: .below))
        #expect(below.edge == .below)
        let nearBottom = CGRect(x: 800, y: 90, width: 100, height: 18)
        let flipped = try #require(placement.place(stripSize: size, anchor: .selection(bounds: nearBottom, firstLine: nil, lastLine: nil), pointer: .zero, displays: [primary], preference: .below))
        #expect(flipped.edge == .above)
    }

    @Test func clampsInsideTheVisibleFrameAtEveryEdge() throws {
        let visible = primary.visibleFrame.insetBy(dx: placement.margin, dy: placement.margin)
        let anchors: [CGRect] = [
            CGRect(x: 1910, y: 500, width: 8, height: 18),
            CGRect(x: 0, y: 500, width: 8, height: 18),
            CGRect(x: 900, y: 1050, width: 50, height: 18),
            CGRect(x: 900, y: 71, width: 50, height: 18),
        ]
        for anchor in anchors {
            let result = try #require(placement.place(stripSize: size, anchor: .selection(bounds: anchor, firstLine: nil, lastLine: nil), pointer: .zero, displays: [primary], preference: .automatic))
            #expect(visible.contains(result.stripFrame), "\(anchor) → \(result.stripFrame)")
        }
    }

    @Test func usesTheDisplayContainingTheSelection() throws {
        let left = DisplayGeometry(frame: CGRect(x: -2560, y: -200, width: 2560, height: 1440), visibleFrame: CGRect(x: -2560, y: -200, width: 2560, height: 1415), backingScaleFactor: 1)
        let selection = CGRect(x: -2555, y: 1000, width: 40, height: 18)
        let result = try #require(placement.place(stripSize: size, anchor: .selection(bounds: selection, firstLine: nil, lastLine: nil), pointer: .zero, displays: [primary, left], preference: .automatic))
        #expect(result.display == left)
        #expect(left.visibleFrame.contains(result.stripFrame))
        #expect(result.stripFrame.minX >= left.visibleFrame.minX + placement.margin)
    }

    @Test func multiLineSelectionsUseFirstAndLastLines() throws {
        let bounds = CGRect(x: 400, y: 300, width: 600, height: 200)
        let first = CGRect(x: 400, y: 482, width: 600, height: 18)
        let last = CGRect(x: 400, y: 300, width: 600, height: 18)
        let above = try #require(placement.place(stripSize: size, anchor: .selection(bounds: bounds, firstLine: first, lastLine: last), pointer: CGPoint(x: 900, y: 490), displays: [primary], preference: .above))
        #expect(above.stripFrame.minY == first.maxY + placement.gap)
        // Follows the pointer across a wide selection.
        #expect(abs(above.stripFrame.midX - 900) < 1)
        let below = try #require(placement.place(stripSize: size, anchor: .selection(bounds: bounds, firstLine: first, lastLine: last), pointer: .zero, displays: [primary], preference: .below))
        #expect(below.stripFrame.maxY == last.minY - placement.gap)
    }

    @Test func pointerFallbackKeepsClearOfThePointer() throws {
        let pointer = CGPoint(x: 600, y: 600)
        let result = try #require(placement.place(stripSize: size, anchor: .pointer(pointer), pointer: pointer, displays: [primary], preference: .automatic))
        #expect(result.stripFrame.minY > pointer.y + 10)
    }

    @Test func alignsToThePixelGrid() throws {
        let selection = CGRect(x: 800.3, y: 500.2, width: 100.1, height: 18)
        let result = try #require(placement.place(stripSize: size, anchor: .selection(bounds: selection, firstLine: nil, lastLine: nil), pointer: .zero, displays: [primary], preference: .automatic))
        #expect((result.stripFrame.minX * 2).rounded() == result.stripFrame.minX * 2)
        #expect((result.stripFrame.minY * 2).rounded() == result.stripFrame.minY * 2)
    }

    @Test func expandedCanvasKeepsTheStripInPlace() {
        let strip = CGRect(x: 1800, y: 500, width: 100, height: 44)
        let visible = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let up = QuickStripPlacement.expandedCanvas(stripFrame: strip, shelfSize: CGSize(width: 300, height: 200), spacing: 8, edge: .above, visibleFrame: visible)
        #expect(up.canvas.minY == strip.minY)
        #expect(up.canvas.maxX <= visible.maxX)
        #expect(up.canvas.minX + up.stripOrigin.x == strip.minX)
        let down = QuickStripPlacement.expandedCanvas(stripFrame: strip, shelfSize: CGSize(width: 300, height: 200), spacing: 8, edge: .below, visibleFrame: visible)
        #expect(down.canvas.maxY == strip.maxY)
        #expect(down.stripOrigin.y == 0)
    }

    @Test func layoutSizesAreDeterministic() {
        let metrics = QuickStripMetrics.standard
        let row = QuickStripLayout.stripRowSize(actionCount: 5, hasOverflow: true, metrics: metrics)
        #expect(row.height == metrics.stripHeight)
        #expect(row.width == metrics.inset * 2 + 5 * metrics.buttonWidth + 4 * metrics.buttonSpacing + metrics.beadSpacing + metrics.beadDiameter)
        #expect(metrics.stripHeight >= 42 && metrics.stripHeight <= 48)
        for size in InterfaceSize.allCases {
            let m = QuickStripMetrics.forSize(size)
            #expect(m.innerCornerRadius == m.cornerRadius - m.inset)
            #expect(m.buttonHeight >= 32, "Pointer target too small for \(size)")
        }
    }
}
