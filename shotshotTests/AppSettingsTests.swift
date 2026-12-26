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

    @Test func recordingSettingsPersistAndDefaultToOff() {
        let settings = AppSettings.shared
        let suite = UserDefaults(suiteName: AppSettings.testDefaultsSuiteName)
        let original = settings.recordingOptions
        defer {
            settings.recordSystemAudio = original.recordsSystemAudio
            settings.recordMicrophone = original.recordsMicrophone
            settings.showMouseClicks = original.showsMouseClicks
        }

        // Tests start from a cleared suite, so these are the defaults.
        if suite?.object(forKey: "recordSystemAudio") == nil {
            #expect(original == RecordingOptions())
        }

        settings.recordSystemAudio = true
        settings.recordMicrophone = true
        settings.showMouseClicks = true
        #expect(suite?.bool(forKey: "recordSystemAudio") == true)
        #expect(suite?.bool(forKey: "recordMicrophone") == true)
        #expect(suite?.bool(forKey: "showMouseClicks") == true)
        #expect(settings.recordingOptions == RecordingOptions(
            recordsSystemAudio: true, recordsMicrophone: true, showsMouseClicks: true
        ))
    }
}
