#if DEBUG
import CoreGraphics
import Foundation
import Testing
@testable import ShotShot

struct AutoScrollAutomationRequestTests {
    private func parse(_ string: String) throws -> AutomationRequest? {
        try AutomationRequest.parse(try #require(URL(string: string)))
    }

    @Test func autoScrollMode() throws {
        let request = try #require(try parse("shotshot-debug://scroll-capture?mode=auto&rect=1,2,300,400&out=/tmp/s.png"))
        #expect(request.action == .autoScrollCapture(rect: CGRect(x: 1, y: 2, width: 300, height: 400), duration: nil))
    }

    @Test func autoScrollModeWithASafetyLimit() throws {
        let request = try #require(try parse("shotshot-debug://scroll-capture?mode=auto&rect=1,2,300,400&duration=20&out=/tmp/s.png"))
        #expect(request.action == .autoScrollCapture(rect: CGRect(x: 1, y: 2, width: 300, height: 400), duration: 20))
    }

    @Test func defaultModeIsUnchanged() throws {
        let request = try #require(try parse("shotshot-debug://scroll-capture?rect=1,2,300,400&out=/tmp/s.png"))
        #expect(request.action == .scrollCapture(
            rect: CGRect(x: 1, y: 2, width: 300, height: 400),
            duration: AutomationRequest.defaultScrollDuration
        ))
    }

    @Test func autoScrollModeRejectsABadDuration() {
        #expect(throws: AutomationError.self) {
            try parse("shotshot-debug://scroll-capture?mode=auto&rect=1,2,300,400&duration=0&out=/tmp/s.png")
        }
    }
}
#endif
