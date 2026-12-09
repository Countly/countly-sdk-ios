//
//  CountlySessionReplayLifecycleTests.swift
//  CountlyTests
//
//  This code is provided under the MIT License.
//
//  Please visit www.count.ly for more information.
//

import XCTest
@testable import Countly

#if os(iOS)
/// How Session Replay follows the life of the SDK and of its chunks: a halt from another thread, the reading time of
/// each chunk, and a chunk the server takes after the uploader stopped.
final class CountlySessionReplayLifecycleTests: CountlySessionReplayTestCase {

    func test_halt_offTheMainThreadLeavesAnEnableThatFollowsItOn() {
        startRecording([:])
        let halted = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            Countly.sharedInstance().halt(true)
            halted.signal()
        }
        halted.wait()

        let config = TestUtils.createBaseConfig()
        config.requiresConsent = false
        config.consents = [CLYConsent.sessionReplay]
        Countly.sharedInstance().start(with: config)
        CountlySessionReplay.sharedInstance().enable(with: nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        let stream = CountlyConnectionManager.sharedInstance().recordingStreamID
        XCTAssertNotNil(stream, "enabled after the halt, it records")
    }
}
#endif
