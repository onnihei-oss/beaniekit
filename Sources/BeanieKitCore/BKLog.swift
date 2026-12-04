import os

/// Unified logging. Read with:
/// `log show --last 5m --predicate 'subsystem == "io.github.onnihei-oss.beaniekit"'`
/// Interpolated values are private unless marked `.public`, so paths and text stay out of the log
/// on a normal Mac. Only fixed words, counts, statuses and versions are public.
public enum BKLog {
    public static let subsystem = "io.github.onnihei-oss.beaniekit"
    public static let app = Logger(subsystem: subsystem, category: "app")
    public static let workspace = Logger(subsystem: subsystem, category: "workspace")
    public static let storage = Logger(subsystem: subsystem, category: "storage")
    public static let process = Logger(subsystem: subsystem, category: "process")
}
