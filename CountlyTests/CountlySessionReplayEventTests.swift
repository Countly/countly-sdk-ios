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
/// How Session Replay's events sit beside the app's: the start of a recording and its taps stay out of the app's event
/// chain, and triggers match the view name the app gave and the rage clicks of the SDK.
final class CountlySessionReplayEventTests: CountlySessionReplayTestCase {

    private func events(_ key: String) -> [CountlyEvent] {
        (TestUtils.getCurrentEQ() ?? []).filter { $0.key == key }
    }

    private func openRecordings() -> Int {
        let replay = CountlySessionReplayInternal.sharedInstance()
        return (replay.value(forKey: "triggeredRecordings") as? [Any] ?? []).count
    }

    func test_recordingStart_staysOutOfTheAppsEventChain() throws {
        startRecording([:])
        Countly.sharedInstance().recordEvent("first")
        XCTAssertNotNil(CountlySessionReplay.sharedInstance().sendRecording(withReason: "test"))
        Countly.sharedInstance().recordEvent("second")

        XCTAssertEqual(events("[CLY]_recording_start").count, 1)
        let first = try XCTUnwrap(events("first").first)
        let second = try XCTUnwrap(events("second").first)
        XCTAssertEqual(second.peid, first.id, "the app's next event follows its own last event")
    }

    func test_aRecordedTap_staysOutOfTheAppsEventChainAndIsNoTrigger() throws {
        startRecording(["rec_te": ["[CLY]_action"]])
        Countly.sharedInstance().recordEvent("first")
        let recorded = ["type": "click", "source": "session-replay"]
        Countly.sharedInstance().recordReservedEvent("[CLY]_action", segmentation: recorded)
        Countly.sharedInstance().recordEvent("second")
        TestUtils.drainMainQueue()

        XCTAssertEqual(events("[CLY]_action").count, 1)
        XCTAssertEqual(try XCTUnwrap(events("second").first).peid, try XCTUnwrap(events("first").first).id)
        XCTAssertEqual(openRecordings(), 0)

        Countly.sharedInstance().recordReservedEvent("[CLY]_action", segmentation: ["type": "rage_click"])
        TestUtils.drainMainQueue()
        XCTAssertEqual(openRecordings(), 1, "one of the app is a trigger")
    }

    func test_recordingStart_needsTheSessionReplayConsentAlone() {
        startRecording([:], requiresConsent: true)
        XCTAssertNotNil(CountlySessionReplay.sharedInstance().sendRecording(withReason: "test"))
        XCTAssertEqual(events("[CLY]_recording_start").count, 1)
    }

    func test_eventTrigger_canBeARageClickOfTheSDK() {
        startRecording(["rec_te": [["key": "[CLY]_action", "sg": ["type": "rage_click"]]]])

        Countly.sharedInstance().recordReservedEvent("[CLY]_action", segmentation: ["type": "click"])
        TestUtils.drainMainQueue()
        XCTAssertEqual(openRecordings(), 0)

        Countly.sharedInstance().recordReservedEvent("[CLY]_action", segmentation: ["type": "rage_click"])
        TestUtils.drainMainQueue()
        XCTAssertEqual(openRecordings(), 1)
    }

    func test_viewTrigger_matchesTheNameTheAppGaveAlsoPastTheKeyLimit() {
        let name = "Checkout_" + String(repeating: "x", count: 30)
        CountlyConfig().sdkInternalLimits().setMaxKeyLength(20)
        startRecording(["rec_tv": [name]])

        Countly.sharedInstance().views().startView(name)
        let started = TestUtils.waitUntil("a recording is triggered", timeout: 2) { openRecordings() == 1 }
        XCTAssertTrue(started, "the view as the app named it starts a recording")
    }
}
#endif
