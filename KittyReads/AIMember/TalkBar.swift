import SwiftUI

/// The talk bar at the bottom of the chat, with the keyboard button on its right
/// (DESIGN.md, AI chat, "Talk bar"). 76 pt above the safe area.
struct TalkBar: View {
    let state: TalkBarState
    let onPress: () -> Void
    let onRelease: (_ inside: Bool) -> Void
    let onTap: () -> Void
    let onCancel: () -> Void
    let onKeyboard: () -> Void

    @ScaledMetric(relativeTo: .title3) private var iconSize: CGFloat = 26
    @State private var isDown = false

    var body: some View {
        HStack(spacing: 0) {
            talkArea
            sideButton
        }
        .frame(minHeight: Size.talkBar)
        .fixedSize(horizontal: false, vertical: true)
        // Past this size "Tap or hold to talk" fills half the screen and the chat gets 4 lines
        // (ticket 10.5). A long press shows the words big (large content viewer).
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    // MARK: The big part

    private var talkArea: some View {
        HStack(spacing: 10) {
            icon
            Text(label)
                .textStyle(.mainButton)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(state.isQuiet ? Color.inkSoft : Color.onColor)
        .padding(.horizontal, 12)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(TalkBarShape(cut: .talk).fill(fill).ignoresSafeArea(.container, edges: .bottom))
        .contentShape(Rectangle())
        .gesture(press)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityHint(hint)
        .accessibilityAddTraits(.isButton)
        .accessibilityRemoveTraits(state.isOn ? [] : .isButton)
        .accessibilityAction { onTap() }
        .accessibilityShowsLargeContentViewer { Text(label) }
    }

    /// Down starts; up sends after a hold, or keeps listening after a tap.
    private var press: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { _ in
                guard !isDown, state.isOn else { return }
                isDown = true
                onPress()
            }
            .onEnded { value in
                guard isDown else { return }
                isDown = false
                // Sliding the finger well off the bar throws the recording away.
                onRelease(abs(value.translation.height) < 120 && abs(value.translation.width) < 200)
            }
    }

    @ViewBuilder
    private var icon: some View {
        switch state {
        case .ready:
            symbol("mic.fill")
        case .holding, .tapped:
            MicBars()
                .frame(width: iconSize * 1.15, height: iconSize * 1.1)
        case .sending:
            EmptyView()
        case .micOff:
            symbol("mic.slash.fill")
        case .offline:
            symbol("wifi.slash")
        case .dailyLimit:
            symbol("cup.and.saucer.fill")
        }
    }

    private func symbol(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: iconSize, weight: .bold))
            .accessibilityHidden(true)
    }

    // MARK: The keyboard button, or the X after a tap

    @ViewBuilder
    private var sideButton: some View {
        if state == .tapped {
            Button(action: onCancel) {
                Image(systemName: "xmark")
                    .font(.system(size: iconSize * 0.9, weight: .bold))
                    .sideButtonLook()
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Cancel")
        } else {
            Button(action: onKeyboard) {
                Image(systemName: "keyboard")
                    .font(.system(size: iconSize, weight: .bold))
                    .sideButtonLook()
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Type instead")
        }
    }

    // MARK: Words and colors

    private var label: String {
        switch state {
        case .ready: "Tap or hold to talk"
        case .holding: "Listening. Let go to send"
        case .tapped: "Listening. Tap to send"
        case .sending: "Sending…"
        case .micOff: "Microphone is off"
        case .offline: "No internet"
        case .dailyLimit: "Ask again tomorrow"
        }
    }

    private var hint: String {
        switch state {
        case .ready: "Starts listening. Double-tap again to send."
        case .holding, .tapped: "Sends what you said."
        default: ""
        }
    }

    private var fill: Color {
        switch state {
        case .ready, .sending: .pinkAction
        case .holding, .tapped: .pinkLive
        case .micOff, .offline, .dailyLimit: .quiet
        }
    }
}

private extension TalkBarState {
    /// Turned off: `quiet`, with icon and text in `inkSoft`.
    var isQuiet: Bool { self == .micOff || self == .offline || self == .dailyLimit }
}

private extension View {
    /// The keyboard button and the X: 84 pt wide, `blueButton`, cut a little at the top.
    func sideButtonLook() -> some View {
        foregroundStyle(Color.onColor)
            .frame(width: 84)
            .frame(maxHeight: .infinity)
            .background(TalkBarShape(cut: .side).fill(Color.blueButton).ignoresSafeArea(.container, edges: .bottom))
            .contentShape(Rectangle())
    }
}

/// The talk bar's paper cut: the top edge is a little uneven, as drawn. The rest is square.
private nonisolated struct TalkBarShape: Shape {
    enum Cut {
        /// Down 3 pt at the left, 0 in the middle, 4 pt at the right.
        case talk
        /// Down 4 pt at the left, 0 at the right.
        case side
    }

    let cut: Cut

    func path(in rect: CGRect) -> Path {
        var path = Path()
        switch cut {
        case .talk:
            path.move(to: CGPoint(x: rect.minX, y: rect.minY + 3))
            path.addLine(to: CGPoint(x: rect.midX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + 4))
        case .side:
            path.move(to: CGPoint(x: rect.minX, y: rect.minY + 4))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        }
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

/// The four bars of the mic, going up and down while it listens (0.8 s).
/// With Reduce Motion on, they stay still; the words still say "Listening".
private struct MicBars: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Each bar's height, as part of the tallest, and when it starts moving.
    private static let bars: [(height: CGFloat, delay: Double)] = [(0.43, 0), (0.79, 0.15), (0.57, 0.3), (0.29, 0.45)]

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { timeline in
            GeometryReader { space in
                let width = space.size.width / 7.5
                HStack(alignment: .center, spacing: width * 0.95) {
                    ForEach(Self.bars.indices, id: \.self) { index in
                        let bar = Self.bars[index]
                        Rectangle()
                            .frame(width: width, height: space.size.height * bar.height * scale(at: timeline.date, delay: bar.delay))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .accessibilityHidden(true)
    }

    /// From 45% up to full height and back, smoothly.
    private func scale(at date: Date, delay: Double) -> CGFloat {
        guard !reduceMotion else { return 1 }
        let phase = (date.timeIntervalSinceReferenceDate - delay) / 0.8
        return 0.45 + 0.55 * (0.5 - 0.5 * cos(2 * .pi * phase))
    }
}

#Preview("Talk bar") {
    VStack(spacing: 12) {
        ForEach([TalkBarState.ready, .holding, .tapped, .sending, .micOff, .offline, .dailyLimit], id: \.self) { state in
            TalkBar(state: state, onPress: {}, onRelease: { _ in }, onTap: {}, onCancel: {}, onKeyboard: {})
        }
    }
    .background(Color.page)
}
