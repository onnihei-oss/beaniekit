import SwiftUI
import AppKit
import CoreText

/// Bundled Workbench fonts (design spec section 2). Static TTFs in Resources/, SIL OFL for the Atkinson families.
/// Registered once for this process through the app's resource bundle; nothing is installed system-wide.
enum BKFonts {
    static let files = ["AtkinsonHyperlegibleNext-Regular", "AtkinsonHyperlegibleNext-Medium", "AtkinsonHyperlegibleNext-Bold",
                        "AtkinsonHyperlegibleMono-Regular", "AtkinsonHyperlegibleMono-Medium", "BeaniePixelExt-Regular"]

    /// PostScript names after registration. The embedded pixel font keeps its own registration (`WorkshopPixelFont`).
    static let body = "AtkinsonHyperlegibleNext-Regular", bodyMedium = "AtkinsonHyperlegibleNext-Medium", bodyBold = "AtkinsonHyperlegibleNext-Bold"
    static let mono = "AtkinsonHyperlegibleMono-Regular", monoMedium = "AtkinsonHyperlegibleMono-Medium"
    static let pixelExt = "BeaniePixelExt-Regular"

    /// Registers every bundled font once. Returns the names that are usable afterwards, for the gallery's font check.
    @discardableResult static func register() -> [String: Bool] { registration }

    private static let registration: [String: Bool] = {
        var result: [String: Bool] = [:]
        for file in files {
            if let url = WorkshopAssets.bundle?.url(forResource: file, withExtension: "ttf") {
                var error: Unmanaged<CFError>?
                // Already registered in this process counts as success.
                _ = CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error)
            }
            result[file] = isAvailable(file)
        }
        return result
    }()

    static func isAvailable(_ postScriptName: String) -> Bool {
        let font = CTFontCreateWithName(postScriptName as CFString, 12, nil)
        return CTFontCopyPostScriptName(font) as String == postScriptName
    }

    /// The embedded pixel font with the extended glyphs (`· ? > < % # = … › €`) from Beanie Pixel Ext as fallback.
    static func pixel(_ size: CGFloat) -> Font {
        register()
        let base = WorkshopPixelFont.name
        let fallback = CTFontDescriptorCreateWithNameAndSize(pixelExt as CFString, size)
        let attributes = [kCTFontNameAttribute: base, kCTFontCascadeListAttribute: [fallback]] as [CFString: Any]
        let descriptor = CTFontDescriptorCreateWithAttributes(attributes as CFDictionary)
        return Font(CTFontCreateWithFontDescriptor(descriptor, size, nil))
    }
}

/// Type roles (design spec section 2). Minimum size 12; pixel font only at 20 or 30 and never for sentences.
enum BKType {
    static func body(_ size: CGFloat = BKSize.body) -> Font { BKFonts.register(); return .custom(BKFonts.body, fixedSize: size) }
    static func medium(_ size: CGFloat = BKSize.body) -> Font { BKFonts.register(); return .custom(BKFonts.bodyMedium, fixedSize: size) }
    static func bold(_ size: CGFloat = BKSize.body) -> Font { BKFonts.register(); return .custom(BKFonts.bodyBold, fixedSize: size) }
    static var small: Font { body(BKSize.small) }
    static var chat: Font { body(BKSize.chat) }
    static var question: Font { body(BKSize.question) }
    /// Labels, code, status line, timestamps.
    static func mono(_ size: CGFloat = BKSize.label) -> Font { BKFonts.register(); return .custom(BKFonts.mono, fixedSize: size) }
    static func monoMedium(_ size: CGFloat = BKSize.label) -> Font { BKFonts.register(); return .custom(BKFonts.monoMedium, fixedSize: size) }
    /// Section labels: mono 12, caps, 1.5 pt tracking. Apply `.tracking(BKSize.labelTracking)` and uppercase the text.
    static var sectionLabel: Font { monoMedium(BKSize.label) }
    /// Shortcut caps use SF Mono so ⌘ and ↵ render at full height.
    static var shortcut: Font { .system(size: BKSize.shortcut, design: .monospaced) }
    static var pixelSmall: Font { BKFonts.pixel(BKSize.pixelSmall) }
    static var pixelLarge: Font { BKFonts.pixel(BKSize.pixelLarge) }
}

/// A section label in the spec's style: mono, caps, tracked, secondary ink.
struct BKSectionLabel: View {
    let text: String
    var body: some View {
        Text(text.uppercased()).font(BKType.sectionLabel).tracking(BKSize.labelTracking).foregroundStyle(BKColor.ink2)
            .accessibilityLabel(text).accessibilityAddTraits(.isHeader)
    }
}
