import SwiftUI
import BeanieKitCore

private struct WorkspaceProjectIDKey: EnvironmentKey {static let defaultValue: UUID? = nil}
extension EnvironmentValues {
    var workspaceProjectID: UUID? {get {self[WorkspaceProjectIDKey.self]} set {self[WorkspaceProjectIDKey.self]=newValue}}
}
