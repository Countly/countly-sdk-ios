//
//  CountlySessionReplayEventTests.swift
//  CountlyTests
//
//  This code is provided under the MIT License.
//
//  Please visit www.count.ly for more information.
//

import XCTest
@testable import Countly

#if os(iOS)
/// How Session Replay's events sit beside the app's: a tap stays out of the app's event chain, and a view trigger
/// matches the view name the app gave.
final class CountlySessionReplayEventTests: CountlySessionReplayTestCase {

    func test_tap_staysOutOfTheAppsEventChain() throws {
        startRecording(["rec_st": studyAnswer(collectsInteractions: true)])
        Countly.sharedInstance().recordEvent("first")
        let replay = CountlySessionReplayInternal.sharedInstance()
        replay.recordTap(point: CGPoint(x: 10, y: 10), view: UIButton(), timestamp: 1)
        Countly.sharedInstance().recordEvent("second")

        let events = TestUtils.getCurrentEQ() ?? []
        let first = try XCTUnwrap(events.first { $0.key == "first" })
        let second = try XCTUnwrap(events.first { $0.key == "second" })
        XCTAssertEqual(actionEvents().count, 1)
        XCTAssertEqual(second.peid, first.id, "the app's next event follows its own last event, not the tap")
    }
}
#endif
