import SwiftUI

// Buttons from DESIGN.md, section 5 "Shared".
//
//   Button("Ask") { ... }.buttonStyle(.paper(.main))
//   Button("Searching…") { }.buttonStyle(.paper(.main)).paperLoading(true)
//
// Turned off: use `.disabled(true)`. It shows `quiet` with `inkSoft` text.
// Loading: keeps its color and size, can't be tapped. The label says what is happening.

enum PaperButtonKind: Sendable {
    /// `blueButton`, text `onColor`.
    case normal
    /// `page` inside, 2 pt `blueText` outline, text `blueText`.
    case outlined
    /// `pinkAction`, text `onColor`. One per screen.
    case main
}

struct PaperButtonStyle: ButtonStyle {
    var kind: PaperButtonKind
    var cuts: CornerCuts = .button

    func makeBody(configuration: Configuration) -> some View {
        PaperButtonBody(configuration: configuration, kind: kind, cuts: cuts)
    }
}

extension ButtonStyle where Self == PaperButtonStyle {
    static func paper(_ kind: PaperButtonKind = .normal, cuts: CornerCuts = .button) -> PaperButtonStyle {
        PaperButtonStyle(kind: kind, cuts: cuts)
    }
}

extension View {
    /// Shows a paper button as loading: same look, can't be tapped.
    func paperLoading(_ isLoading: Bool) -> some View {
        environment(\.paperButtonIsLoading, isLoading)
            .allowsHitTesting(!isLoading)
            .accessibilityAddTraits(isLoading ? .updatesFrequently : [])
    }
}

extension EnvironmentValues {
    @Entry var paperButtonIsLoading = false
}

private struct PaperButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let kind: PaperButtonKind
    let cuts: CornerCuts

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.paperButtonIsLoading) private var isLoading

    var body: some View {
        configuration.label
            .textStyle(kind == .main ? .mainButton : .button)
            .multilineTextAlignment(.center)
            .foregroundStyle(textColor)
            .padding(.horizontal, 18)
            .padding(.vertical, 8)
            .frame(minWidth: Spacing.minTouch, minHeight: Size.buttonHeight)
            .background(PaperShape(cuts).fill(fillColor))
            .overlay {
                if kind == .outlined && isOn {
                    PaperShape(cuts).inset(by: 1).stroke(Color.blueText, lineWidth: 2)
                }
            }
            .contentShape(PaperShape(cuts))
            .opacity(configuration.isPressed ? 0.85 : 1)
    }

    // Loading keeps the normal look, even though it can't be tapped.
    private var isOn: Bool { isEnabled || isLoading }

    private var fillColor: Color {
        guard isOn else { return .quiet }
        return switch kind {
        case .normal: .blueButton
        case .outlined: .page
        case .main: .pinkAction
        }
    }

    private var textColor: Color {
        guard isOn else { return .inkSoft }
        return kind == .outlined ? .blueText : .onColor
    }
}

private extension PaperShape {
    func inset(by amount: CGFloat) -> some Shape {
        var inner = cuts
        inner.topLeft.width += amount; inner.topLeft.height += amount
        inner.topRight.width += amount; inner.topRight.height += amount
        inner.bottomRight.width += amount; inner.bottomRight.height += amount
        inner.bottomLeft.width += amount; inner.bottomLeft.height += amount
        return PaperShape(inner)
    }
}
