import Foundation

public enum WorkspaceError: LocalizedError {
    case invalid(String)
    public var errorDescription: String? { if case .invalid(let value) = self { return value }; return nil }
}

public enum Workspace {
    public static let markers = ["Package.swift", "scripts/process_host.py", "roundtable/team_runner.py",
                                 "guardian/beaniekit_guardian.py", "toolbox/audit.py"]
    public static func validate(_ path: String) throws -> URL {
        guard path.hasPrefix("/"), !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw WorkspaceError.invalid("Select an absolute BeanieKit project folder in Settings.")
        }
        let root = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath()
        for marker in markers { _ = try script(marker, inside: root) }
        return root
    }
    public static func script(_ relative: String, inside root: URL) throws -> URL {
        let file = root.appendingPathComponent(relative).standardizedFileURL
        let resolved = file.resolvingSymlinksInPath()
        guard resolved.path.hasPrefix(root.path + "/"), resolved == file,
              FileManager.default.isReadableFile(atPath: file.path),
              (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
            throw WorkspaceError.invalid("Missing or redirected project file: \(relative). Select the complete BeanieKit folder.")
        }
        return file
    }
    /// Info.plist key that `scripts/make-dev-app.sh` sets to the checkout it built from, so a copy of the
    /// app outside the checkout (for example in ~/Applications) still finds its engines and `local-data/`.
    public static let buildRootKey = "BKWorkspaceRoot"

    /// UserDefaults key for the folder the owner picked with "Choose folder…" when nothing else found one. Read last by `locate`.
    public static let chosenRootKey = "BKChosenWorkspaceRoot"

    public enum Source: String { case environment, launchFolder, buildRecord, chosenFolder, none }

    /// Finds the BeanieKit folder: `BEANIEKIT_ROOT` first, then the launch folder and the executable's
    /// folders and their parents (dev runs and UI fixtures), then the folder recorded at build time, then the folder the owner chose.
    public static func locate(environment: [String: String] = ProcessInfo.processInfo.environment,
                              workingDirectory: String = FileManager.default.currentDirectoryPath,
                              executable: String = CommandLine.arguments[0],
                              buildRoot: String? = Bundle.main.object(forInfoDictionaryKey: buildRootKey) as? String,
                              chosenRoot: String? = UserDefaults.standard.string(forKey: chosenRootKey))
        -> (path: String, source: Source) {
        if let explicit = environment["BEANIEKIT_ROOT"], !explicit.isEmpty { return (explicit, .environment) }
        for startingPath in [workingDirectory, URL(fileURLWithPath: executable).deletingLastPathComponent().path] {
            var location = URL(fileURLWithPath: startingPath)
            for _ in 0..<10 {
                if (try? validate(location.path)) != nil { return (location.path, .launchFolder) }
                let parent = location.deletingLastPathComponent()
                if parent == location { break }
                location = parent
            }
        }
        if let buildRoot, let valid = try? validate(buildRoot) { return (valid.path, .buildRecord) }
        if let chosenRoot, let valid = try? validate(chosenRoot) { return (valid.path, .chosenFolder) }
        return ("", .none)
    }

    public static func discover(environment: [String: String] = ProcessInfo.processInfo.environment,
                                workingDirectory: String = FileManager.default.currentDirectoryPath,
                                executable: String = CommandLine.arguments[0],
                                buildRoot: String? = Bundle.main.object(forInfoDictionaryKey: buildRootKey) as? String) -> String {
        locate(environment: environment, workingDirectory: workingDirectory, executable: executable, buildRoot: buildRoot).path
    }
}

public enum PreviewCommand {
    case roundtable(topic: String, mode: String, objective: String, web: Bool)
    case guardian(path: String, kind: String)
    case toolbox(full: Bool)
    case skillLinks
    case webAudit(path: String)

    public func request(root path: String, timeout: TimeInterval = 30) throws -> ProcessRequest {
        let root = try Workspace.validate(path)
        let relative: String
        let arguments: [String]
        switch self {
        case .roundtable(let topic, let mode, let objective, let web):
            guard !topic.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  ["quick", "deep"].contains(mode), ["brainstorm", "plan", "review"].contains(objective) else {
                throw WorkspaceError.invalid("Enter a brief and select a valid session mode.")
            }
            relative = "roundtable/team_runner.py"
            arguments = ["--topic", topic, "--mode", mode, "--task-type", objective,
                         "--config", web ? "configs/web_team.json" : "configs/team.json"]
        case .guardian(let folder, let kind):
            guard folder.hasPrefix("/"), ["downloads", "captures"].contains(kind) else {
                throw WorkspaceError.invalid("Choose a folder and scan type first.")
            }
            relative = "guardian/beaniekit_guardian.py"
            arguments = ["scan-folder", "--path", folder, "--kind", kind, "--json"]
        case .toolbox(let full):
            relative = "toolbox/audit.py"; arguments = [full ? "--list-catalog" : "--summary"]
        case .skillLinks:
            relative = "scripts/link_shared_skills.py"; arguments = []
        case .webAudit(let folder):
            guard folder.hasPrefix("/") else { throw WorkspaceError.invalid("Choose a website folder first.") }
            relative = "webstudio/site_audit.py"; arguments = ["--path", folder]
        }
        _ = try Workspace.script(relative, inside: root)
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:" + (environment["PATH"] ?? "")
        environment["PYTHONDONTWRITEBYTECODE"] = "1"
        environment["PYTHONNOUSERSITE"] = "1"
        environment.removeValue(forKey: "PYTHONPATH")
        environment.removeValue(forKey: "PYTHONSTARTUP")
        return ProcessRequest(executable: PythonRuntime.executable,
                              arguments: PythonRuntime.standard + [root.appendingPathComponent("scripts/process_host.py").path,
                                          relative] + arguments,
                              directory: root, environment: environment, timeout: timeout,
                              isolatedProcessGroup: true)
    }
}

public struct TeamPreview: Decodable {
    public struct Role: Decodable, Identifiable {
        public let role: String
        public let provider: String
        public let model: String
        public let phase: String
        public let binary_state: String
        public let authentication: String
        public var id: String { phase + role }
    }
    public let mode: String
    public let calls: Int
    public let roles: [Role]
    public let note: String
}

/// Harmless folder references live inside the launched repository, not global agent settings.
public struct WorkspaceConfiguration: Codable, Equatable {
    public var root: String
    public init(root: String) { self.root = root }
    public static func load(from launchRoot: URL) throws -> Self {
        let url = launchRoot.appendingPathComponent("local-config/ui-settings.json")
        guard FileManager.default.fileExists(atPath: url.path) else { return Self(root: launchRoot.path) }
        _ = try Workspace.script("local-config/ui-settings.json", inside: launchRoot)
        let value = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
        _ = try Workspace.validate(value.root)
        return value
    }
    public func save(in launchRoot: URL) throws {
        _ = try Workspace.validate(root)
        let directory = launchRoot.appendingPathComponent("local-config")
        guard directory.resolvingSymlinksInPath() == directory else {
            throw WorkspaceError.invalid("Settings directory must not be a symlink.")
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                              attributes: [.posixPermissions: 0o700])
        let target = directory.appendingPathComponent("ui-settings.json")
        guard target.resolvingSymlinksInPath() == target else {
            throw WorkspaceError.invalid("Settings file must not be a symlink.")
        }
        try JSONEncoder().encode(self).write(to: target, options: .atomic)
    }
}
