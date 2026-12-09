import SwiftUI

// What the panel draws itself, in the system's glass where there is any.
//
// An app built with a current SDK gets the system's design for everything it
// does not draw itself — switches, menus, buttons, the bar above a window —
// and since macOS 26 that design is Liquid Glass. The cards and the footer are
// this app's own, so they are said to be here. Two guards keep two things out:
// a compiler older than 6.2 has no glass to compile, and macOS before 26 has
// none to draw. Both get what the app had.

extension View {
    /// A group of rows, on one card.
    @ViewBuilder func card() -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            Glass.card(self)
        } else {
            paintedCard
        }
        #else
        paintedCard
        #endif
    }

    /// The one button on the panel that is filled with a colour: "Stop all".
    ///
    /// On macOS 26 it is asked for by name. Left to take the new design on its
    /// own, the older style took the orange of "Yes, stop all 5" and made it
    /// pale, with white lettering on top of it.
    @ViewBuilder func prominentButton() -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            buttonStyle(.glassProminent)
        } else {
            buttonStyle(.borderedProminent)
        }
        #else
        buttonStyle(.borderedProminent)
        #endif
    }

    /// The footer's buttons, as one piece of glass rather than three glyphs.
    @ViewBuilder func footerControls() -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            Glass.controls(self)
        } else {
            self
        }
        #else
        self
        #endif
    }

    private var paintedCard: some View {
        background(Theme.cardFill, in: RoundedRectangle(cornerRadius: Theme.cardRadius))
    }
}

/// Glass is laid out together: what is near enough melts into what is next to
/// it rather than stacking edge on edge.
struct CardStack<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: Theme.rowSpacing) { content }
        } else {
            content
        }
        #else
        content
        #endif
    }
}

#if compiler(>=6.2)
@available(macOS 26.0, *)
private enum Glass {
    /// Wider than the painted card's eleven, to sit with the rounder corners
    /// macOS 26 gives the buttons on top of it.
    static let cardRadius: CGFloat = 16

    static func card(_ view: some View) -> some View {
        view.glassEffect(.regular, in: .rect(cornerRadius: cardRadius))
    }

    static func controls(_ view: some View) -> some View {
        view.glassEffect(.regular.interactive(), in: .capsule)
    }
}
#endif
