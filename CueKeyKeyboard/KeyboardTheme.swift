import UIKit
import CueKeyCore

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

    static func resolve(themeMode: ThemeMode, palette: ColorPalette, traits: UITraitCollection) -> KeyboardTheme {
        let isDark: Bool
        switch themeMode {
        case .dark: isDark = true
        case .light: isDark = false
        case .system: isDark = traits.userInterfaceStyle == .dark
        }

        let accentColor: UIColor
        switch palette {
        case .slateBlue:
            accentColor = isDark ? UIColor(red: 0.42, green: 0.64, blue: 0.98, alpha: 1) : UIColor(red: 0.16, green: 0.39, blue: 0.78, alpha: 1)
        case .warmPaper:
            accentColor = isDark ? UIColor(red: 0.90, green: 0.64, blue: 0.36, alpha: 1) : UIColor(red: 0.68, green: 0.38, blue: 0.14, alpha: 1)
        case .dynamic:
            accentColor = isDark ? UIColor(red: 0.38, green: 0.72, blue: 0.95, alpha: 1) : UIColor(red: 0.12, green: 0.47, blue: 0.76, alpha: 1)
        }

        if isDark {
            return KeyboardTheme(
                background: UIColor(red: 0.09, green: 0.10, blue: 0.12, alpha: 1),
                surface: UIColor(red: 0.14, green: 0.15, blue: 0.18, alpha: 1),
                cardBackground: UIColor(red: 0.17, green: 0.19, blue: 0.23, alpha: 1),
                accent: accentColor,
                accentSoft: accentColor.withAlphaComponent(0.18),
                primaryText: UIColor(white: 0.95, alpha: 1),
                secondaryText: UIColor(white: 0.68, alpha: 1),
                border: UIColor(white: 1.0, alpha: 0.12),
                riskLow: UIColor(red: 0.24, green: 0.75, blue: 0.48, alpha: 1),
                riskMid: UIColor(red: 0.96, green: 0.68, blue: 0.22, alpha: 1),
                riskHigh: UIColor(red: 0.94, green: 0.36, blue: 0.36, alpha: 1),
                cautionBg: UIColor(red: 0.38, green: 0.14, blue: 0.14, alpha: 1),
                cautionText: UIColor(red: 1.0, green: 0.78, blue: 0.76, alpha: 1)
            )
        } else {
            let bg: UIColor = palette == .warmPaper
                ? UIColor(red: 0.96, green: 0.94, blue: 0.90, alpha: 1)
                : UIColor(red: 0.93, green: 0.94, blue: 0.96, alpha: 1)
            return KeyboardTheme(
                background: bg,
                surface: UIColor(white: 1.0, alpha: 0.92),
                cardBackground: UIColor.white,
                accent: accentColor,
                accentSoft: accentColor.withAlphaComponent(0.12),
                primaryText: UIColor(white: 0.11, alpha: 1),
                secondaryText: UIColor(white: 0.44, alpha: 1),
                border: UIColor(white: 0.0, alpha: 0.10),
                riskLow: UIColor(red: 0.12, green: 0.58, blue: 0.34, alpha: 1),
                riskMid: UIColor(red: 0.82, green: 0.48, blue: 0.06, alpha: 1),
                riskHigh: UIColor(red: 0.80, green: 0.18, blue: 0.18, alpha: 1),
                cautionBg: UIColor(red: 1.0, green: 0.92, blue: 0.91, alpha: 1),
                cautionText: UIColor(red: 0.72, green: 0.14, blue: 0.14, alpha: 1)
            )
        }
    }

    func riskColor(for risk: Int) -> UIColor {
        if risk >= 7 { return riskHigh }
        if risk >= 4 { return riskMid }
        return riskLow
    }
}
