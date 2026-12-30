#if os(macOS)
import SwiftUI

/// Colori "nero e lime". Lime = attivo o selezionato; arancio = riferimenti; niente azzurro.
enum Lime {
    static let background = Color.black
    static let surface = Color(red: 0.07, green: 0.07, blue: 0.078)
    static let raised = Color(red: 0.11, green: 0.11, blue: 0.12)
    static let accent = Color(red: 0.78, green: 1.0, blue: 0.24)
    static let onAccent = Color(red: 0.06, green: 0.07, blue: 0.04)
    static let secondary = Color.white.opacity(0.6)
    static let line = Color.white.opacity(0.10)
    static let reference = Color.orange
    static let nerve = Color(red: 0.72, green: 0.42, blue: 1.0)
}

/// Riquadro arrotondato con intestazione, come nei mockup.
struct PaneCard: ViewModifier {
    var active = false
    func body(content: Content) -> some View {
        content.background(Lime.background)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(active ? Lime.accent : Lime.line, lineWidth: active ? 2 : 1))
    }
}

/// Bottone pieno lime per l'azione principale, grigio per le altre.
struct LimeButtonStyle: ButtonStyle {
    var filled = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .padding(.horizontal, 12).padding(.vertical, 7)
            .foregroundStyle(filled ? Lime.onAccent : Color.white)
            .background(filled ? Lime.accent : Lime.raised, in: RoundedRectangle(cornerRadius: 8))
            .opacity(!enabled ? 0.4 : (configuration.isPressed ? 0.7 : 1))
    }
}
#endif
