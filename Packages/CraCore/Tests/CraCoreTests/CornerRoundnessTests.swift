import Foundation
import Testing
@testable import CraCore

/// Settings ▸ Design ▸ Sidebar ▸ Corners (Ideas #1755, not in Arc): Cra's own corners as a share of Arc's, square to
/// round, Arc's at 100 %.
@Suite struct CornerRoundnessTests {
    private static let heights = Array(stride(from: 28.0, through: 44.0, by: 1))
    private static let percents = Array(stride(from: 0.0, through: 200.0, by: 10))

    /// Arc's by default, an older settings.json without the key loads Arc's, and the switch is reported like the others.
    @Test func arcByDefault() throws {
        #expect(AppSettings().cornerRoundness == 100 && AppSettings().tabSize.roundness == .arc)
        let s = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(s.cornerRoundness == 100)
        #expect(UsageStats.reportedSettings.contains("cornerRoundness"))
    }

    /// Saved and read back; an unreadable value loads Arc's instead of failing the file.
    @Test func savedAndReadBack() throws {
        var s = AppSettings()
        s.cornerRoundness = 40
        let back = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s))
        #expect(back.cornerRoundness == 40 && back.tabSize.roundness.factor == 0.4)
        let bad = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"cornerRoundness":"round","translucentSidebar":true}"#.utf8))
        #expect(bad.cornerRoundness == 100, "an unreadable roundness falls back to Arc's")
        #expect(bad.translucentSidebar, "and the rest of the file still loads")
    }

    /// Whole steps of 10 within 0 to 200; anything unreadable is Arc's.
    @Test func clamped() {
        #expect(CornerRoundness.clampedPercent(-5) == 0)
        #expect(CornerRoundness.clampedPercent(500) == 200)
        #expect(CornerRoundness.clampedPercent(44) == 40 && CornerRoundness.clampedPercent(45) == 50)
        #expect(CornerRoundness.clampedPercent(.nan) == 100 && CornerRoundness.clampedPercent(.infinity) == 100)
        #expect(CornerRoundness(percent: 1_000).factor == 2)
    }

    /// At Arc's roundness every corner is the one Cra drew before the setting: rows, fills and tiles at every height,
    /// folder cards at every depth, and the page card at every margin.
    @Test func arcIsUnchanged() {
        for h in Self.heights {
            let plain = TabSize(height: h), arc = TabSize(height: h, roundness: .arc)
            #expect(arc.rowCorner == (CGFloat(h) / 4).rounded(), "row at \(h)")
            #expect(arc.tabFillCorner == ((CGFloat(h) - 4) / 3).rounded(), "fill at \(h)")
            #expect(arc.tileCorner == 12, "tile at \(h)")
            #expect(plain == arc)
        }
        #expect((0...4).map { SidebarFolderCards.cornerRadius(level: $0, roundness: .arc) } == [10, 6, 4, 4, 4])
        for margin in 1...10 {
            for windowRadius in [0.0, 10, 16, 26] {
                #expect(PageMargin.cardRadius(margin: Double(margin), windowRadius: windowRadius, base: 6, roundness: .arc)
                        == PageMargin.cardRadius(margin: Double(margin), windowRadius: windowRadius, base: 6))
            }
        }
    }

    /// Every corner lands on whole points, never past half its shape (where it is already a capsule), and grows with
    /// the roundness.
    @Test func wholePointsWithinTheShape() {
        for h in Self.heights {
            var last: (CGFloat, CGFloat, CGFloat) = (-1, -1, -1)
            for p in Self.percents {
                let s = TabSize(height: h, roundness: CornerRoundness(percent: p))
                for c in [s.rowCorner, s.tabFillCorner, s.tileCorner] { #expect(c == c.rounded() && c >= 0) }
                #expect(s.rowCorner <= s.rowHeight / 2)
                #expect(s.tabFillCorner <= (s.rowHeight - 2 * TabSize.fillInset) / 2)
                #expect(s.tileCorner <= s.tileHeight / 2)
                #expect(s.rowCorner >= last.0 && s.tabFillCorner >= last.1 && s.tileCorner >= last.2, "\(p) % at \(h)")
                last = (s.rowCorner, s.tabFillCorner, s.tileCorner)
            }
        }
    }

    /// The ends of the slider: square at 0, and a tab's fill a capsule at 200 % (its corner half the fill's height).
    @Test func squareToRound() {
        let square = TabSize(roundness: CornerRoundness(percent: 0))
        #expect(square.rowCorner == 0 && square.tabFillCorner == 0 && square.tileCorner == 0)
        for h in Self.heights {
            let round = TabSize(height: h, roundness: CornerRoundness(percent: 200))
            let fill = round.rowHeight - 2 * TabSize.fillInset
            #expect(round.tabFillCorner == (fill / 2).rounded(.down), "a capsule at \(h)")
        }
        #expect(CornerRoundness(percent: 50).radius(arc: 12) == 6)
    }

    /// Folder cards keep their curves parallel at every roundness: each card inside rounds `pad` less, down to the
    /// scaled floor.
    @Test func folderCardsStayConcentric() {
        for p in Self.percents {
            let r = CornerRoundness(percent: p)
            let corners = (0...4).map { SidebarFolderCards.cornerRadius(level: $0, roundness: r) }
            let floor = r.radius(arc: 4)
            for (a, b) in zip(corners, corners.dropFirst()) {
                #expect(b == max(floor, a - SidebarFolderCards.pad) || a == floor, "\(p) %: \(corners)")
            }
            #expect(corners[0] == r.radius(arc: SidebarFolderCards.radius))
        }
        #expect(SidebarFolderCards.cornerRadius(level: 0, roundness: CornerRoundness(percent: 0)) == 0)
    }

    /// The page card scales with the roundness but never so square that its corner would poke out past the window's
    /// round corner at a narrow margin (a page is a window of its own that the main window doesn't clip).
    @Test func pageCardStaysInsideTheWindow() {
        for margin in 1...10 {
            for windowRadius in [0.0, 10, 16, 26] {
                for p in Self.percents {
                    let r = PageMargin.cardRadius(margin: Double(margin), windowRadius: windowRadius, base: 6,
                                                  roundness: CornerRoundness(percent: p))
                    // The card corner's farthest point from the window corner's centre stays within the window's radius.
                    let m = Double(margin)
                    let reach = (windowRadius - m - r) * 2.0.squareRoot() + r
                    #expect(windowRadius - m - r <= 0 || reach <= windowRadius + 0.001,
                            "margin \(margin), window \(windowRadius), \(p) %: corner \(r)")
                    #expect(r >= 0)
                }
            }
        }
        #expect(PageMargin.insideWindow(margin: 10, windowRadius: 16) == 0, "Arc's margin fits a square card")
        #expect(PageMargin.cardRadius(margin: 10, windowRadius: 16, base: 6, roundness: CornerRoundness(percent: 0)) == 0)
        #expect(PageMargin.cardRadius(margin: 1, windowRadius: 16, base: 6, roundness: CornerRoundness(percent: 0)) == 13,
                "at 1 pt in a 16 pt window corner the card keeps 13 pt")
        #expect(PageMargin.cardRadius(margin: 10, windowRadius: 16, base: 6, roundness: CornerRoundness(percent: 200)) == 12)
    }

    /// With Interface size (Ideas #1754), a corner is Arc's times both shares, rounded once: whole points, within its
    /// shape, and at Arc's roundness exactly what the size alone draws.
    @Test func withInterfaceSize() {
        for size in stride(from: 0.85, through: 1.25, by: 0.05) {
            let s = InterfaceSize(size)
            for h in Self.heights {
                let sizeOnly = TabSize(height: h, interfaceSize: s)
                #expect(sizeOnly.rowCorner == s.scaled(CGFloat(h) / 4) && sizeOnly.tileCorner == s.scaled(12), "\(size) at \(h)")
                for p in Self.percents {
                    let t = TabSize(height: h, roundness: CornerRoundness(percent: p), interfaceSize: s)
                    for c in [t.rowCorner, t.tabFillCorner, t.tileCorner] { #expect(c == c.rounded() && c >= 0) }
                    #expect(t.rowCorner <= t.rowHeight / 2 && t.tileCorner <= t.tileHeight / 2)
                    #expect(t.tabFillCorner <= (t.rowHeight - 2 * TabSize.fillInset) / 2)
                }
            }
        }
        // One rounding, not two: 12 × 0.7 × 1.15 = 9.66 → 10, where rounding each share apart would give 8 × 1.15 → 9.
        #expect(CornerRoundness(percent: 70).radius(arc: 12, size: InterfaceSize(1.15)) == 10)
    }

    /// Inner shapes keep parallel curves and never go negative.
    @Test func concentric() {
        #expect(CornerRoundness.concentric(outer: 12, inset: 2) == 10)
        #expect(CornerRoundness.concentric(outer: 2, inset: 4) == 0)
    }
}
