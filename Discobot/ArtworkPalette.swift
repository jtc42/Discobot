import MusicKit
import SwiftUI

struct ArtworkPalette {
    struct Background: Equatable {
        let base: Color
        let blobs: [Color]
    }

    struct Foreground {
        let primary: Color
        let secondary: Color
        let progressTrack: Color
        let playFill: Color
        let playLabel: Color
    }

    let artwork: Artwork?
    let colorScheme: ColorScheme

    private var isDark: Bool { colorScheme == .dark }

    // Leave room for blending when neighboring artwork gradients crossfade.
    private var backdropLuminance: Double { isDark ? 0.075 : 0.60 }

    var background: Background {
        Self.background(for: artwork?.backgroundColor, isDark: isDark)
    }

    static func background(for color: CGColor?, isDark: Bool) -> Background {
        let source = OKLCH(color) ?? OKLCH(lightness: 0, chroma: 0, hue: 0)
        // Give near-black artwork a faint cool tint while keeping ordinary greys neutral.
        let usesBlackTint = isDark && color != nil && source.lightness < 0.12 && source.chroma < 0.005
        let hue = usesBlackTint ? 4.45 : source.hue
        let chroma = usesBlackTint ? 0.012 : min(source.chroma * (isDark ? 0.8 : 0.48), isDark ? 0.115 : 0.065)
        let lightness = isDark ? 0.35 : 0.92
        let hueShiftStrength = min(chroma / 0.06, 1)

        func shade(lightnessOffset: Double, hueOffset: Double, chromaScale: Double) -> Color {
            OKLCH(
                lightness: lightness + lightnessOffset,
                chroma: chroma * chromaScale,
                hue: hue + hueOffset * .pi / 180 * hueShiftStrength
            )
            .fittedColor(luminanceLimit: isDark ? 0.070 : 0.63, minimum: !isDark)
        }

        return Background(
            base: shade(lightnessOffset: 0, hueOffset: 0, chromaScale: 1),
            blobs: [
                shade(lightnessOffset: -0.055, hueOffset: 17, chromaScale: 1.0),
                shade(lightnessOffset: -0.02, hueOffset: 6, chromaScale: 0.7),
                shade(lightnessOffset: 0.025, hueOffset: -7, chromaScale: 1.05),
                shade(lightnessOffset: 0.055, hueOffset: -17, chromaScale: 0.85)
            ]
        )
    }

    var primaryText: Color {
        textColor(OKLCH(artwork?.primaryTextColor), lightness: isDark ? 0.96 : 0.39, chromaCap: 0.10, contrast: 7)
    }

    var foreground: Foreground {
        let primary = OKLCH(artwork?.primaryTextColor)
        let secondary = OKLCH(artwork?.secondaryTextColor) ?? primary
        let background = OKLCH(artwork?.backgroundColor)
        // Very dark artwork often has more usable colour in the text metadata.
        let accent = (background?.chroma ?? 0) >= 0.015 ? background : (secondary ?? background)

        return Foreground(
            primary: primaryText,
            secondary: textColor(secondary, lightness: isDark ? 0.84 : 0.49, chromaCap: 0.13, contrast: 4.5),
            progressTrack: textColor(primary, lightness: isDark ? 0.71 : 0.55, chromaCap: 0.08, contrast: 3),
            playFill: textColor(accent, lightness: isDark ? 0.77 : 0.49, chromaCap: 0.17, contrast: 3),
            playLabel: isDark ? .black : .white
        )
    }

    private func textColor(_ source: OKLCH?, lightness: Double, chromaCap: Double, contrast: Double) -> Color {
        // Solve the relative luminance contrast ratio for the foreground.
        let limit = isDark
            ? contrast * (backdropLuminance + 0.05) - 0.05
            : (backdropLuminance + 0.05) / contrast - 0.05
        return OKLCH(lightness: lightness, chroma: min(source?.chroma ?? 0, chromaCap), hue: source?.hue ?? 0)
            .fittedColor(luminanceLimit: limit, minimum: isDark)
    }
}

private struct OKLCH {
    let lightness: Double
    let chroma: Double
    let hue: Double

    private static let linearSRGB = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)

    init(lightness: Double, chroma: Double, hue: Double) {
        self.lightness = lightness
        self.chroma = chroma
        self.hue = hue
    }

    init?(_ color: CGColor?) {
        guard let space = Self.linearSRGB,
              let components = color?.converted(to: space, intent: .relativeColorimetric, options: nil)?.components,
              components.count == 4 else { return nil }

        // Björn Ottosson's linear sRGB to OKLab transform.
        let r = Double(components[0])
        let g = Double(components[1])
        let b = Double(components[2])
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        let a = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
        let yellowBlue = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s

        lightness = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
        let measuredChroma = hypot(a, yellowBlue)
        chroma = measuredChroma < 0.003 ? 0 : measuredChroma
        hue = atan2(yellowBlue, a)
    }

    func fittedColor(luminanceLimit: Double, minimum: Bool) -> Color {
        var rgb = inGamut(lightness: lightness)

        if !rgb.meets(luminanceLimit, minimum: minimum) {
            // Move just far enough toward white or black to meet the luminance limit.
            var failing = lightness
            var passing: Double = minimum ? 1 : 0
            rgb = inGamut(lightness: passing)
            for _ in 0..<12 {
                let midpoint = (failing + passing) / 2
                let sample = inGamut(lightness: midpoint)
                if sample.meets(luminanceLimit, minimum: minimum) {
                    passing = midpoint
                    rgb = sample
                } else {
                    failing = midpoint
                }
            }
        }
        return Color(.sRGBLinear, red: rgb.red, green: rgb.green, blue: rgb.blue)
    }

    private func inGamut(lightness: Double) -> LinearRGB {
        let a = cos(hue)
        let b = sin(hue)
        let fullColor = linearRGB(lightness: lightness, a: a * chroma, b: b * chroma)
        guard !fullColor.isInGamut else { return fullColor }

        // Reduce chroma along the same hue instead of clipping individual RGB channels.
        var lower = 0.0
        var upper = chroma
        var rgb = linearRGB(lightness: lightness, a: 0, b: 0)
        for _ in 0..<12 {
            let midpoint = (lower + upper) / 2
            let sample = linearRGB(lightness: lightness, a: a * midpoint, b: b * midpoint)
            if sample.isInGamut {
                lower = midpoint
                rgb = sample
            } else {
                upper = midpoint
            }
        }
        return rgb
    }

    private func linearRGB(lightness: Double, a: Double, b: Double) -> LinearRGB {
        let lRoot = lightness + 0.3963377774 * a + 0.2158037573 * b
        let mRoot = lightness - 0.1055613458 * a - 0.0638541728 * b
        let sRoot = lightness - 0.0894841775 * a - 1.2914855480 * b
        let l = lRoot * lRoot * lRoot
        let m = mRoot * mRoot * mRoot
        let s = sRoot * sRoot * sRoot
        return LinearRGB(
            red: 4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
            green: -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
            blue: -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s
        )
    }
}

private struct LinearRGB {
    let red: Double
    let green: Double
    let blue: Double

    var isInGamut: Bool {
        min(red, green, blue) >= 0 && max(red, green, blue) <= 1
    }

    func meets(_ limit: Double, minimum: Bool) -> Bool {
        let luminance = 0.2126 * red + 0.7152 * green + 0.0722 * blue
        return minimum ? luminance >= limit : luminance <= limit
    }
}
