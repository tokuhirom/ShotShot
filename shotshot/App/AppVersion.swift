import Foundation

/// The app's version as shown to users, e.g. "2026.1226.1 (42)".
///
/// Release builds get CFBundleShortVersionString from the release tag and CFBundleVersion
/// from the workflow run number (both passed to xcodebuild by release.yml).
enum AppVersion {
    static var display: String {
        display(info: Bundle.main.infoDictionary ?? [:])
    }

    static func display(info: [String: Any]) -> String {
        let version = (info["CFBundleShortVersionString"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "?"
        guard let build = info["CFBundleVersion"] as? String, !build.isEmpty, build != version else {
            return version
        }
        return "\(version) (\(build))"
    }
}
