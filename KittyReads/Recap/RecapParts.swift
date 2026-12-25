import SwiftUI

/// A bottom bar with a torn edge, like the Find bar: the record bar, "Stop and make the recap",
/// and the Next bar in Names. Turned off, it is `quiet` with `inkSoft` words.
struct RecapBar: View {
    enum Look {
        /// `pinkAction`: the main action.
        case main
        /// `pinkLive`: while recording.
        case live
    }

    var icon: String?
    let title: String
    var look: Look = .main
    var isOn = true
    /// Same look, can't be tapped, and the words say what is happening.
    var isLoading = false
    let action: () -> Void

    @ScaledMetric(relativeTo: .title3) private var iconSize: CGFloat = 20

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: iconSize, weight: .heavy))
                        .accessibilityHidden(true)
                }
                Text(title)
                    .textStyle(.mainButton)
                    .multilineTextAlignment(.center)
            }
            .foregroundStyle(isOn || isLoading ? Color.onColor : Color.inkSoft)
            .padding(.horizontal, Spacing.screenEdge)
            .padding(.top, TornEdge.depth)
            .frame(maxWidth: .infinity, minHeight: 72)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isOn && !isLoading)
        .allowsHitTesting(!isLoading)
        .accessibilityAddTraits(isLoading ? .updatesFrequently : [])
        .background {
            // The shadow only moves up, onto the page.
            TornEdge(side: .top)
                .fill(fill)
                .compositingGroup()
                .shadow(color: .paperShadow, radius: 0, x: 0, y: -Size.shadowOffset)
                .ignoresSafeArea(edges: .bottom)
        }
    }

    private var fill: Color {
        guard isOn || isLoading else { return .quiet }
        return look == .live ? .pinkLive : .pinkAction
    }
}

/// The throw-away button: `trash.fill` in a 46 pt touch area, for the right edge of a header.
extension HeaderButton {
    static func throwAway(_ action: @escaping () -> Void) -> HeaderButton {
        HeaderButton(icon: "trash.fill", label: RecapWords.throwAway, action: action)
    }
}

/// A label row with a progress bar under it: "Voice 1 of 3", or the time left while recording.
struct RecapProgressRow: View {
    let text: String
    var trailing: String?
    let value: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    label
                    Spacer(minLength: 0)
                    trailingText
                }
                // Very large text: one under the other.
                VStack(alignment: .leading, spacing: 2) {
                    label
                    trailingText
                }
            }
            PaperProgressBar(value: value)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }

    private var label: some View {
        Text(text)
            .textStyle(.label)
            .foregroundStyle(Color.ink)
    }

    @ViewBuilder
    private var trailingText: some View {
        if let trailing {
            Text(trailing)
                .textStyle(.hint)
                .foregroundStyle(Color.inkSoft)
        }
    }
}

/// A person's tile in Names and in the recap. A friend gets their letter tile, I get mine,
/// and anyone else (a guest) a `track` tile with their first letter in `ink`.
struct PersonTile: View {
    enum Kind: Equatable {
        case me(name: String, userID: UUID)
        case friend(name: String, userID: UUID)
        case guest(name: String)
    }

    let kind: Kind
    let size: CGFloat

    var body: some View {
        switch kind {
        case .me(let name, let userID):
            LetterTile(name: name, userID: userID, isMe: true, size: size)
        case .friend(let name, let userID):
            LetterTile(name: name, userID: userID, size: size)
        case .guest(let name):
            GuestTile(name: name, size: size)
        }
    }
}

private struct GuestTile: View {
    let name: String
    @ScaledMetric private var size: CGFloat

    init(name: String, size: CGFloat) {
        self.name = name
        _size = ScaledMetric(wrappedValue: size, relativeTo: .body)
    }

    var body: some View {
        Text(LetterTile.letter(of: name))
            .font(.custom(FontName.anek, fixedSize: size * 0.6).weight(.heavy))
            .foregroundStyle(Color.ink)
            .frame(width: size, height: size)
            .background(PaperShape(.button).fill(Color.track))
            .accessibilityHidden(true)
    }
}

/// A name to pick for a voice (DESIGN.md, Names, "Name choice"): built like a quiz choice,
/// with the friend's tile (30 pt) and the name. Picked: `blueButton` with a check.
struct NameChoiceButton: View {
    let title: String
    /// No tile for "Someone else".
    let tile: PersonTile.Kind?
    let isPicked: Bool
    let cuts: CornerCuts
    let action: () -> Void

    @ScaledMetric(relativeTo: .body) private var iconSize: CGFloat = 20
    @ScaledMetric(relativeTo: .body) private var tileSpace: CGFloat = 30

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                if let tile {
                    PersonTile(kind: tile, size: 30)
                } else {
                    Color.clear.frame(width: tileSpace, height: 1)
                }
                Text(title)
                    .textStyle(.suggestion)
                    .multilineTextAlignment(.leading)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if isPicked {
                    Image(systemName: "checkmark")
                        .font(.system(size: iconSize, weight: .bold))
                        .accessibilityHidden(true)
                }
            }
            .foregroundStyle(isPicked ? Color.onColor : Color.blueText)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            .background(PaperShape(cuts).fill(isPicked ? Color.blueButton : Color.page))
            .overlay {
                if !isPicked {
                    PaperShape(cuts).stroke(Color.blueText, lineWidth: 2).padding(1)
                }
            }
            .contentShape(PaperShape(cuts))
        }
        .buttonStyle(NamePressStyle())
        .accessibilityLabel(title)
        .accessibilityAddTraits(isPicked ? .isSelected : [])
    }
}

private struct NamePressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.85 : 1)
    }
}

/// Listen or Stop, as in the AI chat: a normal paper button with less room at the sides.
struct ClipListenButton: View {
    let isPlaying: Bool
    let action: () -> Void

    @ScaledMetric(relativeTo: .body) private var iconSize: CGFloat = 14

    var body: some View {
        Button(action: action) {
            // "Listen" sets the size, so the button doesn't move.
            label(icon: "play.fill", text: "Listen")
                .opacity(isPlaying ? 0 : 1)
                .overlay {
                    if isPlaying { label(icon: "stop.fill", text: "Stop") }
                }
                .textStyle(.button)
                .foregroundStyle(Color.onColor)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .frame(minWidth: Spacing.minTouch, minHeight: Size.buttonHeight)
                .background(PaperShape(.button).fill(Color.blueButton))
                .contentShape(PaperShape(.button))
        }
        .buttonStyle(NamePressStyle())
        .accessibilityLabel(isPlaying ? "Stop the voice" : "Listen to this voice")
    }

    private func label(icon: String, text: String) -> some View {
        HStack(spacing: 7) {
            Image(systemName: icon)
                .font(.system(size: iconSize, weight: .bold))
            Text(text)
        }
    }
}

/// The four bars of the mic as big paper pieces: each 40 pt wide, the tallest 140 pt,
/// with a paper shadow. They go up and down while recording (0.8 s).
/// With Reduce Motion on they stay still; the header still says "Recording".
struct BigBars: View {
    var isMoving = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Each bar's height, as part of the tallest, and when it starts moving.
    private static let bars: [(height: CGFloat, delay: Double)] = [(0.3, 0), (1, 0.15), (0.72, 0.3), (0.42, 0.45)]
    private static let cuts: [CornerCuts] = [
        CornerCuts(topLeft: CGSize(width: 2, height: 3), topRight: CGSize(width: 3, height: 1),
                   bottomRight: CGSize(width: 1, height: 3), bottomLeft: CGSize(width: 3, height: 2)),
        CornerCuts(topLeft: CGSize(width: 3, height: 1), topRight: CGSize(width: 1, height: 4),
                   bottomRight: CGSize(width: 3, height: 2), bottomLeft: CGSize(width: 1, height: 4)),
        CornerCuts(topLeft: CGSize(width: 1, height: 3), topRight: CGSize(width: 3, height: 2),
                   bottomRight: CGSize(width: 2, height: 1), bottomLeft: CGSize(width: 2, height: 3)),
        CornerCuts(topLeft: CGSize(width: 3, height: 2), topRight: CGSize(width: 2, height: 3),
                   bottomRight: CGSize(width: 3, height: 3), bottomLeft: CGSize(width: 1, height: 1)),
    ]
    private static let tallest: CGFloat = 140

    var body: some View {
        TimelineView(.animation(paused: reduceMotion || !isMoving)) { timeline in
            HStack(alignment: .center, spacing: 14) {
                ForEach(Self.bars.indices, id: \.self) { index in
                    let bar = Self.bars[index]
                    PaperShape(Self.cuts[index])
                        .fill(Color.onColor)
                        .frame(width: 40, height: Self.tallest * bar.height * scale(at: timeline.date, delay: bar.delay))
                }
            }
            .frame(height: Self.tallest)
            .paperShadow()
        }
        .accessibilityHidden(true)
    }

    /// From 55% up to full height and back, smoothly.
    private func scale(at date: Date, delay: Double) -> CGFloat {
        guard !reduceMotion, isMoving else { return 1 }
        let phase = (date.timeIntervalSinceReferenceDate - delay) / 0.8
        return 0.55 + 0.45 * (0.5 - 0.5 * cos(2 * .pi * phase))
    }
}

/// Still `track` shapes where the parts of Names will be: the progress bar, a bar for the
/// question, a bar for the hint and five choices. No spinner.
struct NamesPlaceholder: View {
    let text: String

    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(text)
                .textStyle(.label)
                .foregroundStyle(Color.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.updatesFrequently)

            VStack(alignment: .leading, spacing: 0) {
                PaperPlaceholder(height: Size.progressBar)
                    .padding(.top, 6)
                PaperPlaceholder(widthFraction: 0.55, height: 20)
                    .padding(.top, 24)
                PaperPlaceholder(widthFraction: 0.8, height: 13)
                    .padding(.top, 12)
                VStack(spacing: 10) {
                    ForEach(0..<5, id: \.self) { index in
                        PaperShape(ChoiceButton.cuts[index % ChoiceButton.cuts.count])
                            .fill(Color.track)
                            .frame(height: 56 * scale)
                    }
                }
                .padding(.top, 20)
            }
            .accessibilityHidden(true)
        }
        .padding(.top, 16)
        .padding(.horizontal, Spacing.screenEdge)
    }
}

/// Who a name in a recap is, for the tile and for "You".
enum RecapPeople {
    /// A friend in the club with that name gets their tile; my own name becomes "You".
    /// Anyone else, such as "Guest", gets a guest tile.
    static func tile(for name: String, in room: ClubRoom) -> (title: String, tile: PersonTile.Kind) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = room.members.filter { $0.name.trimmingCharacters(in: .whitespacesAndNewlines) == trimmed }
        if let me = matches.first(where: { $0.userID == room.myUserID }) {
            return (RecapWords.you, .me(name: me.name, userID: me.userID))
        }
        if let friend = matches.first {
            return (friend.name, .friend(name: friend.name, userID: friend.userID))
        }
        return (trimmed, .guest(name: trimmed))
    }
}
