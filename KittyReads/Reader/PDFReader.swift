import ReadiumNavigator
import ReadiumShared
import SwiftUI

/// Readium's PDF view: the pages one under the other, scrolling down. A PDF doesn't
/// reflow, so "Aa" and the iPhone's text size don't change it, and the pages stay as
/// printed in dark mode. Only the gaps between them take the app's `page` color.
///
/// Tells `onMove` about every new place, so the reader reopens on the same page, and
/// `onPage` about the page on screen. Nothing is selected or sent anywhere (ticket 2.3.1).
struct PDFReader: UIViewControllerRepresentable {
    let publication: Publication
    /// Where to open. nil opens on the first page.
    let start: ReadingPlace?
    let onMove: (ReadingPlace) -> Void
    /// The page on screen, from 1.
    let onPage: (Int) -> Void

    @Environment(\.colorScheme) private var colorScheme

    func makeCoordinator() -> Coordinator {
        Coordinator(onMove: onMove, onPage: onPage)
    }

    func makeUIViewController(context: Context) -> UIViewController {
        do {
            let navigator = try PDFNavigatorViewController(
                publication: publication,
                initialLocation: start?.readiumLocator,
                config: PDFNavigatorViewController.Configuration(
                    preferences: preferences,
                    // The iPhone's own menu over a selection: Copy and Look Up, as in an EPUB.
                    editingActions: [.copy, .lookup]
                )
            )
            navigator.delegate = context.coordinator
            context.coordinator.colorScheme = colorScheme
            return navigator
        } catch {
            // ReadiumBookOpener opened it already, so this shouldn't happen.
            // The page stays empty rather than crash.
            return UIViewController()
        }
    }

    func updateUIViewController(_ controller: UIViewController, context: Context) {
        let coordinator = context.coordinator
        coordinator.onMove = onMove
        coordinator.onPage = onPage
        guard let navigator = controller as? PDFNavigatorViewController, coordinator.colorScheme != colorScheme else { return }
        coordinator.colorScheme = colorScheme
        navigator.submitPreferences(preferences)
    }

    private var preferences: PDFPreferences {
        PDFPreferences(
            backgroundColor: ReadiumNavigator.Color(uiColor: UIColor(resource: .page).resolvedColor(
                with: UITraitCollection(userInterfaceStyle: colorScheme == .dark ? .dark : .light)
            )),
            fit: .width,
            scroll: true,
            scrollAxis: .vertical
        )
    }

    final class Coordinator: PDFNavigatorDelegate {
        var onMove: (ReadingPlace) -> Void
        var onPage: (Int) -> Void
        var colorScheme: ColorScheme?

        init(onMove: @escaping (ReadingPlace) -> Void, onPage: @escaping (Int) -> Void) {
            self.onMove = onMove
            self.onPage = onPage
        }

        func navigator(_ navigator: any Navigator, locationDidChange locator: Locator) {
            if let position = locator.locations.position {
                onPage(position)
            }
            if let place = ReadingPlace(locator) {
                onMove(place)
            }
        }

        func navigator(_ navigator: any Navigator, presentError error: NavigatorError) {}
    }
}
