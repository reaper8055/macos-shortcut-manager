import AppKit
import SwiftUI

// MARK: - macOS HIG Squircle Container (824x824 inside 1024x1024 canvas)
// Apple's macOS 11+ icon grid places an 824x824 continuous-corner squircle
// (cornerRadius ~ 185.4pt) centered in a 1024x1024 canvas with a soft drop shadow.

struct MacOSSquircle<Content: View>: View {
    var compact: Bool = false
    @ViewBuilder var content: () -> Content

    var body: some View {
        GeometryReader { geo in
            let size = geo.size.width
            let scale = size / 1024.0
            let bodySize = (compact ? 900.0 : 824.0) * scale
            let cornerRadius = (compact ? 202.0 : 185.4) * scale

            ZStack {
                // Outer drop shadow matching macOS HIG
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Color.black.opacity(compact ? 0.24 : 0.30))
                    .frame(width: bodySize, height: bodySize)
                    .offset(y: 12 * scale)
                    .blur(radius: (compact ? 10 : 26) * scale)

                // Main clipped squircle content
                content()
                    .frame(width: bodySize, height: bodySize)
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                    .overlay(
                        // Top rim specular highlight & subtle inner border
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(0.45),
                                        Color.white.opacity(0.10),
                                        Color.black.opacity(0.35)
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: max(1.0, 3.5 * scale)
                            )
                    )
            }
            .frame(width: size, height: size)
        }
    }
}

// MARK: - Sculpted 3D Keycap Component

enum KeycapPalette {
    case darkSlate
    case electricIndigo
    case ivory
}

struct SculptedKeycap: View {
    var sfSymbol: String
    var label: String? = nil
    var keySize: CGFloat
    var scale: CGFloat
    var palette: KeycapPalette = .darkSlate
    var accentGlow: Color = Color(red: 0.35, green: 0.55, blue: 1.0)
    var badgeColor: Color? = nil
    var symbolScale: CGFloat = 0.32

    private var isLight: Bool { palette == .ivory }

    var body: some View {
        let w = keySize * scale
        let outerRadius = keySize * 0.22 * scale
        let innerSize = keySize * 0.83 * scale
        let innerRadius = keySize * 0.16 * scale

        ZStack {
            // Backlit underglow
            RoundedRectangle(cornerRadius: outerRadius * 1.1, style: .continuous)
                .fill(accentGlow.opacity(isLight ? 0.35 : 0.60))
                .frame(width: w * 0.96, height: w * 0.96)
                .offset(y: 8 * scale)
                .blur(radius: 18 * scale)

            // Keycap drop shadow in well
            RoundedRectangle(cornerRadius: outerRadius, style: .continuous)
                .fill(Color.black.opacity(isLight ? 0.35 : 0.65))
                .frame(width: w, height: w)
                .offset(y: 14 * scale)
                .blur(radius: 14 * scale)

            // Keycap 3D skirt / bevel (bottom thickness of the physical key)
            RoundedRectangle(cornerRadius: outerRadius, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: skirtColors,
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .frame(width: w, height: w)
                .overlay(
                    RoundedRectangle(cornerRadius: outerRadius, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(isLight ? 0.90 : 0.42),
                                    Color.white.opacity(0.08),
                                    Color.black.opacity(0.45)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: max(1.0, 2.5 * scale)
                        )
                )

            // Concave top dish of the keycap
            RoundedRectangle(cornerRadius: innerRadius, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: dishColors,
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: innerSize, height: innerSize)
                .offset(y: -5 * scale)
                .overlay(
                    RoundedRectangle(cornerRadius: innerRadius, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(isLight ? 0.95 : 0.32),
                                    Color.white.opacity(isLight ? 0.45 : 0.10),
                                    Color.white.opacity(isLight ? 0.75 : 0.38)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: max(1.0, 2.0 * scale)
                        )
                        .offset(y: -5 * scale)
                )

            // Legend (Symbol + Optional Label)
            if let label = label {
                VStack(spacing: 0) {
                    HStack(alignment: .top) {
                        if let badgeColor = badgeColor {
                            Circle()
                                .fill(badgeColor)
                                .frame(width: keySize * 0.052 * scale, height: keySize * 0.052 * scale)
                                .shadow(color: badgeColor.opacity(0.85), radius: 8 * scale)
                                .padding(.top, keySize * 0.02 * scale)
                        }
                        Spacer()
                        Image(systemName: sfSymbol)
                            .font(.system(size: keySize * symbolScale * scale, weight: .semibold, design: .rounded))
                            .foregroundStyle(symbolGradient)
                            .shadow(color: accentGlow.opacity(isLight ? 0.0 : 0.65), radius: 10 * scale)
                    }
                    Spacer()
                    HStack {
                        Text(label)
                            .font(.system(size: keySize * 0.115 * scale, weight: .semibold, design: .rounded))
                            .tracking(0.8 * scale)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .foregroundStyle(
                                isLight
                                    ? Color(red: 0.18, green: 0.24, blue: 0.42).opacity(0.88)
                                    : Color.white.opacity(0.88)
                            )
                        Spacer()
                    }
                }
                .padding(.horizontal, keySize * 0.11 * scale)
                .padding(.vertical, keySize * 0.105 * scale)
                .frame(width: innerSize, height: innerSize)
                .offset(y: -5 * scale)
            } else {
                Image(systemName: sfSymbol)
                    .font(.system(size: keySize * symbolScale * scale, weight: .semibold, design: .rounded))
                    .foregroundStyle(symbolGradient)
                    .shadow(color: accentGlow.opacity(isLight ? 0.0 : 0.65), radius: 12 * scale)
                    .offset(y: -5 * scale)
            }
        }
    }

    private var skirtColors: [Color] {
        switch palette {
        case .darkSlate:
            return [
                Color(red: 0.27, green: 0.29, blue: 0.37),
                Color(red: 0.12, green: 0.13, blue: 0.18),
                Color(red: 0.06, green: 0.07, blue: 0.11)
            ]
        case .electricIndigo:
            return [
                Color(red: 0.26, green: 0.44, blue: 0.88),
                Color(red: 0.16, green: 0.26, blue: 0.60),
                Color(red: 0.10, green: 0.15, blue: 0.38)
            ]
        case .ivory:
            return [
                Color(red: 0.98, green: 0.99, blue: 1.0),
                Color(red: 0.82, green: 0.86, blue: 0.93),
                Color(red: 0.68, green: 0.73, blue: 0.83)
            ]
        }
    }

    private var dishColors: [Color] {
        switch palette {
        case .darkSlate:
            return [
                Color(red: 0.15, green: 0.17, blue: 0.23),
                Color(red: 0.21, green: 0.24, blue: 0.31)
            ]
        case .electricIndigo:
            return [
                Color(red: 0.18, green: 0.33, blue: 0.74),
                Color(red: 0.27, green: 0.48, blue: 0.96)
            ]
        case .ivory:
            return [
                Color(red: 0.93, green: 0.95, blue: 0.99),
                Color(red: 1.0, green: 1.0, blue: 1.0)
            ]
        }
    }

    private var symbolGradient: LinearGradient {
        if isLight {
            return LinearGradient(
                colors: [
                    Color(red: 0.14, green: 0.19, blue: 0.36),
                    Color(red: 0.25, green: 0.38, blue: 0.72)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        } else {
            return LinearGradient(
                colors: [
                    Color.white,
                    Color(red: 0.80, green: 0.91, blue: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }
}

// MARK: - Concept A: Tactile Command & Modifier Keycaps (Space Gray & Electric Indigo)

struct IconConceptA: View {
    var compact: Bool = false

    var body: some View {
        GeometryReader { geo in
            let size = geo.size.width
            let scale = size / 1024.0

            MacOSSquircle(compact: compact) {
                ZStack {
                    // Anodized dark slate / indigo metallic body
                    LinearGradient(
                        colors: [
                            Color(red: 0.18, green: 0.21, blue: 0.30),
                            Color(red: 0.10, green: 0.12, blue: 0.19),
                            Color(red: 0.07, green: 0.08, blue: 0.13)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )

                    // Subtle radial ambient glow in center
                    RadialGradient(
                        colors: [
                            Color(red: 0.28, green: 0.48, blue: 1.0).opacity(0.45),
                            Color(red: 0.45, green: 0.25, blue: 0.92).opacity(0.18),
                            Color.clear
                        ],
                        center: .center,
                        startRadius: 20 * scale,
                        endRadius: 390 * scale
                    )

                    // Recessed keyboard deck well
                    if !compact {
                        RoundedRectangle(cornerRadius: 140 * scale, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [
                                        Color.black.opacity(0.50),
                                        Color(red: 0.05, green: 0.06, blue: 0.10).opacity(0.68)
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            .frame(width: 706 * scale, height: 706 * scale)
                            .overlay(
                                RoundedRectangle(cornerRadius: 140 * scale, style: .continuous)
                                    .strokeBorder(
                                        LinearGradient(
                                            colors: [
                                                Color.black.opacity(0.65),
                                                Color.white.opacity(0.18)
                                            ],
                                            startPoint: .top,
                                            endPoint: .bottom
                                        ),
                                        lineWidth: 3 * scale
                                    )
                            )

                        // Top-row secondary modifier keys (⌥ Option & ⇧ Shift)
                        HStack(spacing: 28 * scale) {
                            SculptedKeycap(
                                sfSymbol: "option",
                                label: "option",
                                keySize: 278,
                                scale: scale,
                                palette: .darkSlate,
                                accentGlow: Color(red: 0.22, green: 0.65, blue: 1.0),
                                symbolScale: 0.29
                            )
                            SculptedKeycap(
                                sfSymbol: "shift",
                                label: "shift",
                                keySize: 278,
                                scale: scale,
                                palette: .darkSlate,
                                accentGlow: Color(red: 0.55, green: 0.38, blue: 1.0),
                                symbolScale: 0.29
                            )
                        }
                        .offset(y: -158 * scale)

                        // Bottom hero Command keycap
                        HeroCommandKeycap(scale: scale)
                            .offset(y: 145 * scale)
                    } else {
                        // Compact optical version for 16x16 & 32x32 preserving electric indigo keycap
                        SculptedKeycap(
                            sfSymbol: "command",
                            label: nil,
                            keySize: 700,
                            scale: scale,
                            palette: .electricIndigo,
                            accentGlow: Color(red: 0.30, green: 0.62, blue: 1.0),
                            symbolScale: 0.46
                        )
                    }
                }
            }
        }
    }
}

struct HeroCommandKeycap: View {
    var scale: CGFloat

    var body: some View {
        let w = 584.0 * scale
        let h = 292.0 * scale
        let outerRadius = 62.0 * scale
        let innerW = 532.0 * scale
        let innerH = 240.0 * scale
        let innerRadius = 46.0 * scale
        let glowColor = Color(red: 0.28, green: 0.58, blue: 1.0)

        ZStack {
            // Vibrant electric blue-indigo backlight underglow
            RoundedRectangle(cornerRadius: outerRadius * 1.1, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.20, green: 0.68, blue: 1.0).opacity(0.72),
                            Color(red: 0.48, green: 0.32, blue: 1.0).opacity(0.72)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .frame(width: w * 0.96, height: h * 0.94)
                .offset(y: 10 * scale)
                .blur(radius: 22 * scale)

            // Drop shadow
            RoundedRectangle(cornerRadius: outerRadius, style: .continuous)
                .fill(Color.black.opacity(0.70))
                .frame(width: w, height: h)
                .offset(y: 16 * scale)
                .blur(radius: 14 * scale)

            // Outer sculpted key skirt (electric indigo-tinted dark anodized cap)
            RoundedRectangle(cornerRadius: outerRadius, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.26, green: 0.44, blue: 0.88),
                            Color(red: 0.16, green: 0.26, blue: 0.60),
                            Color(red: 0.10, green: 0.15, blue: 0.38)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .frame(width: w, height: h)
                .overlay(
                    RoundedRectangle(cornerRadius: outerRadius, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(0.55),
                                    Color.white.opacity(0.15),
                                    Color.black.opacity(0.45)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 3.0 * scale
                        )
                )

            // Concave top dish
            RoundedRectangle(cornerRadius: innerRadius, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.18, green: 0.33, blue: 0.74),
                            Color(red: 0.27, green: 0.48, blue: 0.96)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: innerW, height: innerH)
                .offset(y: -6 * scale)
                .overlay(
                    RoundedRectangle(cornerRadius: innerRadius, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(0.38),
                                    Color.white.opacity(0.12),
                                    Color.white.opacity(0.48)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 2.2 * scale
                        )
                        .offset(y: -6 * scale)
                )

            // Keycap legend content
            HStack(alignment: .center, spacing: 20 * scale) {
                VStack(alignment: .leading, spacing: 8 * scale) {
                    // Glowing green/cyan active LED indicator pill
                    HStack(spacing: 9 * scale) {
                        Circle()
                            .fill(Color(red: 0.30, green: 0.96, blue: 0.65))
                            .frame(width: 15 * scale, height: 15 * scale)
                            .shadow(color: Color(red: 0.30, green: 0.96, blue: 0.65), radius: 7 * scale)
                        Text("SHORTCUTS")
                            .font(.system(size: 21 * scale, weight: .bold, design: .rounded))
                            .tracking(2.2 * scale)
                            .foregroundStyle(Color.white.opacity(0.82))
                    }
                    Spacer()
                    Text("command")
                        .font(.system(size: 46 * scale, weight: .semibold, design: .rounded))
                        .tracking(0.8 * scale)
                        .foregroundStyle(Color.white.opacity(0.96))
                }
                Spacer()
                Image(systemName: "command")
                    .font(.system(size: 112 * scale, weight: .semibold, design: .rounded))
                    .foregroundStyle(
                        LinearGradient(
                            colors: [
                                Color.white,
                                Color(red: 0.85, green: 0.94, blue: 1.0)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .shadow(color: glowColor.opacity(0.85), radius: 14 * scale)
            }
            .padding(.horizontal, 40 * scale)
            .padding(.vertical, 32 * scale)
            .frame(width: innerW, height: innerH)
            .offset(y: -6 * scale)
        }
    }
}

// MARK: - Concept B: Classic Magic Keyboard Hero ⌘ Key (Machined Silver Aluminum & Dark Keycap)

struct IconConceptB: View {
    var compact: Bool = false

    var body: some View {
        GeometryReader { geo in
            let size = geo.size.width
            let scale = size / 1024.0

            MacOSSquircle(compact: compact) {
                ZStack {
                    // Brushed Silver Apple Aluminum Unibody
                    LinearGradient(
                        colors: [
                            Color(red: 0.94, green: 0.95, blue: 0.97),
                            Color(red: 0.81, green: 0.83, blue: 0.87),
                            Color(red: 0.70, green: 0.73, blue: 0.79)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )

                    // Recessed dark anodized keyboard well
                    RoundedRectangle(cornerRadius: 136 * scale, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color(red: 0.12, green: 0.13, blue: 0.16),
                                    Color(red: 0.20, green: 0.22, blue: 0.27)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .frame(width: 688 * scale, height: 688 * scale)
                        .overlay(
                            RoundedRectangle(cornerRadius: 136 * scale, style: .continuous)
                                .strokeBorder(
                                    LinearGradient(
                                        colors: [
                                            Color.black.opacity(0.50),
                                            Color.white.opacity(0.70)
                                        ],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    ),
                                    lineWidth: 4 * scale
                                )
                        )

                    // Single Hero Dark Keycap inside the aluminum well
                    SculptedKeycap(
                        sfSymbol: "command",
                        label: compact ? nil : "command",
                        keySize: 616,
                        scale: scale,
                        palette: .darkSlate,
                        accentGlow: Color(red: 0.32, green: 0.64, blue: 1.0),
                        badgeColor: compact ? nil : Color(red: 0.28, green: 0.94, blue: 0.62),
                        symbolScale: compact ? 0.44 : 0.34
                    )
                }
            }
        }
    }
}

// MARK: - Concept C: Vibrant Cobalt-Violet Utility & Ivory Tactile Key Chord

struct IconConceptC: View {
    var compact: Bool = false

    var body: some View {
        GeometryReader { geo in
            let size = geo.size.width
            let scale = size / 1024.0

            MacOSSquircle(compact: compact) {
                ZStack {
                    // Rich vibrant macOS Sonoma/Sequoia Cobalt-Indigo-Violet gradient
                    LinearGradient(
                        colors: [
                            Color(red: 0.20, green: 0.44, blue: 0.99),
                            Color(red: 0.30, green: 0.22, blue: 0.88),
                            Color(red: 0.14, green: 0.10, blue: 0.46)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )

                    // Ambient warm cyan highlight
                    RadialGradient(
                        colors: [
                            Color(red: 0.35, green: 0.82, blue: 1.0).opacity(0.45),
                            Color.clear
                        ],
                        center: UnitPoint(x: 0.25, y: 0.20),
                        startRadius: 10 * scale,
                        endRadius: 520 * scale
                    )

                    // Subtle architectural grid lines
                    if !compact {
                        Path { path in
                            let step = 103.0 * scale
                            for i in 1..<8 {
                                let p = CGFloat(i) * step
                                path.move(to: CGPoint(x: p, y: 0))
                                path.addLine(to: CGPoint(x: p, y: 824 * scale))
                                path.move(to: CGPoint(x: 0, y: p))
                                path.addLine(to: CGPoint(x: 824 * scale, y: p))
                            }
                        }
                        .stroke(Color.white.opacity(0.08), lineWidth: 1.5 * scale)
                    }

                    // Ivory Magic Keyboard keycaps in a dynamic layered arrangement
                    if !compact {
                        // Secondary keycaps behind
                        SculptedKeycap(
                            sfSymbol: "option",
                            label: nil,
                            keySize: 274,
                            scale: scale,
                            palette: .ivory,
                            accentGlow: .white,
                            symbolScale: 0.35
                        )
                        .rotationEffect(.degrees(-8))
                        .offset(x: -158 * scale, y: -140 * scale)

                        SculptedKeycap(
                            sfSymbol: "shift",
                            label: nil,
                            keySize: 274,
                            scale: scale,
                            palette: .ivory,
                            accentGlow: .white,
                            symbolScale: 0.35
                        )
                        .rotationEffect(.degrees(8))
                        .offset(x: 158 * scale, y: -140 * scale)

                        // Hero front ivory keycap
                        SculptedKeycap(
                            sfSymbol: "command",
                            label: "command",
                            keySize: 440,
                            scale: scale,
                            palette: .ivory,
                            accentGlow: Color(red: 0.4, green: 0.7, blue: 1.0),
                            badgeColor: Color(red: 0.20, green: 0.50, blue: 1.0),
                            symbolScale: 0.34
                        )
                        .offset(y: 88 * scale)
                    } else {
                        SculptedKeycap(
                            sfSymbol: "command",
                            label: nil,
                            keySize: 640,
                            scale: scale,
                            palette: .ivory,
                            accentGlow: .white,
                            symbolScale: 0.44
                        )
                    }
                }
            }
        }
    }
}

// MARK: - Menu Bar Template Icon (3-Keycap Silhouette Matching App Icon)

struct MenuBarTemplateIcon: View {
    var body: some View {
        GeometryReader { geo in
            let s = geo.size.width / 18.0
            VStack(spacing: 1.5 * s) {
                HStack(spacing: 1.5 * s) {
                    RoundedRectangle(cornerRadius: 1.6 * s, style: .continuous)
                        .strokeBorder(Color.black, lineWidth: 1.35 * s)
                        .frame(width: 6.75 * s, height: 6.2 * s)
                        .overlay(
                            Image(systemName: "option")
                                .font(.system(size: 3.3 * s, weight: .bold))
                                .foregroundStyle(Color.black)
                        )
                    RoundedRectangle(cornerRadius: 1.6 * s, style: .continuous)
                        .strokeBorder(Color.black, lineWidth: 1.35 * s)
                        .frame(width: 6.75 * s, height: 6.2 * s)
                        .overlay(
                            Image(systemName: "shift.fill")
                                .font(.system(size: 3.1 * s, weight: .bold))
                                .foregroundStyle(Color.black)
                        )
                }
                RoundedRectangle(cornerRadius: 1.8 * s, style: .continuous)
                    .strokeBorder(Color.black, lineWidth: 1.45 * s)
                    .frame(width: 15.0 * s, height: 7.3 * s)
                    .overlay(
                        Image(systemName: "command")
                            .font(.system(size: 4.3 * s, weight: .bold))
                            .foregroundStyle(Color.black)
                    )
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }
}

// MARK: - Rendering Helper

@MainActor
func renderPNG<V: View>(_ view: V, pixelSize: Int, to url: URL) throws {
    let framed = view.frame(width: CGFloat(pixelSize), height: CGFloat(pixelSize))
    let renderer = ImageRenderer(content: framed)
    renderer.scale = 1.0
    guard let cgImage = renderer.cgImage else {
        throw NSError(domain: "IconGen", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to render CGImage"])
    }
    let rep = NSBitmapImageRep(cgImage: cgImage)
    rep.size = NSSize(width: pixelSize, height: pixelSize)
    guard let data = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "IconGen", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to encode PNG"])
    }
    try data.write(to: url)
}

@MainActor
func generateAppIconSet(concept: String, to appIconDir: URL) throws {
    try FileManager.default.createDirectory(at: appIconDir, withIntermediateDirectories: true)

    let specs: [(name: String, size: Int, compact: Bool)] = [
        ("icon_16x16.png", 16, true),
        ("icon_16x16@2x.png", 32, true),
        ("icon_32x32.png", 32, true),
        ("icon_32x32@2x.png", 64, false),
        ("icon_128x128.png", 128, false),
        ("icon_128x128@2x.png", 256, false),
        ("icon_256x256.png", 256, false),
        ("icon_256x256@2x.png", 512, false),
        ("icon_512x512.png", 512, false),
        ("icon_512x512@2x.png", 1024, false)
    ]

    for spec in specs {
        let outURL = appIconDir.appendingPathComponent(spec.name)
        switch concept.uppercased() {
        case "B":
            try renderPNG(IconConceptB(compact: spec.compact), pixelSize: spec.size, to: outURL)
        case "C":
            try renderPNG(IconConceptC(compact: spec.compact), pixelSize: spec.size, to: outURL)
        default:
            try renderPNG(IconConceptA(compact: spec.compact), pixelSize: spec.size, to: outURL)
        }
    }
}

@MainActor
func generateMenuBarIconSet(to menuBarDir: URL) throws {
    try FileManager.default.createDirectory(at: menuBarDir, withIntermediateDirectories: true)
    try renderPNG(MenuBarTemplateIcon(), pixelSize: 18, to: menuBarDir.appendingPathComponent("menubar_18x18.png"))
    try renderPNG(MenuBarTemplateIcon(), pixelSize: 36, to: menuBarDir.appendingPathComponent("menubar_18x18@2x.png"))

    let contentsJSON = """
    {
      "images" : [
        {
          "filename" : "menubar_18x18.png",
          "idiom" : "mac",
          "scale" : "1x"
        },
        {
          "filename" : "menubar_18x18@2x.png",
          "idiom" : "mac",
          "scale" : "2x"
        }
      ],
      "info" : {
        "author" : "xcode",
        "version" : 1
      },
      "properties" : {
        "template-rendering-intent" : "template"
      }
    }
    """
    try contentsJSON.write(to: menuBarDir.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)
}

@MainActor
func main() throws {
    let selectedConcept = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "A"
    let scriptURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
    let repoRoot = scriptURL.deletingLastPathComponent().deletingLastPathComponent()
    let appIconDir = repoRoot.appendingPathComponent("ShortcutManager/Assets.xcassets/AppIcon.appiconset")
    try generateAppIconSet(concept: selectedConcept, to: appIconDir)
    let menuBarDir = repoRoot.appendingPathComponent("ShortcutManager/Assets.xcassets/MenuBarIcon.imageset")
    try generateMenuBarIconSet(to: menuBarDir)
    print("Generated AppIcon.appiconset and MenuBarIcon.imageset using concept \(selectedConcept.uppercased()).")
}

try MainActor.assumeIsolated {
    try main()
}
