import SwiftUI

/// What a pane card shows over the snapshot of a page that is somewhere else: a full-screen video in its own Space
/// (VideoSpaceStandIn) or a tab open in another window (ElsewhereStandIn). Arc's dialog card and buttons
/// (DialogSurface, DialogButton), as Cra's other cards over a page. Over the video's blurred snapshot it dims the page
/// area too, so a missing snapshot is never a bare black page area; a page in another window is dimmed already, as Arc
/// dims it, over the window's backdrop (PageElsewhere.look, #2290).
struct PageStandInCard<Buttons: View>: View {
    let symbol: String
    let title: String
    let message: String
    /// The black laid over the whole page area behind the card.
    var dim: Double = 0.35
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
        .background(Color.black.opacity(dim))
    }
}

/// Over the dimmed snapshot of a tab whose page another window has (PageElsewhere): where the page is, and the way to
/// bring it here. A click anywhere in this window does that too, as in Arc; the card says so, where Arc shows only
/// the dimmed page (Discord, Abid, 13 Dec 2026: people took Cra's blurred one for a blank window). No dim of its own:
/// the page already has Arc's (#2290).
struct ElsewhereStandIn: View {
    let showHere: () -> Void

    var body: some View {
        PageStandInCard(symbol: "macwindow.on.rectangle", title: L10n.tr("Open in another window"),
                        message: L10n.tr("A page shows in one window at a time. Click here to see it in this window."), dim: 0) {
            DialogButton(title: L10n.tr("Show Here"), key: "", enabled: true, style: .accent, action: showHere)
        }
    }
}
