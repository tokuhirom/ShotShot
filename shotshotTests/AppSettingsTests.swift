import Foundation
import Testing
@testable import ShotShot

struct OpenSaveFolderTests {
    @Test func createsAMissingFolder() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("shotshot-open-\(UUID().uuidString)/a").path
        defer { try? FileManager.default.removeItem(atPath: (path as NSString).deletingLastPathComponent) }
        let url = try MenuBarManager.prepareSaveFolder(at: path)
        #expect(url.path == path)
        #expect(FileManager.default.fileExists(atPath: path))
    }

    @Test func throwsWhenTheFolderCannotBeCreated() {
        #expect(throws: (any Error).self) {
            _ = try MenuBarManager.prepareSaveFolder(at: "/System/shotshot-not-allowed")
        }
    }
}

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

struct AppVersionTests {
    @Test func releaseVersionWithBuildNumber() {
        let info: [String: Any] = ["CFBundleShortVersionString": "2026.1226.1", "CFBundleVersion": "42"]
        #expect(AppVersion.display(info: info) == "2026.1226.1 (42)")
    }

    @Test func buildNumberIsLeftOutWhenMissingOrTheSame() {
        #expect(AppVersion.display(info: ["CFBundleShortVersionString": "1.0"]) == "1.0")
        #expect(AppVersion.display(info: ["CFBundleShortVersionString": "1.0", "CFBundleVersion": "1.0"]) == "1.0")
    }

    @Test func missingVersionShowsAPlaceholder() {
        #expect(AppVersion.display(info: [:]) == "?")
    }
}

struct SavePathMigrationTests {
    private let legacy = ["/Users/me/Library/Application Support/ShotShot/Screenshots",
                          "/Users/me/Library/Containers/com.shotshot.app/Data/Library/Application Support/ShotShot/Screenshots"]
    private let defaultPath = "/Users/me/Pictures/ShotShot"

    private func resolve(_ stored: String, hasBookmark: Bool = false, writable: Bool = true) -> String {
        AppSettings.usableSavePath(stored: stored, hasBookmark: hasBookmark, legacyDefaults: legacy,
                                   defaultPath: defaultPath, isWritable: { _ in writable })
    }

    @Test func oldDefaultsMoveToPictures() {
        #expect(resolve(legacy[0]) == defaultPath)
        #expect(resolve(legacy[1]) == defaultPath)
        #expect(resolve(legacy[0] + "/") == defaultPath)
    }

    @Test func aChosenFolderWithABookmarkIsKept() {
        #expect(resolve("/Users/me/Downloads/shots", hasBookmark: true, writable: false) == "/Users/me/Downloads/shots")
    }

    @Test func aWritableFolderIsKept() {
        #expect(resolve("/Users/me/Pictures/Other") == "/Users/me/Pictures/Other")
    }

    @Test func anUnwritableFolderWithoutABookmarkFallsBack() {
        // e.g. a folder stored before the app was sandboxed.
        #expect(resolve("/Users/me/Desktop/shots", writable: false) == defaultPath)
    }

    @Test func defaultIsInTheRealPicturesFolder() {
        #expect(AppSettings.defaultSavePath.hasSuffix("/Pictures/ShotShot"))
        #expect(!AppSettings.defaultSavePath.contains("/Library/Containers/"))
    }

    @Test func canWriteCreatesTheFolder() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("shotshot-write-\(UUID().uuidString)/nested").path
        defer { try? FileManager.default.removeItem(atPath: (folder as NSString).deletingLastPathComponent) }
        #expect(AppSettings.canWrite(to: folder))
        #expect(FileManager.default.fileExists(atPath: folder))
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder).isEmpty)
        #expect(!AppSettings.canWrite(to: "/System/shotshot-not-writable"))
    }
}
