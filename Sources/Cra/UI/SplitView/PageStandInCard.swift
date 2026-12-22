import SwiftUI

/// What a pane card shows over the blurred snapshot of a full-screen video in its own Space (VideoSpaceStandIn). Arc's
/// dialog card and buttons (DialogSurface, DialogButton), as Cra's other cards over a page. It dims the page area too,
/// so a missing snapshot is never a bare black page area. A tab open in another window has no card: its page shows
/// dimmed, as Arc shows it (PageElsewhere.look, #2290).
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
