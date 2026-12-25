import Testing
import UIKit
@testable import KittyReads

@MainActor
struct SwipeBackTests {
    private let swipeBack = SwipeBack()
    private let gesture = UIPanGestureRecognizer()

    /// Whether a swipe would go back with these screens on the stack.
    private func goesBack(_ screens: [UIViewController]) -> Bool {
        let navigation = UINavigationController()
        navigation.setViewControllers(screens, animated: false)
        swipeBack.navigation = navigation
        return withExtendedLifetime(navigation) {
            swipeBack.gestureRecognizerShouldBegin(gesture)
        }
    }

    @Test func theFirstScreenHasNowhereToGo() {
        #expect(!goesBack([UIViewController()]))
    }

    @Test func aPushedScreenGoesBack() {
        #expect(goesBack([UIViewController(), UIViewController()]))
    }

    /// How a screen like the recording one says no.
    @Test func aScreenWithNoBackButtonStays() {
        let screen = UIViewController()
        screen.navigationItem.hidesBackButton = true

        #expect(!goesBack([UIViewController(), screen]))
    }

    @Test func theFlickStepsAsideForSwipeBackOnly() {
        let fingers = FingerWatcher { _ in } onFlick: { _ in }
        let back = UIPanGestureRecognizer()
        back.delegate = swipeBack
        let other = UIPanGestureRecognizer()

        #expect(fingers.canBePrevented(by: back))
        #expect(!fingers.gestureRecognizer(fingers, shouldRecognizeSimultaneouslyWith: back))
        #expect(!fingers.canBePrevented(by: other))
        #expect(fingers.gestureRecognizer(fingers, shouldRecognizeSimultaneouslyWith: other))
    }
}
