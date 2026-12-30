import SwiftUI

enum KXCardStyle {
    /// White card with soft shadow.
    case raised
    /// Pale teal tinted panel (used to group content inside screens).
    case tinted
    /// Orange-tinted highlight (live cues, alerts).
    case accent
}

/// Cards drawn see-through (dark glass), for share images laid over a photo.
private struct KXCardSeeThroughKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var kxCardSeeThrough: Bool {
        get { self[KXCardSeeThroughKey.self] }
        set { self[KXCardSeeThroughKey.self] = newValue }
    }
}

struct KXCardModifier: ViewModifier {
    var style: KXCardStyle
    var padding: CGFloat
    @Environment(\.kxCardSeeThrough) private var seeThrough

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(seeThrough ? Color.black.opacity(0.42) : background, in: RoundedRectangle(cornerRadius: KXRadius.md, style: .continuous))
            .overlay {
                if seeThrough {
                    RoundedRectangle(cornerRadius: KXRadius.md, style: .continuous).strokeBorder(Color.white.opacity(0.25), lineWidth: 1)
                }
            }
            .shadow(color: style == .raised && !seeThrough ? KXShadow.color : .clear, radius: KXShadow.radius, y: KXShadow.y)
    }

    private var background: Color {
        switch style {
        case .raised: return KXColor.surface
        case .tinted: return KXColor.surfaceTint
        case .accent: return KXColor.accentSoft
        }
    }
}

extension View {
    func kxCard(_ style: KXCardStyle = .raised, padding: CGFloat = KXSpacing.lg) -> some View {
        modifier(KXCardModifier(style: style, padding: padding))
    }
}
