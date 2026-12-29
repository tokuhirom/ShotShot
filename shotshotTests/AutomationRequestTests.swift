#if DEBUG
import CoreGraphics
import Foundation
import Testing
@testable import ShotShot

struct AutomationRequestTests {
    private func parse(_ string: String) throws -> AutomationRequest? {
        try AutomationRequest.parse(try #require(URL(string: string)))
    }

    @Test func plainURLsAreNotAutomation() throws {
        #expect(try parse("shotshot-debug://capture") == nil)
        #expect(try parse("shotshot-debug://record") == nil)
        #expect(try parse("shotshot-debug://settings") == nil)
        #expect(try parse("shotshot-debug://capture?foo=1") == nil)
    }

    @Test func regionCapture() throws {
        let request = try #require(try parse("shotshot-debug://capture?rect=10,20.5,300,200&out=/tmp/e2e/a.png"))
        #expect(request.action == .captureRegion(rect: CGRect(x: 10, y: 20.5, width: 300, height: 200)))
        #expect(request.output.path == "/tmp/e2e/a.png")
        #expect(request.displayID == nil)
        #expect(request.imageFormat == .png)
        #expect(request.resultURL.path == "/tmp/e2e/a.png.result.json")
    }

    @Test func imageFormatComesFromTheExtension() throws {
        #expect(try parse("shotshot-debug://capture?rect=0,0,1,1&out=/tmp/a.jpg")?.imageFormat == .jpeg)
        #expect(try parse("shotshot-debug://capture?rect=0,0,1,1&out=/tmp/a.HEIC")?.imageFormat == .heic)
        #expect(throws: AutomationError.self) {
            try parse("shotshot-debug://capture?rect=0,0,1,1&out=/tmp/a.gif")
        }
    }

    @Test func displayParameter() throws {
        let request = try parse("shotshot-debug://capture?rect=0,0,10,10&display=69733378&out=/tmp/a.png")
        #expect(request?.displayID == 69_733_378)
        #expect(throws: AutomationError.self) {
            try parse("shotshot-debug://capture?rect=0,0,10,10&display=main&out=/tmp/a.png")
        }
    }

    @Test func windowCapture() throws {
        let request = try parse("shotshot-debug://capture?window=1234&out=/tmp/w.png")
        #expect(request?.action == .captureWindow(windowID: 1234, includeShadow: nil))
        #expect(try parse("shotshot-debug://capture?window=1234&shadow=0&out=/tmp/w.png")?.action
            == .captureWindow(windowID: 1234, includeShadow: false))
        #expect(try parse("shotshot-debug://capture?window=1234&shadow=1&out=/tmp/w.png")?.action
            == .captureWindow(windowID: 1234, includeShadow: true))
        #expect(throws: AutomationError.self) {
            try parse("shotshot-debug://capture?window=1234&shadow=maybe&out=/tmp/w.png")
        }
        #expect(throws: AutomationError.self) {
            try parse("shotshot-debug://capture?window=-1&out=/tmp/w.png")
        }
    }

    @Test func recording() throws {
        let request = try parse("shotshot-debug://record?rect=0,0,320,240&duration=2.5&out=/tmp/r.mp4&gif=/tmp/r.gif")
        #expect(request?.action == .record(
            rect: CGRect(x: 0, y: 0, width: 320, height: 240),
            duration: 2.5,
            gifOutput: URL(fileURLWithPath: "/tmp/r.gif")
        ))
        let defaults = try parse("shotshot-debug://record?rect=0,0,320,240&out=/tmp/r.mp4")
        #expect(defaults?.action == .record(
            rect: CGRect(x: 0, y: 0, width: 320, height: 240),
            duration: AutomationRequest.defaultRecordDuration,
            gifOutput: nil
        ))
    }

    @Test func recordingRequiresMP4AndAbsoluteGIF() {
        #expect(throws: AutomationError.self) {
            try parse("shotshot-debug://record?rect=0,0,320,240&out=/tmp/r.mov")
        }
        #expect(throws: AutomationError.self) {
            try parse("shotshot-debug://record?rect=0,0,320,240&out=/tmp/r.mp4&gif=r.gif")
        }
    }

    @Test func durationMustBePositiveAndBounded() {
        for duration in ["0", "-1", "abc", "121"] {
            #expect(throws: AutomationError.self) {
                try parse("shotshot-debug://record?rect=0,0,320,240&duration=\(duration)&out=/tmp/r.mp4")
            }
        }
    }

    @Test func scrollCaptureDefaultsToTracking() throws {
        let url = "shotshot-debug://scroll-capture?rect=400,100,400,500&duration=8&out=/tmp/s.png"
        let rect = CGRect(x: 400, y: 100, width: 400, height: 500)
        #expect(try parse(url)?.action == .scrollTracking(rect: rect, duration: 8))
        #expect(try parse(url + "&mode=tracking")?.action == .scrollTracking(rect: rect, duration: 8))
        #expect(throws: AutomationError.self) { try parse(url + "&mode=other") }
        #expect(throws: AutomationError.self) { try parse(url + "&mode=") }
    }

    @Test func scrollTrackingDuration() throws {
        let rect = CGRect(x: 400, y: 100, width: 400, height: 500)
        let defaults = try parse("shotshot-debug://scroll-capture?mode=tracking&rect=400,100,400,500&out=/tmp/s.png")
        #expect(defaults?.action == .scrollTracking(rect: rect, duration: AutomationRequest.defaultScrollDuration))
        #expect(throws: AutomationError.self) {
            try parse("shotshot-debug://scroll-capture?mode=tracking&rect=400,100,400,500&duration=0&out=/tmp/s.png")
        }
    }

    @Test func outMustBeAbsolute() {
        #expect(throws: AutomationError.self) {
            try parse("shotshot-debug://capture?rect=0,0,10,10")
        }
        #expect(throws: AutomationError.self) {
            try parse("shotshot-debug://capture?rect=0,0,10,10&out=relative.png")
        }
    }

    @Test func percentEncodedPathsAreDecoded() throws {
        let request = try parse("shotshot-debug://capture?rect=0,0,10,10&out=/tmp/with%20space/a.png")
        #expect(request?.output.path == "/tmp/with space/a.png")
    }

    @Test func unsupportedActionsAreRejected() {
        #expect(throws: AutomationError.unsupportedAction("settings")) {
            try parse("shotshot-debug://settings?out=/tmp/a.png")
        }
    }

    @Test func rectParsing() throws {
        #expect(try AutomationRequest.parseRect(" 1, 2 ,3,4") == CGRect(x: 1, y: 2, width: 3, height: 4))
        for bad in ["", "1,2,3", "1,2,3,4,5", "1,2,0,4", "1,2,3,-4", "a,b,c,d", "1,2,inf,4"] {
            #expect(throws: AutomationError.self) {
                try AutomationRequest.parseRect(bad)
            }
        }
        #expect(throws: AutomationError.self) {
            try AutomationRequest.parseRect(nil)
        }
    }

    @Test func resultJSONOmitsMissingFieldsAndRoundTrips() throws {
        let result = AutomationResult(
            ok: true,
            output: "/tmp/a.png",
            pixelWidth: 1600,
            pixelHeight: 1000,
            scale: 2,
            scrollFrames: 5
        )
        let data = try result.encoded()
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["ok"] as? Bool == true)
        #expect(object["pixelWidth"] as? Int == 1600)
        #expect(object["scrollFrames"] as? Int == 5)
        #expect(object["error"] == nil)
        #expect(object["gifOutput"] == nil)
        #expect(try JSONDecoder().decode(AutomationResult.self, from: data) == result)
    }

    @Test func failureResult() throws {
        let result = AutomationResult.failure("boom", output: URL(fileURLWithPath: "/tmp/a.png"))
        let object = try #require(try JSONSerialization.jsonObject(with: try result.encoded()) as? [String: Any])
        #expect(object["ok"] as? Bool == false)
        #expect(object["error"] as? String == "boom")
        #expect(object["output"] as? String == "/tmp/a.png")
    }
}
#endif
