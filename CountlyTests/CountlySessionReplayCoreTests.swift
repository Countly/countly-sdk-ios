//
//  CountlySessionReplayCoreTests.swift
//  CountlyTests
//
//  This code is provided under the MIT License.
//
//  Please visit www.count.ly for more information.
//

import XCTest
@testable import Countly

/// What the SDK tells a Session Replay library that the app turned on, without the library itself.
private final class RecordingHooks: NSObject, CountlySessionReplayHooks {
    private(set) var changes: [String] = []

    func sdkDidStart() {}
    func ensureCapture() {}
    func consentChanged(_ given: Bool) {}

    func deviceIDMerged(_ oldDeviceID: String, into newDeviceID: String) {
        changes.append("\(oldDeviceID) merged into \(newDeviceID)")
    }

    func deviceIDChangedWithoutMerge(_ withoutMerge: Bool) {
        changes.append(withoutMerge ? "another user" : "same user")
    }

    func eventRecorded(_ key: String, segmentation: [AnyHashable: Any]?) {}
    func errorRecorded(_ isFatal: Bool) {}
    func resetInstance(_ clearStorage: Bool) {}
}

/// The part of Session Replay in the SDK itself: what it tells the library.
final class CountlySessionReplayCoreTests: CountlyBaseTestCase {

    override func tearDownWithError() throws {
        Countly.sharedInstance().halt(true)
        CountlySessionReplayHooksRegister(nil)
        try super.tearDownWithError()
    }

    /// Starts the SDK of an app that turned the library on.
    private func startWithHooks(_ configure: (CountlyConfig) -> Void = { _ in }) -> RecordingHooks {
        let hooks = RecordingHooks()
        CountlySessionReplayHooksRegister(hooks)
        let config = TestUtils.createBaseConfig()
        configure(config)
        Countly.sharedInstance().start(with: config)
        return hooks
    }

    /**
     * <pre>
     * The library hears of every change of the device ID and whether another user goes on, also at both ends of the
     * offline mode.
     *
     * 1- Start the SDK, and verify the start is no change
     * 2- Change the device ID with merge, and verify the merge comes first and the user stays
     * 3- Change it without merge, start the offline mode and end it, and verify each brings another user
     * </pre>
     */
    func test_deviceIDChange_saysWhetherAnotherUserGoesOn() {
        let hooks = startWithHooks()
        XCTAssertEqual([], hooks.changes)

        Countly.sharedInstance().changeDeviceID(withMerge: "same_user")
        XCTAssertEqual(["deviceId merged into same_user", "same user"], hooks.changes)

        Countly.sharedInstance().changeDeviceIDWithoutMerge("next_user")
        XCTAssertEqual(["another user"], Array(hooks.changes.dropFirst(2)))

        Countly.sharedInstance().enableTemporaryDeviceIDMode()
        XCTAssertEqual(["another user", "another user"], Array(hooks.changes.dropFirst(2)))

        Countly.sharedInstance().changeDeviceIDWithoutMerge("user_after_offline")
        XCTAssertEqual(["another user", "another user", "another user"], Array(hooks.changes.dropFirst(2)))
    }
}
