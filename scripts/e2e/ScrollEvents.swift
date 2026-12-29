// Posts real scroll-wheel events, as a trackpad would, at a point on the screen.
//
// Build: swiftc -O -o build/e2e/scroll-events scripts/e2e/ScrollEvents.swift
// Run:   scroll-events <x> <y> <steps> <points-per-step> <seconds-between-steps>
//        x, y: global screen coordinates (top-left origin) where the events are delivered.
//        points-per-step: negative to scroll back up.
//
// Unlike the fixture scrolling itself, these events go through the window server, so they
// test that nothing (such as an overlay window over the selection) swallows them. Posting
// events needs Accessibility permission for the terminal running the script; without it the
// tool exits with status 2 and prints "not-trusted".

import ApplicationServices
import CoreGraphics
import Foundation

let args = CommandLine.arguments
guard args.count == 6,
      let x = Double(args[1]), let y = Double(args[2]),
      let steps = Int(args[3]), let pointsPerStep = Int32(args[4]),
      let interval = Double(args[5]) else {
    FileHandle.standardError.write(Data("usage: scroll-events <x> <y> <steps> <points-per-step> <seconds>\n".utf8))
    exit(64)
}

guard AXIsProcessTrusted() else {
    print("not-trusted")
    exit(2)
}

let point = CGPoint(x: x, y: y)
CGWarpMouseCursorPosition(point)
usleep(200_000)

// Each step is split into a few events, like a trackpad gesture. Negative values scroll the
// content up (towards the end of the document).
let eventsPerStep: Int32 = 4
for _ in 0..<steps {
    for _ in 0..<eventsPerStep {
        guard let event = CGEvent(
            scrollWheelEvent2Source: nil,
            units: .pixel,
            wheelCount: 1,
            wheel1: -pointsPerStep / eventsPerStep,
            wheel2: 0,
            wheel3: 0
        ) else { continue }
        event.location = point
        event.post(tap: .cghidEventTap)
        usleep(16_000)
    }
    usleep(useconds_t(interval * 1_000_000))
}
print("posted \(steps) steps")
