import CoreGraphics
import Testing
@testable import KittyReads

struct FlickTests {
    private let start = CGPoint(x: 200, y: 400)

    @Test(arguments: [
        (-80.0, 0.0, Flick.left),
        (80.0, 0.0, Flick.right),
        (-90.0, 50.0, Flick.left), // a thumb's arc
    ])
    func aQuickSidewaysStrokeIsAFlick(across: CGFloat, down: CGFloat, flick: Flick) {
        let end = CGPoint(x: start.x + across, y: start.y + down)
        #expect(Flick(from: start, to: end, duration: 0.2) == flick)
    }

    @Test(arguments: [
        (-40.0, 0.0, 0.2), // too short
        (-80.0, 60.0, 0.2), // a slanted scroll
        (0.0, -300.0, 0.2), // scrolling
        (-200.0, 0.0, 0.8), // a slow drag, like picking out text
    ])
    func anythingElseIsNot(across: CGFloat, down: CGFloat, duration: Double) {
        let end = CGPoint(x: start.x + across, y: start.y + down)
        #expect(Flick(from: start, to: end, duration: duration) == nil)
    }
}
