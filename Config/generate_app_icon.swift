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
    var secondarySymbol: String? = nil
    var label: String? = nil
    var keySize: CGFloat
    var scale: CGFloat
    var palette: KeycapPalette = .darkSlate
    var accentGlow: Color = Color(red: 0.35, green: 0.55, blue: 1.0)
    var badgeColor: Color? = nil
    var symbolScale: CGFloat = 0.34

    private var isLight: Bool { palette == .ivory }

    var body: some View {
        let w = keySize * scale
        let outerRadius = keySize * 0.22 * scale
        let innerSize = keySize * 0.83 * scale
        let innerRadius = keySize * 0.16 * scale

        ZStack {
            // Backlit underglow
            RoundedRectangle(cornerRadius: outerRadius * 1.1, style: .continuous)
                .fill(accentGlow.opacity(isLight ? 0.38 : 0.65))
                .frame(width: w * 0.96, height: w * 0.96)
                .offset(y: 8 * scale)
                .blur(radius: 20 * scale)

            // Keycap drop shadow in well
            RoundedRectangle(cornerRadius: outerRadius, style: .continuous)
                .fill(Color.black.opacity(isLight ? 0.38 : 0.68))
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
                                    Color.white.opacity(isLight ? 0.92 : 0.48),
                                    Color.white.opacity(0.10),
                                    Color.black.opacity(0.45)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: max(1.0, 2.8 * scale)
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
                                    Color.white.opacity(isLight ? 0.95 : 0.36),
                                    Color.white.opacity(isLight ? 0.45 : 0.12),
                                    Color.white.opacity(isLight ? 0.75 : 0.42)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: max(1.0, 2.2 * scale)
                        )
                        .offset(y: -5 * scale)
                )

            // Legend (Symbol + Optional Label)
            if let label = label {
                VStack(spacing: 0) {
                    HStack(alignment: .top) {
                        if let secondarySymbol = secondarySymbol {
                            Image(systemName: secondarySymbol)
                                .font(.system(size: keySize * 0.12 * scale, weight: .bold, design: .rounded))
                                .foregroundStyle(badgeColor ?? accentGlow)
                                .shadow(color: (badgeColor ?? accentGlow).opacity(0.7), radius: 8 * scale)
                                .padding(.top, keySize * 0.01 * scale)
                        } else if let badgeColor = badgeColor {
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
                                    : Color.white.opacity(0.90)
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
                Color(red: 0.28, green: 0.47, blue: 0.94),
                Color(red: 0.17, green: 0.28, blue: 0.66),
                Color(red: 0.10, green: 0.16, blue: 0.42)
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
                Color(red: 0.20, green: 0.36, blue: 0.80),
                Color(red: 0.30, green: 0.52, blue: 0.98)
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
                    Color(red: 0.14, green: 0.20, blue: 0.40),
                    Color(red: 0.26, green: 0.40, blue: 0.78)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        } else {
            return LinearGradient(
                colors: [
                    Color.white,
                    Color(red: 0.82, green: 0.92, blue: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }
}

// MARK: - Concept A: Midnight & Electric Indigo Centered Emblem (Minimalist & Coherent)

struct IconConceptA: View {
    var compact: Bool = false

    var body: some View {
        GeometryReader { geo in
            let size = geo.size.width
            let scale = size / 1024.0

            MacOSSquircle(compact: compact) {
                ZStack {
                    // Deep Midnight Space-Black metallic base
                    LinearGradient(
                        colors: [
                            Color(red: 0.14, green: 0.16, blue: 0.24),
                            Color(red: 0.07, green: 0.08, blue: 0.14),
                            Color(red: 0.04, green: 0.05, blue: 0.09)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )

                    // Ambient electric-indigo radial glow
                    RadialGradient(
                        colors: [
                            Color(red: 0.25, green: 0.55, blue: 1.0).opacity(0.45),
                            Color.clear
                        ],
                        center: .center,
                        startRadius: 40 * scale,
                        endRadius: 420 * scale
                    )

                    // Single Minimalist Centered Electric-Indigo Keycap (no text clutter, matches MenuBarTemplateA 1:1)
                    SculptedKeycap(
                        sfSymbol: "command",
                        label: nil,
                        keySize: compact ? 700 : 648,
                        scale: scale,
                        palette: .electricIndigo,
                        accentGlow: Color(red: 0.28, green: 0.62, blue: 1.0),
                        symbolScale: 0.46
                    )
                }
            }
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

// MARK: - Concept C: Cobalt-Violet & Ivory 3D Tactile Keycap (Bold Centered ⌘ + 3D Skirt)

struct IconConceptC: View {
    var compact: Bool = false

    var body: some View {
        GeometryReader { geo in
            let size = geo.size.width
            let scale = size / 1024.0

            MacOSSquircle(compact: compact) {
                ZStack {
                    // Rich vibrant Cobalt-Indigo-Violet gradient
                    LinearGradient(
                        colors: [
                            Color(red: 0.22, green: 0.46, blue: 1.0),
                            Color(red: 0.34, green: 0.22, blue: 0.92),
                            Color(red: 0.16, green: 0.10, blue: 0.50)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )

                    // Ambient cyan top-left highlight
                    RadialGradient(
                        colors: [
                            Color(red: 0.38, green: 0.82, blue: 1.0).opacity(0.42),
                            Color.clear
                        ],
                        center: UnitPoint(x: 0.25, y: 0.20),
                        startRadius: 10 * scale,
                        endRadius: 500 * scale
                    )

                    // Prominent 3D Sculpted Ivory Keycap with thick physical bottom bevel (matches MenuBarTemplateC 1:1)
                    ZStack {
                        // Deep drop shadow
                        RoundedRectangle(cornerRadius: 142 * scale, style: .continuous)
                            .fill(Color.black.opacity(0.42))
                            .frame(width: 620 * scale, height: 620 * scale)
                            .offset(y: 28 * scale)
                            .blur(radius: 22 * scale)

                        // Thick 3D bottom keycap skirt (cobalt-tinted aluminum/ivory base)
                        RoundedRectangle(cornerRadius: 142 * scale, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [
                                        Color(red: 0.82, green: 0.86, blue: 0.95),
                                        Color(red: 0.62, green: 0.68, blue: 0.84),
                                        Color(red: 0.46, green: 0.52, blue: 0.72)
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            .frame(width: 620 * scale, height: 620 * scale)
                            .offset(y: 12 * scale)
                            .overlay(
                                RoundedRectangle(cornerRadius: 142 * scale, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.65), lineWidth: 3 * scale)
                                    .offset(y: 12 * scale)
                            )

                        // Raised concave ivory top keycap dish
                        RoundedRectangle(cornerRadius: 118 * scale, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [
                                        Color(red: 0.95, green: 0.97, blue: 1.0),
                                        Color.white
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            .frame(width: 548 * scale, height: 516 * scale)
                            .offset(y: -24 * scale)
                            .overlay(
                                RoundedRectangle(cornerRadius: 118 * scale, style: .continuous)
                                    .strokeBorder(Color.white, lineWidth: 3 * scale)
                                    .offset(y: -24 * scale)
                            )

                        // Bold centered Cobalt-Indigo ⌘ symbol on the dish
                        Image(systemName: "command")
                            .font(.system(size: 276 * scale, weight: .bold, design: .rounded))
                            .foregroundStyle(
                                LinearGradient(
                                    colors: [
                                        Color(red: 0.16, green: 0.24, blue: 0.58),
                                        Color(red: 0.28, green: 0.38, blue: 0.88)
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            .offset(y: -24 * scale)
                    }
                }
            }
        }
    }
}

// MARK: - Monochrome Template Menu Bar Icons (18x18pt / 36x36px)
// All three status bar icons use a clean, single-keycap silhouette matching the app icons.

/// Option A: Solid filled rounded keycap with negative-space `⌘` cutout (bold, high-contrast badge)
struct MenuBarTemplateA: View {
    var body: some View {
        GeometryReader { geo in
            let s = geo.size.width / 36.0
            ZStack {
                // Filled continuous squircle keycap
                RoundedRectangle(cornerRadius: 7.5 * s, style: .continuous)
                    .fill(Color.black)
                    .frame(width: 29.0 * s, height: 29.0 * s)

                // Subtle inner keycap dish rim cutout
                RoundedRectangle(cornerRadius: 5.5 * s, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.28), lineWidth: 1.2 * s)
                    .frame(width: 24.0 * s, height: 24.0 * s)
                    .blendMode(.destinationOut)

                // Crisp negative-space ⌘ symbol
                Image(systemName: "command")
                    .font(.system(size: 15.0 * s, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.white)
                    .blendMode(.destinationOut)
            }
            .compositingGroup()
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }
}

/// Option B: Outlined aluminum bezel + inner dish + `⌘` (kept as-is per user preference)
struct MenuBarTemplateB: View {
    var body: some View {
        GeometryReader { geo in
            let s = geo.size.width / 36.0
            ZStack {
                // Outer aluminum bezel
                RoundedRectangle(cornerRadius: 7.5 * s, style: .continuous)
                    .strokeBorder(Color.black, lineWidth: 2.4 * s)
                    .frame(width: 30.0 * s, height: 30.0 * s)

                // Inner keycap dish
                RoundedRectangle(cornerRadius: 5.0 * s, style: .continuous)
                    .fill(Color.black.opacity(0.16))
                    .frame(width: 23.0 * s, height: 23.0 * s)

                // Command symbol
                Image(systemName: "command")
                    .font(.system(size: 15.0 * s, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.black)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }
}

/// Option C: Clean keycap outline with a tactile 3D bottom lip & crisp `⌘`
struct MenuBarTemplateC: View {
    var body: some View {
        GeometryReader { geo in
            let s = geo.size.width / 36.0
            ZStack {
                // 3D bottom keycap skirt
                RoundedRectangle(cornerRadius: 7.5 * s, style: .continuous)
                    .fill(Color.black)
                    .frame(width: 29.0 * s, height: 29.0 * s)

                // Cut out the concave top keycap dish, leaving a thicker bottom 3D bevel
                RoundedRectangle(cornerRadius: 5.5 * s, style: .continuous)
                    .fill(Color.white)
                    .frame(width: 24.6 * s, height: 23.0 * s)
                    .offset(y: -1.2 * s)
                    .blendMode(.destinationOut)

                // Command symbol centered on the keycap dish
                Image(systemName: "command")
                    .font(.system(size: 14.2 * s, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.black)
                    .offset(y: -1.2 * s)
            }
            .compositingGroup()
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
func renderConcept(_ concept: String, compact: Bool, pixelSize: Int, to url: URL) throws {
    switch concept.uppercased() {
    case "A":
        try renderPNG(IconConceptA(compact: compact), pixelSize: pixelSize, to: url)
    case "B":
        try renderPNG(IconConceptB(compact: compact), pixelSize: pixelSize, to: url)
    case "C":
        try renderPNG(IconConceptC(compact: compact), pixelSize: pixelSize, to: url)
    default:
        throw NSError(domain: "IconGen", code: 3, userInfo: [NSLocalizedDescriptionKey: "Unknown concept '\(concept)'. Expected A, B, or C."])
    }
}

@MainActor
func renderMenuBarConcept(_ concept: String, pixelSize: Int, to url: URL) throws {
    switch concept.uppercased() {
    case "A":
        try renderPNG(MenuBarTemplateA(), pixelSize: pixelSize, to: url)
    case "B":
        try renderPNG(MenuBarTemplateB(), pixelSize: pixelSize, to: url)
    case "C":
        try renderPNG(MenuBarTemplateC(), pixelSize: pixelSize, to: url)
    default:
        throw NSError(domain: "IconGen", code: 3, userInfo: [NSLocalizedDescriptionKey: "Unknown concept '\(concept)'. Expected A, B, or C."])
    }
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
        try renderConcept(concept, compact: spec.compact, pixelSize: spec.size, to: outURL)
    }
}

@MainActor
func generateImageSet(concept: String, name: String, in xcassetsDir: URL) throws {
    let imagesetDir = xcassetsDir.appendingPathComponent("\(name).imageset")
    try FileManager.default.createDirectory(at: imagesetDir, withIntermediateDirectories: true)

    let file1x = "\(name).png"
    let file2x = "\(name)@2x.png"
    try renderConcept(concept, compact: false, pixelSize: 512, to: imagesetDir.appendingPathComponent(file1x))
    try renderConcept(concept, compact: false, pixelSize: 1024, to: imagesetDir.appendingPathComponent(file2x))

    let contentsJSON = """
    {
      "images" : [
        {
          "filename" : "\(file1x)",
          "idiom" : "mac",
          "scale" : "1x"
        },
        {
          "filename" : "\(file2x)",
          "idiom" : "mac",
          "scale" : "2x"
        }
      ],
      "info" : {
        "author" : "xcode",
        "version" : 1
      }
    }
    """
    try contentsJSON.write(to: imagesetDir.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)
}

@MainActor
func generateMenuBarImageSet(concept: String, name: String, in xcassetsDir: URL) throws {
    let imagesetDir = xcassetsDir.appendingPathComponent("\(name).imageset")
    try FileManager.default.createDirectory(at: imagesetDir, withIntermediateDirectories: true)

    let file1x = "menubar_18x18.png"
    let file2x = "menubar_18x18@2x.png"
    try renderMenuBarConcept(concept, pixelSize: 18, to: imagesetDir.appendingPathComponent(file1x))
    try renderMenuBarConcept(concept, pixelSize: 36, to: imagesetDir.appendingPathComponent(file2x))

    let contentsJSON = """
    {
      "images" : [
        {
          "filename" : "\(file1x)",
          "idiom" : "mac",
          "scale" : "1x"
        },
        {
          "filename" : "\(file2x)",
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
    try contentsJSON.write(to: imagesetDir.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)
}

@MainActor
func main() throws {
    let rawConcept = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "A"
    let selectedConcept = rawConcept.uppercased()
    guard ["A", "B", "C"].contains(selectedConcept) else {
        fputs("Error: Unknown concept '\(rawConcept)'. Expected one of: A, B, C.\n", stderr)
        exit(1)
    }
    let scriptURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
    let repoRoot = scriptURL.deletingLastPathComponent().deletingLastPathComponent()
    let xcassetsDir = repoRoot.appendingPathComponent("ShortcutManager/Assets.xcassets")
    let appIconDir = xcassetsDir.appendingPathComponent("AppIcon.appiconset")

    try generateAppIconSet(concept: selectedConcept, to: appIconDir)
    try generateMenuBarImageSet(concept: selectedConcept, name: "MenuBarIcon", in: xcassetsDir)
    for c in ["A", "B", "C"] {
        try generateImageSet(concept: c, name: "AppIcon\(c)", in: xcassetsDir)
        try generateMenuBarImageSet(concept: c, name: "MenuBarIcon\(c)", in: xcassetsDir)
    }
    print("Generated AppIcon.appiconset, AppIconA/B/C.imageset, and MenuBarIconA/B/C.imageset in Assets.xcassets.")
}

try MainActor.assumeIsolated {
    try main()
}
