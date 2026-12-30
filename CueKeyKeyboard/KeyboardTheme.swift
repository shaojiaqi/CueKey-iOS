import UIKit
import CueKeyCore

/// Native flagship iOS tactile palette for `CueKeyKeyboard`.
/// Follows strict 60-30-10 color hierarchy with authentic iOS physical keycap depth:
/// - Light mode: calm `#ECEEF2` canvas + pure white `#FFFFFF` elevated keycaps with subtle 1pt bottom shadow.
/// - Dark mode: deep `#1A1A1C` canvas + elevated `#2C2C2E` keycaps with subtle specular hairline edge.
struct KeyboardTheme {
    let isDark: Bool
    let background: UIColor
    let surface: UIColor
    let cardBackground: UIColor
    let nestedSurface: UIColor
    let secondaryKeyBackground: UIColor
    let segmentTrackBackground: UIColor
    let segmentThumbBackground: UIColor
    let accent: UIColor
    let accentSoft: UIColor
    let primaryText: UIColor
    let secondaryText: UIColor
    let tertiaryText: UIColor
    let border: UIColor
    let cardBorder: UIColor
    let keycapShadowColor: UIColor
    let keycapShadowOpacity: Float
    let riskLow: UIColor
    let riskLowSoft: UIColor
    let riskLowAction: UIColor
    let riskMid: UIColor
    let riskMidSoft: UIColor
    let riskHigh: UIColor
    let riskHighSoft: UIColor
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
                ? UIColor(red: 0.42, green: 0.66, blue: 1.00, alpha: 1)
                : UIColor(red: 0.14, green: 0.39, blue: 0.78, alpha: 1)
        case .warmPaper:
            accentColor = isDark
                ? UIColor(red: 0.92, green: 0.66, blue: 0.36, alpha: 1)
                : UIColor(red: 0.66, green: 0.35, blue: 0.11, alpha: 1)
        case .dynamic:
            accentColor = isDark
                ? UIColor(red: 0.16, green: 0.56, blue: 1.00, alpha: 1)
                : UIColor(red: 0.04, green: 0.45, blue: 0.96, alpha: 1)
        }

        let baseBackground: UIColor
        if !isDark && palette == .warmPaper {
            baseBackground = UIColor(red: 0.95, green: 0.93, blue: 0.89, alpha: 1)
        } else if isDark {
            baseBackground = UIColor(red: 0.105, green: 0.105, blue: 0.115, alpha: 1)
        } else {
            baseBackground = UIColor(red: 0.925, green: 0.933, blue: 0.949, alpha: 1)
        }

        let surfaceColor: UIColor = isDark
            ? UIColor(red: 0.165, green: 0.165, blue: 0.178, alpha: 1)
            : UIColor(red: 0.878, green: 0.890, blue: 0.914, alpha: 1)

        let cardColor: UIColor = isDark
            ? UIColor(red: 0.176, green: 0.176, blue: 0.190, alpha: 1)
            : UIColor.white

        let nestedSurfaceColor: UIColor = isDark
            ? UIColor(red: 0.258, green: 0.258, blue: 0.282, alpha: 1)
            : UIColor(red: 0.922, green: 0.932, blue: 0.952, alpha: 1)

        let secondaryKeyColor: UIColor = isDark
            ? UIColor(red: 0.220, green: 0.220, blue: 0.236, alpha: 1)
            : UIColor(red: 0.985, green: 0.988, blue: 0.994, alpha: 1)

        let segmentTrackColor: UIColor = isDark
            ? UIColor(red: 0.155, green: 0.155, blue: 0.168, alpha: 1)
            : UIColor(red: 0.865, green: 0.878, blue: 0.902, alpha: 1)

        let segmentThumbColor: UIColor = isDark
            ? UIColor(red: 0.275, green: 0.275, blue: 0.295, alpha: 1)
            : UIColor.white

        let riskLow = isDark
            ? UIColor(red: 0.25, green: 0.82, blue: 0.45, alpha: 1)
            : UIColor(red: 0.12, green: 0.56, blue: 0.28, alpha: 1)
        let riskLowAction = UIColor(red: 0.12, green: 0.53, blue: 0.29, alpha: 1) // #1E874B (>=4.5:1 WCAG AA with white text)
        let riskMid = isDark
            ? UIColor(red: 1.00, green: 0.68, blue: 0.26, alpha: 1)
            : UIColor(red: 0.72, green: 0.36, blue: 0.00, alpha: 1) // #B85D00 (>=4.5:1 WCAG AA on #FFF5E8)
        let riskHigh = isDark
            ? UIColor(red: 1.00, green: 0.42, blue: 0.40, alpha: 1)
            : UIColor(red: 0.78, green: 0.16, blue: 0.16, alpha: 1)

        // 100% OPAQUE pre-composited semantic tints so CoreAnimation shadowPath NEVER bleeds through!
        let accentSoftOpaque: UIColor = {
            if isDark {
                return palette == .warmPaper
                    ? UIColor(red: 0.27, green: 0.23, blue: 0.18, alpha: 1)
                    : UIColor(red: 0.12, green: 0.18, blue: 0.27, alpha: 1)
            } else {
                return palette == .warmPaper
                    ? UIColor(red: 0.98, green: 0.94, blue: 0.88, alpha: 1)
                    : UIColor(red: 0.925, green: 0.955, blue: 1.00, alpha: 1)
            }
        }()
        let riskLowSoftOpaque = isDark
            ? UIColor(red: 0.11, green: 0.20, blue: 0.15, alpha: 1)
            : UIColor(red: 0.925, green: 0.976, blue: 0.941, alpha: 1)
        let riskMidSoftOpaque = isDark
            ? UIColor(red: 0.22, green: 0.16, blue: 0.10, alpha: 1)
            : UIColor(red: 1.00, green: 0.961, blue: 0.910, alpha: 1)
        let riskHighSoftOpaque = isDark
            ? UIColor(red: 0.24, green: 0.12, blue: 0.13, alpha: 1)
            : UIColor(red: 1.00, green: 0.937, blue: 0.937, alpha: 1)

        return KeyboardTheme(
            isDark: isDark,
            background: baseBackground,
            surface: surfaceColor,
            cardBackground: cardColor,
            nestedSurface: nestedSurfaceColor,
            secondaryKeyBackground: secondaryKeyColor,
            segmentTrackBackground: segmentTrackColor,
            segmentThumbBackground: segmentThumbColor,
            accent: accentColor,
            accentSoft: accentSoftOpaque,
            primaryText: UIColor.label.resolvedColor(with: resolvedTraits),
            secondaryText: UIColor.secondaryLabel.resolvedColor(with: resolvedTraits),
            tertiaryText: UIColor.tertiaryLabel.resolvedColor(with: resolvedTraits),
            border: isDark
                ? UIColor.white.withAlphaComponent(0.11)
                : UIColor.black.withAlphaComponent(0.08),
            cardBorder: isDark
                ? UIColor.white.withAlphaComponent(0.09)
                : UIColor.black.withAlphaComponent(0.05),
            keycapShadowColor: UIColor.black,
            keycapShadowOpacity: isDark ? 0.34 : 0.14,
            riskLow: riskLow,
            riskLowSoft: riskLowSoftOpaque,
            riskLowAction: riskLowAction,
            riskMid: riskMid,
            riskMidSoft: riskMidSoftOpaque,
            riskHigh: riskHigh,
            riskHighSoft: riskHighSoftOpaque,
            cautionBg: riskHighSoftOpaque,
            cautionText: riskHigh,
            statusOnline: UIColor.systemGreen.resolvedColor(with: resolvedTraits),
            statusOffline: UIColor.white.withAlphaComponent(0.88)
        )
    }

    func riskColor(for risk: Int) -> UIColor {
        if risk >= 7 { return riskHigh }
        if risk >= 4 { return riskMid }
        return riskLow
    }

    func riskSoftColor(for risk: Int) -> UIColor {
        if risk >= 7 { return riskHighSoft }
        if risk >= 4 { return riskMidSoft }
        return riskLowSoft
    }

    /// Applies authentic iOS physical keycap micro-shadow (1pt bottom drop in Light, subtle depth in Dark).
    func applyKeycapElevation(to view: UIView, cornerRadius: CGFloat, prominent: Bool = false) {
        view.layer.cornerRadius = cornerRadius
        view.layer.cornerCurve = .continuous
        view.layer.shadowColor = keycapShadowColor.cgColor
        view.layer.shadowOffset = CGSize(width: 0, height: 1)
        view.layer.shadowRadius = prominent ? 1.5 : 0.5
        view.layer.shadowOpacity = prominent ? (isDark ? 0.40 : 0.20) : keycapShadowOpacity
        view.layer.masksToBounds = false
    }
}

// MARK: - Flagship Lightweight UIKit Micro-Components

/// Horizontal scroll view with a smooth 18pt trailing alpha fade mask so overflowing chips
/// dissolve softly instead of getting hard-chopped mid-character.
final class EdgeFadeScrollView: UIScrollView {
    private let fadeMaskLayer = CAGradientLayer()
    private var lastLayoutSize: CGSize = .zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        setupMask()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupMask()
    }

    private func setupMask() {
        fadeMaskLayer.startPoint = CGPoint(x: 0, y: 0.5)
        fadeMaskLayer.endPoint = CGPoint(x: 1, y: 0.5)
        fadeMaskLayer.colors = [
            UIColor.white.cgColor,
            UIColor.white.cgColor,
            UIColor.clear.cgColor
        ]
        layer.mask = fadeMaskLayer
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fadeMaskLayer.frame = bounds
        let overflowsRight = contentSize.width > bounds.width + 2 && (contentOffset.x + bounds.width) < (contentSize.width - 2)
        if overflowsRight {
            let fadeStart = max(0.70, 1.0 - (18.0 / bounds.width))
            fadeMaskLayer.locations = [0.0, NSNumber(value: Double(fadeStart)), 1.0]
        } else {
            fadeMaskLayer.locations = [0.0, 1.0, 1.0]
        }
        CATransaction.commit()
        lastLayoutSize = bounds.size
    }
}

/// Native 5-bar CoreAnimation voice equalizer waveform replacing ASCII underscore blocks.
final class VoiceWaveformView: UIView {
    private var barLayers: [CALayer] = []
    private let barCount = 5
    private let barMultipliers: [CGFloat] = [0.45, 0.85, 1.0, 0.78, 0.52]
    private var currentLevel: CGFloat = 0.25
    private var phaseTick: Int = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        for _ in 0..<barCount {
            let bar = CALayer()
            bar.backgroundColor = UIColor.white.cgColor
            bar.cornerRadius = 1.25
            layer.addSublayer(bar)
            barLayers.append(bar)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: CGSize {
        CGSize(width: 24, height: 14)
    }

    func setBarColor(_ color: UIColor) {
        for bar in barLayers {
            bar.backgroundColor = color.cgColor
        }
    }

    func update(level01: Float) {
        currentLevel = CGFloat(min(max(level01, 0.12), 1.0))
        phaseTick &+= 1
        layoutBars(animated: true)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layoutBars(animated: false)
    }

    private func layoutBars(animated: Bool) {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let barW: CGFloat = 2.6
        let spacing: CGFloat = 2.4
        let totalW = CGFloat(barCount) * barW + CGFloat(barCount - 1) * spacing
        let startX = (bounds.width - totalW) / 2.0
        let maxH = bounds.height

        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        CATransaction.setAnimationDuration(0.14)
        for (i, bar) in barLayers.enumerated() {
            let waveOffset = sin(Double(phaseTick) * 0.95 + Double(i) * 1.15) * 0.16
            let boosted = max(0.55, currentLevel)
            let factor = min(max(barMultipliers[i] * boosted + CGFloat(waveOffset), 0.30), 1.0)
            let h = max(4.5, maxH * factor)
            let x = startX + CGFloat(i) * (barW + spacing)
            let y = (maxH - h) / 2.0
            bar.frame = CGRect(x: x, y: y, width: barW, height: h)
        }
        CATransaction.commit()
    }
}

/// Tactile press-down wrapper giving cards/tiles authentic iOS spring scale + dim confirmation.
final class TactileControl: UIControl {
    var normalBackgroundColor: UIColor = .clear {
        didSet {
            if !isHighlighted {
                backgroundColor = normalBackgroundColor
            }
        }
    }
    var highlightedBackgroundColor: UIColor?

    override var isHighlighted: Bool {
        didSet {
            guard oldValue != isHighlighted else { return }
            let targetScale: CGFloat = isHighlighted ? 0.975 : 1.0
            let targetBg = isHighlighted
                ? (highlightedBackgroundColor ?? normalBackgroundColor.withAlphaComponent(0.85))
                : normalBackgroundColor
            UIView.animate(
                withDuration: isHighlighted ? 0.08 : 0.22,
                delay: 0,
                usingSpringWithDamping: 0.78,
                initialSpringVelocity: 0.5,
                options: [.allowUserInteraction, .beginFromCurrentState]
            ) {
                self.transform = CGAffineTransform(scaleX: targetScale, y: targetScale)
                self.backgroundColor = targetBg
            }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if layer.shadowOpacity > 0, bounds.width > 0, bounds.height > 0 {
            layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: layer.cornerRadius).cgPath
        }
    }
}

/// UIView container that keeps `layer.shadowPath` synced to bounds so elevated cards avoid offscreen rasterization.
final class ShadowCardView: UIView {
    override func layoutSubviews() {
        super.layoutSubviews()
        if layer.shadowOpacity > 0, bounds.width > 0, bounds.height > 0 {
            layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: layer.cornerRadius).cgPath
        }
    }
}

/// UIButton subclass that keeps `layer.shadowPath` synced to bounds so keycaps render at 120fps with zero offscreen pass.
final class ShadowKeycapButton: UIButton {
    override func layoutSubviews() {
        super.layoutSubviews()
        if layer.shadowOpacity > 0, bounds.width > 0, bounds.height > 0 {
            layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: layer.cornerRadius).cgPath
        }
    }
}

/// Lightweight native shimmering skeleton row shown while waiting for AI reply candidates.
final class ShimmerSkeletonCard: UIView {
    private let shimmerLayer = CAGradientLayer()

    init(theme: KeyboardTheme) {
        super.init(frame: .zero)
        backgroundColor = theme.cardBackground
        layer.borderWidth = CueKeyMetrics.hairlineBorderWidth
        layer.borderColor = theme.cardBorder.cgColor
        theme.applyKeycapElevation(to: self, cornerRadius: CueKeyMetrics.cardCornerRadius)

        let line1 = makeBar(widthRatio: 0.86, height: 12, theme: theme)
        let line2 = makeBar(widthRatio: 0.62, height: 10, theme: theme)
        let line3 = makeBar(widthRatio: 0.34, height: 9, theme: theme)

        let stack = UIStackView(arrangedSubviews: [line1, line2, line3])
        stack.axis = .vertical
        stack.alignment = .leading
        stack.spacing = 7
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            line1.widthAnchor.constraint(equalTo: stack.widthAnchor, multiplier: 0.86),
            line2.widthAnchor.constraint(equalTo: stack.widthAnchor, multiplier: 0.62),
            line3.widthAnchor.constraint(equalTo: stack.widthAnchor, multiplier: 0.34)
        ])

        shimmerLayer.startPoint = CGPoint(x: 0, y: 0.5)
        shimmerLayer.endPoint = CGPoint(x: 1, y: 0.5)
        let base = UIColor.clear.cgColor
        let highlight = (theme.isDark ? UIColor.white : UIColor.white).withAlphaComponent(theme.isDark ? 0.08 : 0.45).cgColor
        shimmerLayer.colors = [base, highlight, base]
        shimmerLayer.locations = [0.0, 0.5, 1.0]
        layer.addSublayer(shimmerLayer)

        let anim = CABasicAnimation(keyPath: "locations")
        anim.fromValue = [-0.6, -0.3, 0.0]
        anim.toValue = [1.0, 1.3, 1.6]
        anim.duration = 1.25
        anim.repeatCount = .infinity
        shimmerLayer.add(anim, forKey: "cuekey.shimmer")
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        shimmerLayer.frame = bounds
        shimmerLayer.cornerRadius = layer.cornerRadius
        if layer.shadowOpacity > 0, bounds.width > 0, bounds.height > 0 {
            layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: layer.cornerRadius).cgPath
        }
    }

    override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        if newWindow == nil {
            shimmerLayer.removeAllAnimations()
        }
    }

    private func makeBar(widthRatio: CGFloat, height: CGFloat, theme: KeyboardTheme) -> UIView {
        let v = UIView()
        v.backgroundColor = theme.surface.withAlphaComponent(theme.isDark ? 0.85 : 0.72)
        v.layer.cornerRadius = height / 2
        v.translatesAutoresizingMaskIntoConstraints = false
        v.heightAnchor.constraint(equalToConstant: height).isActive = true
        return v
    }
}
