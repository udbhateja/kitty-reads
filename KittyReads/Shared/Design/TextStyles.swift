import SwiftUI

// Font names, checked in the iOS simulator on 25 Dec 2026.
// A wrong name falls back to the system font without an error.
//
// Both files are variable fonts from Google Fonts: one file holds every weight.
// On iOS only the default weight loads by name, so each style picks its
// weight with `.weight()`. Names like "AnekLatin-Bold" do NOT work.
//
// Info.plist needs:
//   <key>UIAppFonts</key>
//   <array>
//     <string>AnekLatin[wdth,wght].ttf</string>
//     <string>AtkinsonHyperlegibleNext[wght].ttf</string>
//   </array>
enum FontName {
    static let anek = "AnekLatin-Medium"
    static let atkinson = "AtkinsonHyperlegibleNext-Regular"
}

// One text style from DESIGN.md, section 2.
// Size and line height are the smallest values. Both grow with the
// iPhone's text size setting.
struct TextStyle: Sendable {
    let fontName: String
    /// ExtraBold is `.heavy`, Bold `.bold`, SemiBold `.semibold`, Medium `.medium`, Regular `.regular`.
    let weight: Font.Weight
    let size: CGFloat
    let lineHeight: CGFloat
    let growsWith: Font.TextStyle

    var font: Font {
        Font.custom(fontName, size: size, relativeTo: growsWith).weight(weight)
    }

    static let memberName = TextStyle(fontName: FontName.anek, weight: .heavy, size: 34, lineHeight: 36, growsWith: .largeTitle)
    static let screenTitle = TextStyle(fontName: FontName.anek, weight: .heavy, size: 28, lineHeight: 34, growsWith: .title)
    static let chapterTitle = TextStyle(fontName: FontName.anek, weight: .heavy, size: 27, lineHeight: 29, growsWith: .title)
    static let quizQuestion = TextStyle(fontName: FontName.anek, weight: .bold, size: 24, lineHeight: 30, growsWith: .title2)
    static let greeting = TextStyle(fontName: FontName.anek, weight: .medium, size: 22, lineHeight: 30, growsWith: .title2)
    static let mainButton = TextStyle(fontName: FontName.anek, weight: .heavy, size: 21, lineHeight: 26, growsWith: .title3)
    static let myQuestion = TextStyle(fontName: FontName.anek, weight: .bold, size: 21, lineHeight: 26, growsWith: .title3)
    static let answer = TextStyle(fontName: FontName.anek, weight: .medium, size: 20, lineHeight: 27, growsWith: .body)
    static let suggestion = TextStyle(fontName: FontName.anek, weight: .semibold, size: 18, lineHeight: 24, growsWith: .body)
    static let button = TextStyle(fontName: FontName.anek, weight: .bold, size: 17, lineHeight: 22, growsWith: .body)
    static let label = TextStyle(fontName: FontName.anek, weight: .semibold, size: 16, lineHeight: 20, growsWith: .callout)
    static let hint = TextStyle(fontName: FontName.anek, weight: .regular, size: 15, lineHeight: 20, growsWith: .subheadline)
    static let quote = TextStyle(fontName: FontName.atkinson, weight: .regular, size: 15, lineHeight: 20, growsWith: .subheadline)

    // The "Aa" button picks 18, 21 or 24. Line height keeps the 18 / 27 ratio.
    static func bookText(_ size: BookTextSize = .normal) -> TextStyle {
        TextStyle(fontName: FontName.atkinson, weight: .regular, size: size.rawValue, lineHeight: size.rawValue * 1.5, growsWith: .body)
    }

    // Long chapter titles get smaller: up to 32 letters 27 pt, up to 60 23 pt, else 20 pt.
    static func chapterTitle(for title: String) -> TextStyle {
        let size: CGFloat = switch title.count {
        case ...32: 27
        case ...60: 23
        default: 20
        }
        return TextStyle(fontName: FontName.anek, weight: .heavy, size: size, lineHeight: size + 2, growsWith: .title)
    }
}

enum BookTextSize: CGFloat, CaseIterable, Sendable {
    case normal = 18
    case large = 21
    case largest = 24
}

private struct TextStyleModifier: ViewModifier {
    let style: TextStyle
    // The gap between lines grows with the text size too.
    @ScaledMetric private var lineGap: CGFloat

    init(style: TextStyle) {
        self.style = style
        _lineGap = ScaledMetric(wrappedValue: max(0, style.lineHeight - style.size), relativeTo: style.growsWith)
    }

    func body(content: Content) -> some View {
        content
            .font(style.font)
            .lineSpacing(lineGap)
    }
}

extension View {
    /// Use a text style from DESIGN.md: `Text("Ask").textStyle(.button)`.
    func textStyle(_ style: TextStyle) -> some View {
        modifier(TextStyleModifier(style: style))
    }
}
