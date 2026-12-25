import CoreGraphics

// Spacing from DESIGN.md, section 3.
enum Spacing {
    static let screenEdge: CGFloat = 24
    static let betweenMessages: CGFloat = 14
    static let insideAnswer: CGFloat = 10
    static let betweenParagraphs: CGFloat = 9
    static let betweenSuggestions: CGFloat = 6
    static let betweenRows: CGFloat = 16
    static let stripVertical: CGFloat = 12
    static let stripHorizontal: CGFloat = 24
    static let minTouch: CGFloat = 44
}

// Fixed sizes from DESIGN.md. These are smallest sizes, not fixed heights.
enum Size {
    static let buttonHeight: CGFloat = 46
    static let thinHeader: CGFloat = 54
    static let memberTab: CGFloat = 54
    static let listRow: CGFloat = 58
    static let progressBar: CGFloat = 14
    static let talkBar: CGFloat = 76
    static let bigMemberPicture: CGFloat = 138
    static let coverWidth: CGFloat = 64
    static let coverHeight: CGFloat = 96
    static let shadowOffset: CGFloat = 5
}
