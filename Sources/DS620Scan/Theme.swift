import SwiftUI

enum Theme {
    static let bg = Color(red: 7/255, green: 7/255, blue: 12/255)
    static let purple = Color(red: 124/255, green: 92/255, blue: 1)
    static let cyan = Color(red: 0, green: 212/255, blue: 1)
    static let ok = Color(red: 50/255, green: 213/255, blue: 131/255)
    static let warn = Color(red: 1, green: 176/255, blue: 32/255)
    static let danger = Color(red: 1, green: 92/255, blue: 108/255)
    static let glass = Color.white.opacity(0.07)
    static let glass2 = Color.white.opacity(0.12)
    static let line = Color.white.opacity(0.14)
    static let fg = Color(red: 242/255, green: 242/255, blue: 247/255)
    static let muted = Color(red: 161/255, green: 161/255, blue: 173/255)
    static let accent = LinearGradient(colors: [purple, cyan], startPoint: .topLeading, endPoint: .bottomTrailing)
}

/// Dark backdrop with the two soft glows from the mock.
struct Backdrop: View {
    var body: some View {
        ZStack {
            Theme.bg
            RadialGradient(colors: [Theme.purple.opacity(0.35), .clear], center: .topLeading, startRadius: 0, endRadius: 520)
            RadialGradient(colors: [Theme.cyan.opacity(0.22), .clear], center: .bottomTrailing, startRadius: 0, endRadius: 520)
        }.ignoresSafeArea()
    }
}

struct GlassModifier: ViewModifier {
    var radius: CGFloat = 14
    var fill: Color = Theme.glass
    func body(content: Content) -> some View {
        content
            .background(fill, in: RoundedRectangle(cornerRadius: radius))
            .background(.ultraThinMaterial.opacity(0.4), in: RoundedRectangle(cornerRadius: radius))
            .overlay(RoundedRectangle(cornerRadius: radius).stroke(Theme.line, lineWidth: 1))
    }
}
extension View {
    func glass(_ radius: CGFloat = 14, fill: Color = Theme.glass) -> some View { modifier(GlassModifier(radius: radius, fill: fill)) }
    /// Dark themed container for sheets and popovers.
    func themedSurface() -> some View {
        self.foregroundStyle(Theme.fg).background(Backdrop()).preferredColorScheme(.dark)
    }
}

struct GlassButton: ButtonStyle {
    var prominent = false
    var white = false
    func makeBody(configuration c: Configuration) -> some View {
        c.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(white ? Color.black : Theme.fg)
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background {
                if prominent { Capsule().fill(Theme.accent) }
                else if white { Capsule().fill(Color.white) }
                else { Capsule().fill(Theme.glass2) }
            }
            .overlay(Capsule().stroke(Theme.line, lineWidth: prominent || white ? 0 : 1))
            .shadow(color: prominent ? Theme.purple.opacity(0.5) : .clear, radius: 12, y: 4)
            .opacity(c.isPressed ? 0.8 : 1)
            .scaleEffect(c.isPressed ? 0.97 : 1)
    }
}

struct IconButton: ButtonStyle {
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.system(size: 13, weight: .medium))
            .frame(width: 30, height: 28)
            .background(c.isPressed ? Theme.glass2 : Theme.glass, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.line, lineWidth: 1))
    }
}

struct Chip: View {
    let text: String
    var color: Color = Theme.cyan
    var body: some View {
        Text(text).font(.system(size: 11, weight: .semibold)).foregroundStyle(color)
            .padding(.horizontal, 9).padding(.vertical, 3)
            .background(color.opacity(0.15), in: Capsule())
            .overlay(Capsule().stroke(color.opacity(0.4), lineWidth: 1))
    }
}
