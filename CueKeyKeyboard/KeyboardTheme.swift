import UIKit
import CueKeyCore

/// Native semantic iOS color palette for `CueKeyKeyboard`.
/// Uses UIKit semantic system colors with subtle palette tinting and hairline 0.5pt borders
/// so light and dark modes match the native system keyboard seamlessly.
struct KeyboardTheme {
    let background: UIColor
    let surface: UIColor
    let cardBackground: UIColor
    let accent: UIColor
    let accentSoft: UIColor
    let primaryText: UIColor
    let secondaryText: UIColor
    let border: UIColor
    let riskLow: UIColor
    let riskMid: UIColor
    let riskHigh: UIColor
    let cautionBg: UIColor
    let cautionText: UIColor
    let statusOnline: UIColor
    let statusOffline: UIColor

    static func resolve(themeMode: ThemeMode, palette: ColorPalette, traits: UITraitCollection) -> KeyboardTheme {
        let isDark: Bool
        switch themeMode {
        case .dark: isDark = true
        case .light: isDark = false
        case .system: isDark = traits.userInterfaceStyle == .dark
        }

        let resolvedTraits = UITraitCollection(userInterfaceStyle: isDark ? .dark : .light)

        let accentColor: UIColor
        switch palette {
        case .slateBlue:
            accentColor = isDark
                ? UIColor(red: 0.40, green: 0.65, blue: 1.00, alpha: 1)
                : UIColor(red: 0.14, green: 0.40, blue: 0.82, alpha: 1)
        case .warmPaper:
            accentColor = isDark
                ? UIColor(red: 0.92, green: 0.65, blue: 0.34, alpha: 1)
                : UIColor(red: 0.70, green: 0.38, blue: 0.12, alpha: 1)
        case .dynamic:
            accentColor = UIColor.systemBlue.resolvedColor(with: resolvedTraits)
        }

        let baseBackground: UIColor
        if !isDark && palette == .warmPaper {
            baseBackground = UIColor(red: 0.96, green: 0.94, blue: 0.90, alpha: 1)
        } else {
            baseBackground = UIColor.secondarySystemBackground.resolvedColor(with: resolvedTraits)
        }

        let surfaceColor = UIColor.tertiarySystemBackground.resolvedColor(with: resolvedTraits)
        let cardColor = isDark
            ? UIColor.tertiarySystemBackground.resolvedColor(with: resolvedTraits)
            : UIColor.systemBackground.resolvedColor(with: resolvedTraits)

        return KeyboardTheme(
            background: baseBackground,
            surface: surfaceColor,
            cardBackground: cardColor,
            accent: accentColor,
            accentSoft: accentColor.withAlphaComponent(isDark ? 0.20 : 0.12),
            primaryText: UIColor.label.resolvedColor(with: resolvedTraits),
            secondaryText: UIColor.secondaryLabel.resolvedColor(with: resolvedTraits),
            border: UIColor.separator.resolvedColor(with: resolvedTraits),
            riskLow: UIColor.systemGreen.resolvedColor(with: resolvedTraits),
            riskMid: UIColor.systemOrange.resolvedColor(with: resolvedTraits),
            riskHigh: UIColor.systemRed.resolvedColor(with: resolvedTraits),
            cautionBg: UIColor.systemRed.resolvedColor(with: resolvedTraits).withAlphaComponent(isDark ? 0.22 : 0.12),
            cautionText: UIColor.systemRed.resolvedColor(with: resolvedTraits),
            statusOnline: UIColor.systemGreen.resolvedColor(with: resolvedTraits),
            statusOffline: UIColor.systemOrange.resolvedColor(with: resolvedTraits)
        )
    }

    func riskColor(for risk: Int) -> UIColor {
        if risk >= 7 { return riskHigh }
        if risk >= 4 { return riskMid }
        return riskLow
    }
}
