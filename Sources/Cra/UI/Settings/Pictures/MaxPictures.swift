import SwiftUI

// The miniature drawing on the Settings ▸ Max row for Responsive tab titles, Cra's own feature. It is to scale, so its
// sizes are the points it draws with and not the design tokens (scripts/lint.py, DESIGN_EXEMPT).

/// Responsive tab titles' picture: two rows of one width, the page title cut by its row above the short title that
/// fits it whole, with sparkles round them, on periwinkle. The short title is never cut: it is 39 pt of the row's 51.
struct ResponsiveTabTitlesPicture: View {
    private let ink = Color(red: 0.20, green: 0.27, blue: 0.55)
    var body: some View {
        ZStack {
            Color(red: 0.62, green: 0.70, blue: 0.96)
            VStack(spacing: 4) {
                row(ink.opacity(0.45)) {
                    Text(L10n.tr("The 25 Best Things to Do in Lisbon, Portugal")).font(.system(size: 5.5))
                        .foregroundStyle(ink.opacity(0.6)).lineLimit(1).truncationMode(.tail)
                }
                row(ink) {
                    Text(L10n.tr("Lisbon Sights")).font(.system(size: 5.5, weight: .medium)).foregroundStyle(ink)
                        .lineLimit(1).fixedSize()
                }
            }
            ForEach(0..<7, id: \.self) { i in
                Circle().fill(Color.white.opacity(i % 2 == 0 ? 0.9 : 0.6))
                    .frame(width: i % 3 == 0 ? 1.6 : 1.1, height: i % 3 == 0 ? 1.6 : 1.1)
                    .offset(x: [-38, -24, 36, 39, -36, 25, 8][i], y: [-14, 19, -17, 4, 6, 19, -20][i])
            }
        }
    }

    private func row(_ icon: Color, @ViewBuilder _ title: () -> some View) -> some View {
        HStack(spacing: 3) {
            RoundedRectangle(cornerRadius: 1.5).fill(icon).frame(width: 6, height: 6)
            title()
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 5).padding(.vertical, 2.5)
        .frame(width: 70)
        .background(Capsule().fill(Color.white))
    }
}
