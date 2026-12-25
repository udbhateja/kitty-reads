import SwiftUI

// The app colors live in Colors.xcassets. Xcode makes `Color.page`, `Color.ink`
// and so on from it, so always use those names, never hex codes.
//
// The colors below are only for pictures and chapter scenes.
// They stay the same in dark mode (DESIGN.md, section 1).
enum SceneColor {
    static let pink = Color(hex: 0xD91C60)
    static let yellow = Color(hex: 0xFFC51F)
    static let blue = Color(hex: 0x1D3FC4)
    static let brightBlue = Color(hex: 0x2E55E0)
    static let navy = Color(hex: 0x14163F)
    static let orange = Color(hex: 0xF57A1F)
    static let paleBlue = Color(hex: 0xCFE0FF)
    static let paleYellow = Color(hex: 0xFFE79A)
    static let white = Color.white
}

// Sky and number color for a chapter scene.
struct ScenePair: Equatable {
    let sky: Color
    let number: Color

    static let mystery = ScenePair(sky: SceneColor.navy, number: SceneColor.yellow)
    static let loveStory = ScenePair(sky: SceneColor.paleBlue, number: SceneColor.pink)

    // "No scene" pairs, used by turn. Also used for paper covers.
    static let plain: [ScenePair] = [
        ScenePair(sky: SceneColor.yellow, number: SceneColor.pink),
        ScenePair(sky: SceneColor.pink, number: SceneColor.yellow),
        ScenePair(sky: SceneColor.paleBlue, number: SceneColor.pink),
    ]

    // The same ID always gives the same pair, so a book keeps its cover.
    static func plain(for id: Int) -> ScenePair {
        plain[abs(id % plain.count)]
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}
