import SwiftUI

struct BrandMark: View {
    var size: CGFloat = 48

    var body: some View {
        Image("LaunchMark")
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
            .accessibilityLabel("Cra")
    }
}
