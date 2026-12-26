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

    @Test func gifSettingsPersistAndHaveDefaults() {
        let settings = AppSettings.shared
        let suite = UserDefaults(suiteName: AppSettings.testDefaultsSuiteName)
        let originalRate = settings.gifFrameRate
        let originalWidth = settings.gifMaxWidth
        defer {
            settings.gifFrameRate = originalRate
            settings.gifMaxWidth = originalWidth
        }

        #expect(AppSettings.gifFrameRates.contains(10))
        #expect(AppSettings.gifMaxWidths.contains(640))

        settings.gifFrameRate = 15
        settings.gifMaxWidth = 0
        #expect(suite?.integer(forKey: "gifFrameRate") == 15)
        #expect(suite?.object(forKey: "gifMaxWidth") as? Int == 0)
    }

    @Test func showMouseClicksPersists() {
        let settings = AppSettings.shared
        let original = settings.showMouseClicks
        defer { settings.showMouseClicks = original }

        settings.showMouseClicks = true

        #expect(UserDefaults(suiteName: AppSettings.testDefaultsSuiteName)?.bool(forKey: "showMouseClicks") == true)
    }

    @Test func choosingASaveFolderStoresThePath() throws {
        let settings = AppSettings.shared
        let originalPath = settings.savePath
        defer { settings.savePath = originalPath }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("shotshot-save-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        settings.setSaveFolder(folder)

        let defaults = UserDefaults(suiteName: AppSettings.testDefaultsSuiteName)
        #expect(settings.savePath == folder.path)
        #expect(defaults?.string(forKey: "savePath") == folder.path)
        // The security-scoped bookmark itself can only be created by the signed, sandboxed app,
        // and the grant comes from an open panel, so it is not covered by automated tests.
    }
}
