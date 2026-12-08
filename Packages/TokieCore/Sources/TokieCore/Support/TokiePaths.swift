import Foundation

/// Well-known locations shared by Tokie.app, TokieHelper and the `tokie` CLI.
///
/// Everything lives in `~/Library/Application Support/Tokie/` (no sandbox container).
/// Set `TOKIE_HOME` to point every process at a different directory (tests, demos).
public enum TokiePaths {
    public static var supportDirectory: URL {
        if let override = ProcessInfo.processInfo.environment["TOKIE_HOME"], !override.isEmpty {
            return URL(fileURLWithPath: (override as NSString).expandingTildeInPath, isDirectory: true)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("Tokie", isDirectory: true)
    }

    public static var databaseURL: URL { supportDirectory.appendingPathComponent("tokie.sqlite") }
    public static var socketURL: URL { supportDirectory.appendingPathComponent("helper.sock") }
    public static var lockURL: URL { supportDirectory.appendingPathComponent("helper.lock") }

    @discardableResult
    public static func ensureSupportDirectory() throws -> URL {
        let dir = supportDirectory
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return dir
    }
}

public enum TokieBundleID {
    public static let app = "com.tokie.app"
    public static let helper = "com.tokie.helper"
    public static let launchAgentPlist = "com.tokie.helper.plist"
}
