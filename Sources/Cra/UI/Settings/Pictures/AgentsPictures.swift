import SwiftUI

// MARK: - Parts for the Agents pictures

/// The face Cra draws for an agent at work (AgentFaceLayer): a drop, round but for its sharp top left corner (the
/// cursor's hotspot), with two eyes a little right of and below the middle. Dark with a white rim over a page.
struct ArtAgentFace: View {
    var size: CGFloat = 10
    var fill = Color(red: 0.11, green: 0.11, blue: 0.12)
    var eyes = Color.white
    var rim: Color? = .white

    var body: some View {
        let big = size / 2, tip = size * 0.14
        let shape = UnevenRoundedRectangle(topLeadingRadius: tip, bottomLeadingRadius: big,
                                           bottomTrailingRadius: big, topTrailingRadius: big, style: .continuous)
        let eye = CGSize(width: max(1, size * 0.15), height: max(1.4, size * 0.23))
        ZStack(alignment: .topLeading) {
            shape.fill(fill)
            if let rim { shape.strokeBorder(rim, lineWidth: max(0.6, size / 12)) }
            HStack(spacing: size * 0.13) {
                Capsule().fill(eyes).frame(width: eye.width, height: eye.height)
                Capsule().fill(eyes).frame(width: eye.width, height: eye.height)
            }
            .position(x: size * 0.54, y: size * 0.53)
        }
        .frame(width: size, height: size)
        .shadow(color: .black.opacity(0.25), radius: size / 14, y: size / 28)
    }
}

/// The agent's pill at the bottom of the page (AgentPill): a dark capsule with the face, what it is doing, and
/// Take Over on a lighter cap.
struct ArtAgentPill: View {
    var width: CGFloat = 40
    var height: CGFloat = 8
    var body: some View {
        HStack(spacing: height * 0.25) {
            ArtAgentFace(size: height * 0.55, rim: nil)
            Capsule().fill(Color.white.opacity(0.7)).frame(width: width * 0.38, height: max(1, height * 0.16))
            Spacer(minLength: 0)
            Capsule().fill(Color.white.opacity(0.16)).frame(width: width * 0.26, height: height * 0.62)
        }
        .padding(.horizontal, height * 0.2)
        .frame(width: width, height: height)
        .background(Capsule().fill(Color(red: 0.12, green: 0.12, blue: 0.125)))
        .shadow(color: .black.opacity(0.3), radius: height / 6, y: height / 14)
    }
}

// MARK: - The Agents pictures (88 × 56)

enum AgentsArt {
    /// Let agents run JavaScript in pages: a script's braces over the page the agent is in.
    static var scripts: some View {
        ArtCanvas(tint: .lemon) {
            ArtWindow(tint: .lemon, width: 74, height: 48, rows: 4, selected: 2).at(7, 4)
            ArtCard(width: 30, height: 20, corner: 3.5) {
                ArtSymbol(name: "curlybraces", size: 10, color: ArtTint.lemon.ink, weight: .bold)
                    .frame(width: 30, height: 20)
            }
            .at(40, 16)
            ArtAgentFace(size: 9).at(64, 31)
        }
    }

    /// Let agents read your history: the pages you visited, listed, with the agent reading them.
    static var history: some View {
        ArtCanvas(tint: .mint) {
            ArtCard(width: 50, height: 40, corner: 4) {
                VStack(alignment: .leading, spacing: 3.2) {
                    HStack(spacing: 2.5) {
                        ArtSymbol(name: "clock.arrow.circlepath", size: 6, color: ArtTint.mint.ink, weight: .bold)
                        Capsule().fill(ArtTint.mint.ink.opacity(0.6)).frame(width: 18, height: 2.2)
                    }
                    ForEach(0..<4, id: \.self) { i in
                        HStack(spacing: 2.5) {
                            RoundedRectangle(cornerRadius: 1, style: .continuous).fill(ArtTint.mint.theme).frame(width: 4, height: 4)
                            Capsule().fill(ArtTint.line).frame(width: [30, 22, 27, 18][i], height: 2)
                        }
                    }
                }
                .padding(5)
            }
            .at(19, 8)
            ArtAgentFace(size: 10).at(58, 30)
        }
    }

    /// Approve local agents without asking: an agent card already checked off without a prompt.
    static var approvesAgents: some View {
        ArtCanvas(tint: .lavender) {
            ArtCard(width: 52, height: 38, corner: 4.5) {
                HStack(spacing: 5) {
                    ArtAgentFace(size: 14, rim: nil)
                    ArtLines(count: 2, width: 20, height: 2, spacing: 3.5)
                }
                .padding(.horizontal, 6)
            }
            .at(18, 9)
            ArtSymbol(name: "checkmark.circle.fill", size: 12, color: ArtTint.lavender.ink, weight: .bold)
                .padding(2).background(Circle().fill(Color.white)).artLift(1)
                .at(60, 31)
        }
    }

    static var idleConnection: some View {
        ArtCanvas(tint: .sky) {
            ArtAgentFace(size: 30, rim: nil).at(23, 12)
            ArtSymbol(name: "clock.fill", size: 18, color: ArtTint.sky.ink, weight: .medium)
                .padding(2).background(Circle().fill(Color.white)).artLift(1)
                .at(44, 24)
        }
    }

    /// Keep an agent on screen for: the pill staying at the bottom of the page, a timer beside it.
    static var linger: some View {
        ArtCanvas(tint: .sky) {
            ArtWindow(tint: .sky, width: 74, height: 48, rows: 4, selected: 0) {
                ZStack(alignment: .topLeading) {
                    ArtLines(count: 4, width: 34, height: 1.8, spacing: 2.3).at(4, 5)
                    ArtAgentPill(width: 38, height: 7).at(9, 34)
                }
            }
            .at(7, 4)
            ArtSymbol(name: "timer", size: 9, color: ArtTint.sky.ink, weight: .bold)
                .padding(3).background(Circle().fill(Color.white)).artLift(1)
                .at(64, 30)
        }
    }

    /// Glow on the page an agent controls: the page with the agent's pill, glowing from its edges in Dia's gradient.
    static var glow: some View {
        let dia = MCPAgentPresence.PageGlow.colours.map { Color(.sRGB, red: $0.red, green: $0.green, blue: $0.blue) }
        return ArtCanvas(tint: .lavender) {
            ArtWindow(tint: .lavender, width: 74, height: 48, rows: 4, selected: 1) {
                ZStack(alignment: .topLeading) {
                    ArtLines(count: 4, width: 34, height: 1.8, spacing: 2.3).at(4, 5)
                    ArtAgentPill(width: 38, height: 7).at(9, 34)
                    Rectangle()
                        .strokeBorder(AngularGradient(colors: dia + [dia[0]], center: .center, angle: .degrees(MCPAgentPresence.PageGlow.startAngle - 90)),
                                      lineWidth: 4)
                        .blur(radius: 2)
                        .opacity(0.75)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .at(7, 4)
        }
    }

    /// Show what agents do: the agent's page in front, its face at work on it, and an eye.
    static var showsWork: some View {
        ArtCanvas(tint: .mint) {
            ArtWindow(tint: .mint, width: 74, height: 48, rows: 4, selected: 2) {
                ZStack(alignment: .topLeading) {
                    ArtLines(count: 4, width: 34, height: 1.8, spacing: 2.3).at(4, 5)
                    ArtAgentFace(size: 9).at(22, 22)
                }
            }
            .at(7, 4)
            ArtSymbol(name: "eye.fill", size: 9, color: ArtTint.mint.ink, weight: .bold)
                .padding(3).background(Circle().fill(Color.white)).artLift(1)
                .at(64, 30)
        }
    }

    /// Show the pill only on pages the agent works in: the agent's page with its pill, and a page beside it with none.
    static var pillPerPage: some View {
        ArtCanvas(tint: .sky) {
            ArtWindow(tint: .sky, width: 40, height: 46, sidebar: false) {
                ZStack(alignment: .topLeading) {
                    ArtLines(count: 3, width: 20, height: 1.8, spacing: 2.3).at(3, 5)
                    ArtAgentPill(width: 22, height: 6).at(3, 34)
                }
            }
            .at(4, 5)
            ArtWindow(tint: .sky, width: 40, height: 46, sidebar: false) {
                ArtLines(count: 5, width: 20, height: 1.8, spacing: 2.3).at(3, 5)
            }
            .at(46, 5)
        }
    }

    /// Agent card in the sidebar: the sidebar's rows, and the agent's card at their foot.
    static var agentCard: some View {
        ArtCanvas(tint: .lavender) {
            ArtWindow(tint: .lavender, width: 74, height: 48, rows: 4, selected: 3).at(7, 4)
            ZStack {
                RoundedRectangle(cornerRadius: 3, style: .continuous).fill(Color(red: 0.11, green: 0.11, blue: 0.12))
                HStack(spacing: 2.5) {
                    ArtAgentFace(size: 6, fill: .white, eyes: Color(red: 0.11, green: 0.11, blue: 0.12), rim: nil)
                    Capsule().fill(Color.white.opacity(0.75)).frame(width: 15, height: 2)
                }
            }
            .frame(width: 30, height: 11)
            .artLift(1)
            .at(9, 38)
        }
    }

    /// Mark in the sidebar: a tab's row in a soft glow of Dia's gradient (Glow around the row, Discussion #1227), and the
    /// agent's face at its end.
    static var sidebarMark: some View {
        let dia = MCPAgentPresence.PageGlow.colours.map { Color(.sRGB, red: $0.red, green: $0.green, blue: $0.blue) }
        let across = LinearGradient(colors: dia, startPoint: .leading, endPoint: .trailing)
        return ArtCanvas(tint: .mint) {
            ArtCard(width: 66, height: 16, corner: 4) {
                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 1.5).fill(ArtTint.mint.ink.opacity(0.8)).frame(width: 7, height: 7)
                    Capsule().fill(ArtTint.mint.ink.opacity(0.5)).frame(width: 33, height: 2.2)
                    ArtAgentFace(size: 7)
                }
                .frame(width: 66, height: 16)
            }
            .background(RoundedRectangle(cornerRadius: 4.5).stroke(across, lineWidth: 1.5).blur(radius: 1.6))
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(across, lineWidth: 0.6))
            .at(11, 22)
        }
    }
}

// MARK: - Big pictures for the top of the pane

/// The band at the top of Settings ▸ AI ▸ Agents, like Max's: agents' faces round "Agents".
struct AgentsBanner: View {
    static let ground = Color(.sRGB, red: 0.38, green: 0.31, blue: 0.86)

    var body: some View {
        ZStack {
            Self.ground
            ForEach(Array([(-300.0, -14.0, 34.0, -12.0), (-238, 30, 22, 8), (-190, -34, 18, -20), (-150, 22, 40, 14),
                           (170, -26, 26, 10), (222, 26, 38, -10), (290, -20, 22, 18), (340, 30, 30, -6)].enumerated()), id: \.offset) { _, f in
                ArtAgentFace(size: f.2).rotationEffect(.degrees(f.3)).offset(x: f.0, y: f.1)
            }
            HStack(spacing: 12) {
                ArtAgentFace(size: 54, rim: .white)
                Text(L10n.tr("Agents")).font(.system(size: 50, weight: .black, design: .rounded)).foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.18), radius: 0, x: 2, y: 2)
            }
            .offset(y: -3)
        }
        .frame(height: 125)
        .clipShape(SettingsScallopedBand())
        .accessibilityHidden(true)
    }
}
