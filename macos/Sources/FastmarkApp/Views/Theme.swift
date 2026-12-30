import AppKit

/// Apple HIG-aligned semantic typography & color palette.
/// Automatically responds to Light Mode, Dark Mode, and Accent Color changes.
struct MarkdownTheme {
    let zoom: CGFloat
    let fontStyle: ReadingFontStyle

    var bodyFontSize: CGFloat { 15.0 * zoom }
    var codeFontSize: CGFloat { 13.0 * zoom }
    var maxColumnWidth: CGFloat { 740.0 * zoom }
    var horizontalPadding: CGFloat { 40.0 * zoom }
    var verticalPadding: CGFloat { 36.0 * zoom }

    // MARK: Semantic Colors
    var pageBackground: NSColor { .textBackgroundColor }
    var textPrimary: NSColor { .labelColor }
    var textSecondary: NSColor { .secondaryLabelColor }
    var textTertiary: NSColor { .tertiaryLabelColor }
    var accent: NSColor { .controlAccentColor }
    var linkColor: NSColor { .linkColor }
    var ruleColor: NSColor { .separatorColor }
    var quoteBarColor: NSColor { .controlAccentColor.withAlphaComponent(0.55) }

    var codeBlockBackground: NSColor {
        NSColor(name: nil) { appearance in
            if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
                return NSColor(white: 1.0, alpha: 0.055)
            }
            return NSColor(white: 0.0, alpha: 0.035)
        }
    }

    var codeBlockBorder: NSColor {
        NSColor(name: nil) { appearance in
            if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
                return NSColor(white: 1.0, alpha: 0.10)
            }
            return NSColor(white: 0.0, alpha: 0.08)
        }
    }

    var inlineCodeBackground: NSColor {
        NSColor(name: nil) { appearance in
            if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
                return NSColor(white: 1.0, alpha: 0.09)
            }
            return NSColor(white: 0.0, alpha: 0.055)
        }
    }

    var tableHeaderBackground: NSColor {
        NSColor(name: nil) { appearance in
            if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
                return NSColor(white: 1.0, alpha: 0.06)
            }
            return NSColor(white: 0.0, alpha: 0.03)
        }
    }

    var findHighlightBackground: NSColor {
        NSColor.systemYellow.withAlphaComponent(0.42)
    }

    var findActiveHighlightBackground: NSColor {
        NSColor.systemOrange.withAlphaComponent(0.65)
    }

    // Syntax colors (subtle, accessible in both light & dark modes)
    var syntaxKeyword: NSColor { .systemPink }
    var syntaxString: NSColor { .systemGreen }
    var syntaxComment: NSColor { .secondaryLabelColor }
    var syntaxNumber: NSColor { .systemOrange }

    // MARK: Fonts (Optical sizing via NSFontDescriptor.SystemDesign)
    func proseFont(size: CGFloat, bold: Bool = false, italic: Bool = false) -> NSFont {
        let weight: NSFont.Weight = bold ? .semibold : .regular
        let design: NSFontDescriptor.SystemDesign = (fontStyle == .serif) ? .serif : .default
        var font = NSFont.systemFont(ofSize: size, weight: weight)
        if let desc = font.fontDescriptor.withDesign(design) {
            font = NSFont(descriptor: desc, size: size) ?? font
        }
        if italic {
            let traits: NSFontDescriptor.SymbolicTraits = bold ? [.bold, .italic] : [.italic]
            if let italicDesc = font.fontDescriptor.withSymbolicTraits(traits) as NSFontDescriptor? {
                font = NSFont(descriptor: italicDesc, size: size) ?? font
            }
        }
        return font
    }

    func headingFont(level: Int) -> NSFont {
        let scale: CGFloat
        let weight: NSFont.Weight
        switch level {
        case 1: scale = 2.05; weight = .bold
        case 2: scale = 1.55; weight = .bold
        case 3: scale = 1.28; weight = .semibold
        case 4: scale = 1.12; weight = .semibold
        case 5: scale = 1.00; weight = .semibold
        default: scale = 0.92; weight = .semibold
        }
        let size = bodyFontSize * scale
        let design: NSFontDescriptor.SystemDesign = (fontStyle == .serif) ? .serif : .default
        var font = NSFont.systemFont(ofSize: size, weight: weight)
        if let desc = font.fontDescriptor.withDesign(design) {
            font = NSFont(descriptor: desc, size: size) ?? font
        }
        return font
    }

    func monoFont(size: CGFloat? = nil, bold: Bool = false) -> NSFont {
        NSFont.monospacedSystemFont(ofSize: size ?? codeFontSize, weight: bold ? .semibold : .regular)
    }

    func lineHeight(forHeading level: Int) -> CGFloat {
        switch level {
        case 1: return bodyFontSize * 2.45
        case 2: return bodyFontSize * 1.95
        case 3: return bodyFontSize * 1.65
        default: return bodyFontSize * 1.45
        }
    }

    var bodyLineHeightMultiple: CGFloat { 1.52 }
    var codeLineHeightMultiple: CGFloat { 1.42 }
}
