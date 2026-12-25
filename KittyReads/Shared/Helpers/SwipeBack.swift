import SwiftUI
import UIKit

extension View {
    /// Keeps iOS's swipe from the left edge to go back, on screens that hide the system's bar.
    /// Set once, on the navigation stack's first screen.
    /// A screen that must not be left by a swipe adds `.navigationBarBackButtonHidden()`.
    func keepsSwipeBack() -> some View {
        background { SwipeBackSetter() }
    }
}

/// Hiding the navigation bar also switches off the back gesture, because iOS's own
/// delegate then says no. This one says yes when there is a screen to go back to.
final class SwipeBack: NSObject, UIGestureRecognizerDelegate {
    weak var navigation: UINavigationController?

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let navigation, navigation.viewControllers.count > 1,
              // A swipe in the middle of a push or a pop can leave the stack stuck.
              navigation.transitionCoordinator == nil,
              let top = navigation.topViewController
        else { return false }
        return !top.navigationItem.hidesBackButton
    }
}

/// Finds the navigation stack and gives its back gesture our delegate.
private struct SwipeBackSetter: UIViewControllerRepresentable {
    func makeCoordinator() -> SwipeBack { SwipeBack() }

    func makeUIViewController(context: Context) -> Finder {
        Finder(swipeBack: context.coordinator)
    }

    func updateUIViewController(_ controller: Finder, context: Context) {}

    final class Finder: UIViewController {
        private let swipeBack: SwipeBack

        init(swipeBack: SwipeBack) {
            self.swipeBack = swipeBack
            super.init(nibName: nil, bundle: nil)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("Only made in code.") }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            guard let navigationController else { return }
            swipeBack.navigation = navigationController
            navigationController.interactivePopGestureRecognizer?.delegate = swipeBack
        }
    }
}
