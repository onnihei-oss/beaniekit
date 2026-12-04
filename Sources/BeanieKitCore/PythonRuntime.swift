import Foundation

/// The one Python interpreter BeanieKit's engines run under, by absolute path (no PATH lookup).
/// `isolated` (-I) is for scripts that import nothing from their own folder. `standard` (-E -s)
/// still ignores PYTHON* variables and the user's site-packages, but keeps the script's folder on
/// sys.path, which engines that import sibling modules need.
public enum PythonRuntime {
    public static let executable = URL(fileURLWithPath: "/usr/bin/python3")
    public static let isolated = ["-I", "-B"]
    public static let standard = ["-E", "-s", "-B"]
}
