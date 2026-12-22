import AppKit

/// The Cra mark on a New Tab's row (CraCore HomePage.rowShowsMark), where a page's favicon goes: the four segments of
/// the home page's mark in one colour, each at its share of it (HomePage.rowMarkShades). A template, so the row tints
/// it with its icon colour; each segment replaces what's under it, so the shades don't add up where they overlap.
enum HomeRowMark {
    static let image: NSImage = {
        // The ink spans about 8...49 across and 9...54 down on the 64 pt canvas: a 48 pt square around it.
        let crop = CGRect(x: 4.5, y: 7.5, width: 48, height: 48)
        let image = NSImage(size: NSSize(width: 32, height: 32), flipped: true) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let scale = rect.width / crop.width
            ctx.scaleBy(x: scale, y: scale)
            ctx.translateBy(x: -crop.minX, y: -crop.minY)
            ctx.setLineWidth(HomeMark.stroke)
            ctx.setLineCap(.round)
            ctx.setBlendMode(.copy)
            // The top ones behind, as on the home page.
            for i in HomeMark.segments.indices.reversed() {
                let seg = HomeMark.segments[i]
                let c = HomeMark.center(from: seg.from, to: seg.to)
                let a0 = atan2(seg.from.y - c.y, seg.from.x - c.x)
                let a1 = atan2(seg.to.y - c.y, seg.to.x - c.x)
                ctx.beginPath()
                ctx.addArc(center: c, radius: HomeMark.radius, startAngle: a0, endAngle: a1, clockwise: true)
                ctx.setStrokeColor(NSColor.black.withAlphaComponent(HomePage.rowMarkShades[i]).cgColor)
                ctx.strokePath()
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = L10n.tr("New Tab")
        return image
    }()
}
