//
//  CountlySessionReplayPrivacyTests.swift
//  CountlyTests
//
//  This code is provided under the MIT License.
//
//  Please visit www.count.ly for more information.
//

import XCTest
@testable import Countly

#if os(iOS)
/// What Session Replay keeps from the server: a chunk of an earlier run that shows more than this run allows, the title
/// of a screen whose texts are masked, and the stream while nothing is recorded.
final class CountlySessionReplayPrivacyTests: CountlySessionReplayTestCase {

    /// Leaves a chunk that hides nothing on disk, as an earlier run of the app that could not reach the server.
    private func leaveAChunkOfAnEarlierRun() throws -> URL {
        startRecording([:])
        let replay = CountlySessionReplayInternal.sharedInstance()
        let uploader = try XCTUnwrap(replay.value(forKey: "uploader") as? CountlySessionReplayUploader)
        let directory = try uploaderDirectory()
        uploader.addChunk(Data([1]), deviceID: "device", deviceIDType: 2, recordingID: "r1", stream: "s1", sequence: 0,
                          isFinal: true, chunkStart: 1, chunkEnd: 2, meta: ["kind": "triggered"],
                          owner: ["app_key": TestUtils.commonAppKey, "privacy": ["hides": 0]])
        XCTAssertTrue(TestUtils.waitUntil("the chunk is on disk") { chunkFiles(directory).count == 1 })
        Countly.sharedInstance().halt(false)
        return directory
    }

    func test_chunkOfAnEarlierRun_isSentWithoutTheConsentOfThisRun_butNotAtOnce() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        let directory = try leaveAChunkOfAnEarlierRun()
        let sent = SentForms()
        CountlySessionReplay.sharedInstance().enable(with: nil)
        startWithStubbedServer(consents: []) { request in
            guard self.isChunkUpload(request) else { return }
            sent.keep(request)
        }
        TestUtils.waitUntil("a chunk upload", timeout: 2) { !sent.all.isEmpty }
        XCTAssertEqual(sent.all.count, 0, "the settings of this run can still drop it")

        let isSent = TestUtils.waitUntil("the chunk is sent", timeout: 15) {
            sent.all.count == 1 && chunkFiles(directory).isEmpty
        }
        XCTAssertTrue(isSent, "it was recorded with the consent")
        XCTAssertEqual(sent.all.first?["device_id"], "device")
        XCTAssertEqual(sent.all.first?["t"], "2", "the type of the device ID is kept on disk too")
    }

    func test_waitingChunkThatHidesLess_isDroppedWithoutTheConsentToo() throws {
        let directory = try leaveAChunkOfAnEarlierRun()
        CountlySessionReplay.sharedInstance().enable(with: nil)
        let config = TestUtils.createBaseConfig()
        config.requiresConsent = true
        Countly.sharedInstance().start(with: config)
        XCTAssertFalse(CountlyConsentManager.sharedInstance().consentForSessionReplay)
        // these name no masking level, so what is sensitive is hidden from now on
        applyBehaviorSettings(["rec": true], config: config)
        XCTAssertTrue(TestUtils.waitUntil("the chunk is dropped") { chunkFiles(directory).isEmpty })
    }

    func test_screenName_isNeverATitleWhileEveryTextIsMasked() throws {
        let config = TestUtils.createBaseConfig()
        config.requiresConsent = true
        config.consents = [CLYConsent.sessionReplay, CLYConsent.viewTracking]
        config.enableAutomaticViewTracking = true
        config.sdkBehaviorSettings = serverAnswer(["rec_mask": "inputs"])
        CountlySessionReplay.sharedInstance().enable(with: nil)
        Countly.sharedInstance().start(with: config)
        let replay = CountlySessionReplayInternal.sharedInstance()
        let views = try XCTUnwrap(CountlyViewTrackingInternal.sharedInstance())
        XCTAssertTrue(views.isAutoViewTrackingActive)

        views.currentViewName = "A person's name"
        XCTAssertEqual(replay.recordedViewName(), "A person's name", "titles are kept while texts are")

        applyBehaviorSettings(["rec_mask": "strict", "avt": true], config: config)
        views.currentViewName = "A person's name"
        XCTAssertTrue(views.isAutoViewTrackingActive)
        XCTAssertEqual(replay.recordedViewName(), "", "the title is not recorded, and a test has no screen to name")

        applyBehaviorSettings(["rec_mask": "strict", "avt": false], config: config)
        views.isAutoViewTrackingActive = false
        views.currentViewName = "Chat"
        XCTAssertEqual(replay.recordedViewName(), "Chat", "a name the developer gave stays")
    }

    func test_background_requestsNameNoStreamUntilTheAppIsBack() {
        startRecording([:])
        let stream = CountlyConnectionManager.sharedInstance().recordingStreamID
        XCTAssertNotNil(stream)

        NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        let inBackground = CountlyConnectionManager.sharedInstance().recordingStreamID
        XCTAssertNil(inBackground, "nothing is recorded in the background")

        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        XCTAssertEqual(CountlyConnectionManager.sharedInstance().recordingStreamID, stream, "the stream goes on")
    }
}
#endif
