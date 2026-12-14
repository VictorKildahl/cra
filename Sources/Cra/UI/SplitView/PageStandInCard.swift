import SwiftUI

/// What a pane card shows over the blurred snapshot of a page that is somewhere else: a full-screen video in its own
/// Space (VideoSpaceStandIn) or a tab open in another window (ElsewhereStandIn). Arc's dialog card and buttons
/// (DialogSurface, DialogButton), as Cra's other cards over a page, on a dimmed page, so a missing snapshot is never a
/// bare black page area.
struct PageStandInCard<Buttons: View>: View {
    let symbol: String
    let title: String
    let message: String
    @ViewBuilder let buttons: Buttons

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 26, weight: .medium))
                .foregroundStyle(Color(DialogPalette.dark.label))
            VStack(spacing: 4) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color(DialogPalette.dark.title))
                Text(message)
                    .font(.system(size: 12))
                    .foregroundStyle(DialogTheme.body)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) { buttons }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 22)
        .frame(width: 320)
        .modifier(DialogSurface(cornerRadius: 16))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.35))
    }
}

/// Over the blurred snapshot of a tab whose page another window has (PageElsewhere): where the page is, and the way to
/// bring it here. A click anywhere in this window does that too, as in Arc; the card says so, where Arc showed only
/// the blur and people took the window for blank (Discord, Abid, 13 Dec 2026).
struct ElsewhereStandIn: View {
    let showHere: () -> Void

    var body: some View {
        PageStandInCard(symbol: "macwindow.on.rectangle", title: "Open in another window",
                        message: "A page shows in one window at a time. Click here to move it to this window.") {
            DialogButton(title: "Show Here", key: "", enabled: true, style: .accent, action: showHere)
        }
    }
}
