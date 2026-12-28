import SwiftUI

extension View {
    /// Leaves out the back button: a swipe from the left goes back. For people who can't swipe like that, the button stays.
    func goesBackWithSwipe() -> some View { modifier(SwipeBack()) }
}

private struct SwipeBack: ViewModifier {
    @Environment(\.accessibilityVoiceOverEnabled) private var hasVoiceOver
    @Environment(\.accessibilitySwitchControlEnabled) private var hasSwitchControl

    func body(content: Content) -> some View {
        content
            .navigationBarBackButtonHidden(!hasVoiceOver && !hasSwitchControl)
            .background(SwipeKeeper().accessibilityHidden(true))
    }
}

/// Without its back button, a page would also lose the swipe.
private struct SwipeKeeper: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Keeper { Keeper() }
    func updateUIViewController(_: Keeper, context: Context) {}

    final class Keeper: UIViewController, UIGestureRecognizerDelegate {
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            // One starts at the edge, the other anywhere on the page.
            for swipe in [navigationController?.interactivePopGestureRecognizer, navigationController?.interactiveContentPopGestureRecognizer] {
                swipe?.delegate = self
                swipe?.isEnabled = true
            }
        }

        /// On the first page there is nothing to go back to, and trying would freeze the app.
        func gestureRecognizerShouldBegin(_: UIGestureRecognizer) -> Bool {
            guard let navigationController else { return false }
            return navigationController.viewControllers.count > 1 && navigationController.transitionCoordinator == nil
        }
    }
}
