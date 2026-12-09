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

    func test_tap_needsTheClicksConsentOnTopOfSessionReplay() {
        startRecording(["rec_st": studyAnswer(collectsInteractions: true)], requiresConsent: true)
        let replay = CountlySessionReplayInternal.sharedInstance()
        replay.recordTap(point: CGPoint(x: 10, y: 10), view: UIButton(), timestamp: 1)

        XCTAssertEqual(actionEvents().count, 0, "a study tap needs the clicks consent too")
        let recordingStart = (TestUtils.getCurrentEQ() ?? []).first { $0.key == "[CLY]_recording_start" }
        XCTAssertNotNil(recordingStart, "the recording itself needs the session replay consent alone")

        Countly.sharedInstance().giveConsent(forFeature: CLYConsent.clicks)
        replay.recordTap(point: CGPoint(x: 10, y: 10), view: UIButton(), timestamp: 2000)
        XCTAssertEqual(actionEvents().count, 1)
    }

    func test_tap_goesWithTheSessionReplayConsentWhenNoConsentIsRequired() {
        startRecording(["rec_st": studyAnswer(collectsInteractions: true)])
        let replay = CountlySessionReplayInternal.sharedInstance()
        replay.recordTap(point: CGPoint(x: 10, y: 10), view: UIButton(), timestamp: 1)

        XCTAssertEqual(actionEvents().count, 1, "clicks is given with the other consents when none is required")
    }

    func test_viewTrigger_matchesTheNameTheAppGaveAlsoPastTheKeyLimit() {
        let name = "Checkout_" + String(repeating: "x", count: 30)
        CountlyConfig().sdkInternalLimits().setMaxKeyLength(20)
        startRecording(["rec_tv": [name]])

        Countly.sharedInstance().views().startView(name)
        let replay = CountlySessionReplayInternal.sharedInstance()
        let started = TestUtils.waitUntil("a recording is triggered", timeout: 2) {
            (replay.value(forKey: "triggeredRecordings") as? [Any] ?? []).count == 1
        }
        XCTAssertTrue(started, "the view as the app named it starts a recording")
    }
}
#endif
