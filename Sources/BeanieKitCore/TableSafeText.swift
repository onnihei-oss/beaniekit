import Foundation

/// Model text shown as plain text with limited inline Markdown (bold, italic, code). Links become plain text
/// followed by their address, images are never loaded, and nothing in it can open or fetch anything.
public enum TableSafeText {
    public static func render(_ source: String) -> AttributedString {
        var options = AttributedString.MarkdownParsingOptions()
        options.interpretedSyntax = .inlineOnlyPreservingWhitespace
        options.failurePolicy = .returnPartiallyParsedIfPossible
        guard let parsed = try? AttributedString(markdown: source, options: options) else { return AttributedString(source) }
        var out = AttributedString()
        for run in parsed.runs {
            var piece = AttributedString(parsed[run.range])
            piece.link = nil
            piece.imageURL = nil
            out.append(piece)
            if let link = run.link { out.append(AttributedString(" (\(link.absoluteString))")) }
        }
        return out
    }

    /// Markdown for a file or the clipboard: an image (`![alt](url)` or an `<img>` tag) becomes its alt text in
    /// brackets, so an exported document never carries a remote image link that a viewer would fetch.
    public static func stripImages(_ markdown: String) -> String {
        var text = markdown
        let patterns: [(String, String)] = [
            (#"!\[([^\]\n]*)\]\([^)\n]*\)"#, "[image removed: $1]"),
            (#"!\[([^\]\n]*)\]\[[^\]\n]*\]"#, "[image removed: $1]"),
            (#"(?i)<img\b[^>]*>"#, "[image removed]"),
        ]
        for (pattern, replacement) in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            text = regex.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length),
                                                  withTemplate: replacement)
        }
        return text
    }
}
