import Foundation

/// Planning lenses only. Applying them preserves the selected models, identities and reviewers.
public enum CreativeBrief {
    public static let question = "Refine BeanieKit's native Mac Workbench and Harri. Keep it calm and legible for daily use: dark blue-grey panes, cream ink, square keys with a hard bottom edge, Atkinson Hyperlegible text at 12 pt or larger, pixel type only for page titles. Colour marks state only: needs you, running, failed. Harri is a small pixel-art wizard with a pointed hat and a staff; he reports and never acts. Propose one improvement to the rail, a page header or the Harri card. Preserve exact one-use approvals and honest status. Give one small SwiftUI milestone, a visual acceptance check and the strongest dissent. This is design planning; do not execute tools or edit files."
    public static let roles = ["Art direction", "Harri character", "Native UI", "Visual critique"]
    public static func applying(to team: TeamConfiguration) throws -> TeamConfiguration {
        try team.validate()
        let lenses: [String]
        switch team.members.count {
        case 2:
            lenses = ["Art direction, visual hierarchy and Harri character identity; propose a distinctive coherent Workbench, calm and readable at 12 pt.",
                      "Native UX, SwiftUI implementation, accessibility and visual critique; challenge the art direction with a feasible small milestone."]
        case 3:
            lenses = ["Art direction and hierarchy: a calm Workbench, readable navigation, cream ink on dark blue-grey, colour only for state.",
                      "Harri character and help: a recognizable pixel-art wizard with a pointed hat; calm truthful states, compact layout and hidden-avatar mode.",
                      "Native SwiftUI implementation, accessibility and visual critique: a feasible small milestone, keyboard use, contrast and compact layouts."]
        default:
            lenses = ["Art direction and hierarchy: a distinctive coherent Workbench with cream ink on dark blue-grey and colour only for needs you, running and failed.",
                      "Harri character and help: a recognizable pixel-art wizard with a pointed hat; small-size readability, calm truthful states and hidden-avatar mode.",
                      "Native SwiftUI UX and implementation: feasible components, navigation, keyboard focus and approval controls without a framework rewrite.",
                      "Visual critique and accessibility: challenge unsupported design claims, check compact layouts, contrast, motion and error/empty states."]
        }
        var value = team
        for index in value.members.indices { value.members[index].focus = lenses[index] }
        try value.validate(); return value
    }
}
