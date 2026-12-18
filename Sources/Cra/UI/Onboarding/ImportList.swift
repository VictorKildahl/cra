import SwiftUI

// Metrics measured from Dia 1.54's import window at 2x (window 928×544 pt, left
// column inset 32, art panel from x 451); colours from its asset catalogs
// (BoostBrowser_UnboxingUI / BoostBrowser_Onboarding), dark values checked
// against pixels. See docs/arc-reverse-engineering.md, "Dia import onboarding".
enum ImportMetrics {
    static let inset: CGFloat = 32
    static let columnWidth: CGFloat = 440
    static let titleTop: CGFloat = 56
    static let subtitleTop: CGFloat = 104
    static let listTop: CGFloat = 174
    static let listHeight: CGFloat = 280
    static let buttonTop: CGFloat = 470
    static let buttonHeight: CGFloat = 42
    static let artX: CGFloat = 451
    static let card = CGSize(width: 215, height: 80)
    static let gap: CGFloat = 10
    /// The browser step's list starts this much higher than the others (#1917).
    static let sourceListRise: CGFloat = 18
}

/// A scrolling list in the import window. Its first row starts at `ImportMetrics.listTop`, below
/// the soft top edge, so it shows at full strength; the last runs into the soft bottom edge, which
/// shows the list scrolls. Every list in the import window is one of these, so none can start under
/// the fade again (#1329: the first spaces, extension and profile rows were dimmed).
struct ImportList<Content: View>: View {
    /// Room below the last row; the list grows by as much, into the bottom fade.
    var bottom: CGFloat = 12
    /// How much higher it starts, into the room under the subtitle, growing by as much (#1917: the browser step,
    /// so a fourth row of cards shows past the fade and the list reads as one that scrolls).
    var rise: CGFloat = 0
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            content.padding(.top, ScrollFade.top).padding(.bottom, bottom)
        }
        .scrollIndicators(.never)
        .frame(width: ImportMetrics.columnWidth, height: ImportMetrics.listHeight + bottom + rise, alignment: .topLeading)
        .mask(ScrollFade())
        .offset(y: ImportMetrics.listTop - ScrollFade.top - rise)
    }
}

/// Soft top and bottom edges on the scrolling lists.
struct ScrollFade: View {
    static let top: CGFloat = 8
    var body: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: Self.top)
            Color.black
            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 16)
        }
    }
}
