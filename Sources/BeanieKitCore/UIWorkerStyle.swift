import Foundation

public enum UIWorkerStyleError: LocalizedError {
    case invalid
    public var errorDescription: String? { "The UI design must use the reviewed format, bounded text and supported visual choices." }
}

/// Declarative appearance only. No paths, code, URLs, tools or permission fields.
public struct UIWorkerStyle: Codable, Equatable, Sendable {
    public var version: Int
    public var headline: String
    public var subtitle: String
    public var layout: String
    public var density: String
    public var accent: String
    public var butlerSize: Int
    public init(version: Int = 1, headline: String, subtitle: String, layout: String, density: String, accent: String, butlerSize: Int) {
        self.version = version; self.headline = headline; self.subtitle = subtitle; self.layout = layout
        self.density = density; self.accent = accent; self.butlerSize = butlerSize
    }
    public func validate() throws {
        guard version == 1, ["split", "stacked"].contains(layout), ["compact", "comfortable"].contains(density),
              ["teal", "brass"].contains(accent), [56, 64, 72, 80].contains(butlerSize),
              !headline.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, headline.utf8.count <= 96,
              !subtitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, subtitle.utf8.count <= 180,
              (headline + subtitle).unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else { throw UIWorkerStyleError.invalid }
    }
    public static func decodeReply(_ text: String) throws -> Self {
        let data = Data(text.utf8)
        guard data.count <= 4000, let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              Set(object.keys) == Set(["version", "headline", "subtitle", "layout", "density", "accent", "butlerSize"]) else { throw UIWorkerStyleError.invalid }
        let value = try JSONDecoder().decode(Self.self, from: data); try value.validate(); return value
    }
}
