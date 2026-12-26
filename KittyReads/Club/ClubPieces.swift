import SwiftUI

/// The `blueHeader` with a straight edge, used above word tabs:
/// back arrow, the title in `screenTitle`, and an optional line under it in `hint`.
/// Long words are cut with "…". The blue runs behind the status bar.
///
/// With very large text the words don't fit beside the arrow, so they go under it,
/// in full, as in the reader's header (3.5).
struct StraightHeader: View {
    let title: String
    /// The club's book, under the club's name.
    var subtitle: String?
    let onBack: () -> Void

    @ScaledMetric(relativeTo: .title) private var arrowSize: CGFloat = 22
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    back
                    names(inFull: true)
                        .padding(.leading, Spacing.screenEdge - 8)
                        .padding(.bottom, 4)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(spacing: 4) {
                    back
                    names(inFull: false)
                    Spacer(minLength: 0)
                }
            }
        }
        .foregroundStyle(Color.onColor)
        .padding(.leading, 8)
        .padding(.trailing, 16)
        .padding(.vertical, 6)
        .frame(minHeight: Size.thinHeader)
        .background(Color.blueHeader.ignoresSafeArea(edges: .top))
    }

    private var back: some View {
        Button(action: onBack) {
            Image(systemName: "chevron.left")
                .font(.system(size: arrowSize, weight: .bold))
                .frame(minWidth: Spacing.minTouch, minHeight: 48)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Back")
    }

    /// One line each with "…", or every word on as many lines as it takes.
    private func names(inFull: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .textStyle(.screenTitle)
                .lineLimit(inFull ? nil : 1)
                .fixedSize(horizontal: false, vertical: inFull)
                .accessibilityAddTraits(.isHeader)
            if let subtitle {
                Text(subtitle)
                    .textStyle(.hint)
                    .lineLimit(inFull ? nil : 1)
                    .fixedSize(horizontal: false, vertical: inFull)
            }
        }
    }
}

/// A section name, like "Name your club" or "Friends", as on Home.
struct ClubSectionName: View {
    let text: String

    var body: some View {
        Text(text)
            .textStyle(.mainButton)
            .foregroundStyle(Color.ink)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A friend's picture: a small paper square with the first letter of their name
/// (DESIGN.md, section 5, "Letter tile"). 44 pt in lists, 30 pt in the chat.
/// It is a picture, so VoiceOver skips it: the name is next to it.
struct LetterTile: View {
    let name: String
    let userID: UUID
    /// My own tile uses the colors of my messages.
    var isMe = false
    @ScaledMetric private var size: CGFloat

    init(name: String, userID: UUID, isMe: Bool = false, size: CGFloat) {
        self.name = name
        self.userID = userID
        self.isMe = isMe
        _size = ScaledMetric(wrappedValue: size, relativeTo: .body)
    }

    var body: some View {
        let colors = isMe ? (tile: Color.myMessage, letter: Color.onMyMessage) : Self.colors(for: userID)
        Text(Self.letter(of: name))
            .font(.custom(FontName.anek, fixedSize: size * 0.6).weight(.heavy))
            .foregroundStyle(colors.letter)
            .frame(width: size, height: size)
            .background(PaperShape(.button).fill(colors.tile))
            .modifier(DimTileInDark(isMe: isMe))
            .accessibilityHidden(true)
    }

    /// The first letter or number of the name, in capitals.
    static func letter(of name: String) -> String {
        guard let first = name.first(where: { $0.isLetter || $0.isNumber }) else { return "?" }
        return String(first).uppercased()
    }

    /// The four tile colors, by turn. The same friend always gets the same pair,
    /// so it is picked from the bytes of their ID, which never change.
    static func colors(for userID: UUID) -> (tile: Color, letter: Color) {
        let pairs: [(Color, Color)] = [
            (SceneColor.yellow, SceneColor.navy),
            (SceneColor.orange, SceneColor.navy),
            (SceneColor.paleBlue, SceneColor.navy),
            (SceneColor.pink, SceneColor.white),
        ]
        return pairs[colorIndex(for: userID)]
    }

    static func colorIndex(for userID: UUID) -> Int {
        let bytes = withUnsafeBytes(of: userID.uuid) { Array($0) }
        return bytes.reduce(0) { ($0 + Int($1)) % 4 }
    }
}

/// Friends' tiles are dimmed a little in dark mode, like member pictures. Mine isn't.
private struct DimTileInDark: ViewModifier {
    let isMe: Bool

    func body(content: Content) -> some View {
        if isMe {
            content
        } else {
            content.dimmedInDark()
        }
    }
}

/// The invite code, one `quiet` paper tile for each letter or number
/// (DESIGN.md, section 5, "Code tiles"). VoiceOver reads the row as one thing.
struct CodeTiles: View {
    let code: String

    private static let cuts: [CornerCuts] = [
        .button,
        CornerCuts(topLeft: CGSize(width: 3, height: 2), topRight: CGSize(width: 2, height: 2),
                   bottomRight: CGSize(width: 3, height: 3), bottomLeft: CGSize(width: 2, height: 2)),
        CornerCuts(topLeft: CGSize(width: 2, height: 2), topRight: CGSize(width: 3, height: 3),
                   bottomRight: CGSize(width: 2, height: 2), bottomLeft: CGSize(width: 2, height: 3)),
    ]

    var body: some View {
        HStack(spacing: 8) {
            ForEach(Array(code.enumerated()), id: \.offset) { index, character in
                Text(String(character))
                    .textStyle(.memberName)
                    .foregroundStyle(Color.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .frame(maxWidth: 50, minHeight: 60)
                    .background(PaperShape(Self.cuts[index % Self.cuts.count]).fill(Color.quiet))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.spokenCode(code))
    }

    /// "Invite code K T 7 Q 4 M".
    static func spokenCode(_ code: String) -> String {
        "Invite code " + code.map(String.init).joined(separator: " ")
    }
}

/// What the share sheet sends to friends.
enum ClubInvite {
    static func message(for club: Club) -> String {
        "Join my book club “\(club.name)” on Kitty Reads. Open “Start or join”, tap “Join with a code” and type \(club.inviteCode)."
    }
}

#Preview {
    VStack(alignment: .leading, spacing: 20) {
        StraightHeader(title: "Sunday Kitty", subtitle: "The Hound of the Baskervilles") {}
        StraightHeader(title: "The Very Long Name of Our Sunday Book Club", subtitle: "The Strange Case of Dr Jekyll and Mr Hyde") {}
        HStack {
            LetterTile(name: "Asha", userID: UUID(), size: 44)
            LetterTile(name: "Ritu", userID: UUID(), size: 44)
            LetterTile(name: "Neha", userID: UUID(), isMe: true, size: 30)
        }
        .padding(.horizontal, 24)
        CodeTiles(code: "KT7Q4M").padding(.horizontal, 24)
        Spacer()
    }
    .background(Color.page)
}

/// "Ask AI" (`blueButton`) and "Send" (`pinkAction`) in the club typing bar:
/// as tall as the bar, text in `mainButton`, no cut corners.
/// Turned off, it is `quiet` with `inkSoft` text.
struct ClubBarButtonStyle: ButtonStyle {
    var kind: PaperButtonKind = .main

    func makeBody(configuration: Configuration) -> some View {
        ClubBarButtonBody(configuration: configuration, kind: kind)
    }
}

private struct ClubBarButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let kind: PaperButtonKind

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.paperButtonIsLoading) private var isLoading

    var body: some View {
        let isOn = isEnabled || isLoading
        configuration.label
            .textStyle(.mainButton)
            // One line, so "Send" never breaks into "Sen d" with very large text.
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .foregroundStyle(isOn ? Color.onColor : Color.inkSoft)
            .padding(.horizontal, 14)
            .frame(minWidth: 80, maxHeight: .infinity)
            .background(isOn ? (kind == .main ? Color.pinkAction : Color.blueButton) : Color.quiet)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.85 : 1)
    }
}
