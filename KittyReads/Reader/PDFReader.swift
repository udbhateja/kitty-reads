import ReadiumNavigator
import ReadiumShared
import SwiftUI

/// Readium's PDF view: the pages one under the other, scrolling down. A PDF doesn't
/// reflow, so "Aa" and the iPhone's text size don't change it, and the pages stay as
/// printed in dark mode. Only the gaps between them take the app's `page` color.
///
/// Tells `onMove` about every new place, so the reader reopens on the same page, and
/// `onPage` about the page on screen. Nothing is selected or sent anywhere (ticket 2.3.1).
/// A chapter picked in the list goes to its first page (ticket 2.3.3).
struct PDFReader: UIViewControllerRepresentable {
    let publication: Publication
    /// Where to open. nil opens on the first page.
    let start: ReadingPlace?
    /// A chapter picked in the list: its `link` is its first page (`PDFChapters.pageHref`).
    var jump: ChapterJump? = nil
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
            // A jump from before is already done: the place it went to is `start`.
            context.coordinator.lastJump = jump?.serial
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
        guard let navigator = controller as? PDFNavigatorViewController else { return }

        if let jump, jump.serial != coordinator.lastJump {
            coordinator.lastJump = jump.serial
            go(navigator, toPage: jump.link.flatMap(PDFChapters.page(of:)) ?? jump.file + 1)
        }

        guard coordinator.colorScheme != colorScheme else { return }
        coordinator.colorScheme = colorScheme
        navigator.submitPreferences(preferences)
    }

    /// Shows the top of `page`, from 1.
    private func go(_ navigator: PDFNavigatorViewController, toPage page: Int) {
        guard let file = navigator.publication.readingOrder.first else { return }
        let locator = Locator(href: file.url(), mediaType: file.mediaType ?? .pdf, locations: .init(fragments: ["page=\(page)"]))
        Task { @MainActor in _ = await navigator.go(to: locator, options: NavigatorGoOptions()) }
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
        /// The last chapter jump done, so each is done once.
        var lastJump: Int?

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
