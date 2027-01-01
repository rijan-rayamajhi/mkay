import SwiftUI

extension Color {
    static let backdrop = Color(red: 0.078, green: 0.082, blue: 0.098)
}

/// The white capsule on the hero: Play, Resume.
struct PlayButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .semibold)).foregroundStyle(.black)
            .padding(.horizontal, 26).frame(height: 42)
            .background(.white, in: .capsule).contentShape(.capsule)
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

/// Lifts artwork under the pointer, like a focused title on Apple TV.
struct Lift: ViewModifier {
    let on: Bool
    var radius: CGFloat = 14
    func body(content: Content) -> some View {
        content
            .clipShape(.rect(cornerRadius: radius))
            .overlay {
                // A gradient edge and a soft shadow on every card made scrolling stutter, so only the lifted card has them.
                if on {
                    RoundedRectangle(cornerRadius: radius)
                        .strokeBorder(LinearGradient(colors: [.white.opacity(0.6), .white.opacity(0.15)], startPoint: .top, endPoint: .bottom))
                } else {
                    RoundedRectangle(cornerRadius: radius).strokeBorder(.white.opacity(0.12))
                }
            }
            .shadow(color: .black.opacity(on ? 0.55 : 0), radius: on ? 20 : 0, y: on ? 12 : 0)
            .scaleEffect(on ? 1.045 : 1)
            .animation(.spring(duration: 0.3), value: on)
    }
}

/// Round glass icon button.
struct GlassCircle: ButtonStyle {
    let size: CGFloat
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.labelStyle(.iconOnly).font(.system(size: size * 0.42, weight: .semibold)).foregroundStyle(.white)
            .frame(width: size, height: size).contentShape(.circle)
            .glassEffect(.regular.interactive(), in: .circle)
    }
}

/// Borderless button inside the glass, with a soft highlight under the pointer.
struct GlassButton: ButtonStyle {
    var size: CGFloat = 40
    var symbol: CGFloat?
    @Environment(\.isEnabled) private var enabled
    @State private var hover = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.labelStyle(.iconOnly).font(.system(size: symbol ?? size * 0.4, weight: .semibold))
            .foregroundStyle(Color.primary.opacity(enabled ? 0.9 : 0.3))
            .frame(width: size, height: size)
            .background(Color.primary.opacity(configuration.isPressed ? 0.22 : hover && enabled ? 0.13 : 0), in: .circle)
            .contentShape(.circle).onHover { hover = $0 }
    }
}

/// The two big buttons of a question.
struct AnswerButton: ButtonStyle {
    let main: Bool
    @Environment(\.colorScheme) private var scheme
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 15, weight: .semibold)).foregroundStyle(main ? (scheme == .dark ? .black : .white) : .primary)
            .frame(maxWidth: .infinity).frame(height: 46)
            .background(Color.primary.opacity(main ? 1 : 0.16), in: .capsule).contentShape(.capsule)
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}
