import SwiftUI

/// The preview changes continuously. Committing on release keeps each drag a single text edit.
struct BoostCodeColorPicker: View {
    @State var color: BoostCode.CSSColor
    let commit: (String) -> Void

    private var ink: Color { Color(hex: color.rgb) }

    var body: some View {
        VStack(spacing: 0) {
            Text(color.literal)
                .font(.system(size: 14))
                .foregroundStyle((HexColor.luminance(color.rgb) ?? 0) > 0.55 ? Color.black : Color.white)
                .frame(maxWidth: .infinity, minHeight: 24)
                .background(ink)
            HStack(spacing: 8) {
                Color(hue: color.hue / 360, saturation: 1, brightness: 1)
                    .overlay(LinearGradient(colors: [.white, .clear], startPoint: .leading, endPoint: .trailing))
                    .overlay(LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom))
                    .overlay {
                        Circle().stroke(.white, lineWidth: 1.5).frame(width: 9, height: 9).shadow(radius: 1)
                            .position(x: color.saturation * 220, y: (1 - color.brightness) * 150)
                    }
                    .frame(width: 220)
                    .clipped()
                    .gesture(drag { x, y in
                        color.saturation = x
                        color.brightness = 1 - y
                    })
                    .accessibilityLabel(L10n.tr("Saturation and brightness"))
                rail([ink, .clear], position: 1 - color.opacity) { color.opacity = 1 - $0 }
                    .background(checkerboard)
                    .accessibilityLabel(L10n.tr("Opacity"))
                rail((0...6).map { Color(hue: Double($0) / 6, saturation: 1, brightness: 1) },
                     position: color.hue / 360) { color.hue = 360 * $0 }
                    .accessibilityLabel(L10n.tr("Hue"))
            }
            .frame(height: 150)
            .padding(8)
        }
        .fixedSize()
        .background(Color(white: 0.95))
        .overlay(Rectangle().strokeBorder(.black.opacity(0.16)))
    }

    private func rail(_ colors: [Color], position: Double, set: @escaping (Double) -> Void) -> some View {
        LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom)
            .frame(width: 25)
            .overlay {
                Rectangle().stroke(.white, lineWidth: 1).frame(width: 27, height: 3)
                    .shadow(radius: 1).position(x: 12.5, y: position * 150)
            }
            .contentShape(Rectangle())
            .gesture(drag { _, y in set(y) })
    }

    private func drag(_ update: @escaping (Double, Double) -> Void) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { v in update(min(1, max(0, v.location.x / 220)), min(1, max(0, v.location.y / 150))) }
            .onEnded { _ in commit(color.literal) }
    }

    private var checkerboard: some View {
        Canvas { context, size in
            for y in 0..<Int(ceil(size.height / 5)) {
                for x in 0..<Int(ceil(size.width / 5)) where (x + y).isMultiple(of: 2) {
                    context.fill(Path(CGRect(x: x * 5, y: y * 5, width: 5, height: 5)), with: .color(.black.opacity(0.1)))
                }
            }
        }
        .background(.white)
    }
}
