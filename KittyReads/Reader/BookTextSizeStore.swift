import Foundation

/// Remembers the book text size the "Aa" box picked, on this phone, for every book.
///
/// DESIGN.md: "Aa" sets `bookText` to 18, 21 or 24. The iPhone's own text size
/// still works on top of it.
struct BookTextSizeStore {
    private let defaults: UserDefaults
    private static let key = "reader.bookTextSize"

    /// - Parameter defaults: `.standard` in the app, a separate suite in tests.
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// 18 until the reader picks another size. A value from an older app falls back to 18.
    var size: BookTextSize {
        get { BookTextSize(rawValue: CGFloat(defaults.double(forKey: Self.key))) ?? .normal }
        nonmutating set { defaults.set(Double(newValue.rawValue), forKey: Self.key) }
    }
}

extension BookTextSize {
    /// The next size for a tap on "Aa": 18, 21, 24, then 18 again.
    var next: BookTextSize {
        let all = Self.allCases
        guard let index = all.firstIndex(of: self) else { return .normal }
        return all[(index + 1) % all.count]
    }
}
