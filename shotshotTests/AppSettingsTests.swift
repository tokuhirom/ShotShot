import Foundation
import Testing
@testable import ShotShot

@MainActor
struct AppSettingsTests {
    @Test func testsUseAnIsolatedDefaultsSuite() {
        let settings = AppSettings.shared
        let original = settings.lineWidth
        defer { settings.lineWidth = original }

        settings.lineWidth = 7.5

        let suite = UserDefaults(suiteName: AppSettings.testDefaultsSuiteName)
        #expect(suite?.double(forKey: "lineWidth") == 7.5)
        #expect(UserDefaults.standard.object(forKey: "lineWidth") as? Double != 7.5)
    }
}
