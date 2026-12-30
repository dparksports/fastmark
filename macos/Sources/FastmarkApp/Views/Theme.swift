import AppKit

/// Shared Titanium, Warm Ivory & Coral-Vermilion palette matching the app icon.
enum AppPalette {
    static let vermilion = NSColor(srgbRed: 1.0, green: 0.271, blue: 0.227, alpha: 1.0) // #FF453A

    static func isDark(_ appearance: NSAppearance) -> Bool {
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    static let pageBackground = NSColor(name: nil) { app in
        isDark(app)
            ? NSColor(srgbRed: 0.122, green: 0.129, blue: 0.149, alpha: 1.0) // #1F2126
            : NSColor(srgbRed: 0.988, green: 0.984, blue: 0.949, alpha: 1.0) // #FCFBF2
    }

    static let surfaceElevated = NSColor(name: nil) { app in
        isDark(app)
            ? NSColor(srgbRed: 0.169, green: 0.176, blue: 0.204, alpha: 1.0) // #2B2D34
            : NSColor(srgbRed: 0.949, green: 0.937, blue: 0.902, alpha: 1.0) // #F2EFE6
    }

    static let inlineCodeBackground = NSColor(name: nil) { app in
        isDark(app)
            ? NSColor(srgbRed: 0.208, green: 0.220, blue: 0.259, alpha: 1.0)
            : NSColor(srgbRed: 0.925, green: 0.910, blue: 0.867, alpha: 1.0)
    }

    static let hairline = NSColor(name: nil) { app in
        isDark(app)
            ? NSColor(srgbRed: 0.220, green: 0.231, blue: 0.267, alpha: 1.0) // #383B44
            : NSColor(srgbRed: 0.898, green: 0.882, blue: 0.847, alpha: 1.0) // #E5E1D8
    }

    static let textPrimary = NSColor(name: nil) { app in
        isDark(app)
            ? NSColor(srgbRed: 0.961, green: 0.953, blue: 0.918, alpha: 1.0) // #F5F3EA
            : NSColor(srgbRed: 0.180, green: 0.180, blue: 0.200, alpha: 1.0) // #2E2E33
    }

    static let textSecondary = NSColor(name: nil) { app in
        isDark(app)
            ? NSColor(srgbRed: 0.639, green: 0.627, blue: 0.588, alpha: 1.0) // #A3A096
            : NSColor(srgbRed: 0.431, green: 0.424, blue: 0.400, alpha: 1.0) // #6E6C66
    }

    static let textTertiary = NSColor(name: nil) { app in
        isDark(app)
            ? NSColor(srgbRed: 0.486, green: 0.478, blue: 0.451, alpha: 1.0)
            : NSColor(srgbRed: 0.549, green: 0.537, blue: 0.502, alpha: 1.0)
    }
}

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
    var pageBackground: NSColor { AppPalette.pageBackground }
    var textPrimary: NSColor { AppPalette.textPrimary }
    var textSecondary: NSColor { AppPalette.textSecondary }
    var textTertiary: NSColor { AppPalette.textTertiary }
    var accent: NSColor { AppPalette.vermilion }
    var linkColor: NSColor { .linkColor }
    var ruleColor: NSColor { AppPalette.hairline }
    var quoteBarColor: NSColor { AppPalette.vermilion.withAlphaComponent(0.75) }

    var codeBlockBackground: NSColor { AppPalette.surfaceElevated }
    var codeBlockBorder: NSColor { AppPalette.hairline }
    var inlineCodeBackground: NSColor { AppPalette.inlineCodeBackground }
    var tableHeaderBackground: NSColor { AppPalette.surfaceElevated }

    var findHighlightBackground: NSColor {
        NSColor.systemYellow.withAlphaComponent(0.42)
    }

    var findActiveHighlightBackground: NSColor {
        AppPalette.vermilion.withAlphaComponent(0.42)
    }

    // Syntax colors (subtle, accessible in both light & dark modes)
    var syntaxKeyword: NSColor { .systemPink }
    var syntaxString: NSColor { .systemGreen }
    var syntaxComment: NSColor { AppPalette.textSecondary }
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
