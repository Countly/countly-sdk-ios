//
//  CountlySessionReplayRecordingTests.swift
//  CountlyTests
//
//  This code is provided under the MIT License.
//
//  Please visit www.count.ly for more information.
//

import XCTest
@testable import Countly

#if os(iOS)
/// Recording with the SDK running: the consent it needs, the stream on requests, studies, triggers and the chunks
/// waiting to be sent.
final class CountlySessionReplayRecordingTests: CountlySessionReplayTestCase {

    func test_consent_isNotImpliedWhenNoConsentIsRequired() {
        let config = TestUtils.createBaseConfig()
        config.requiresConsent = false
        Countly.sharedInstance().start(with: config)

        XCTAssertTrue(CountlyConsentManager.sharedInstance().consentForEvents)
        XCTAssertFalse(CountlyConsentManager.sharedInstance().consentForSessionReplay)
        XCTAssertFalse(TestUtils.getCurrentRQ()?.contains { $0.contains("consent=") } ?? true)

        Countly.sharedInstance().giveConsent(forFeature: CLYConsent.sessionReplay)

        XCTAssertTrue(CountlyConsentManager.sharedInstance().consentForSessionReplay)
        let consentRequests = (TestUtils.getCurrentRQ() ?? []).filter { $0.contains("consent=") }
        XCTAssertEqual(consentRequests.count, 1)
        let consent = TestUtils.parseQueryString(consentRequests[0])["consent"]
        XCTAssertEqual(consent as? [String: Int], ["session_replay": 1])

        Countly.sharedInstance().cancelConsent(forFeature: CLYConsent.sessionReplay)

        XCTAssertFalse(CountlyConsentManager.sharedInstance().consentForSessionReplay)
        let afterCancel = (TestUtils.getCurrentRQ() ?? []).filter { $0.contains("consent=") }
        XCTAssertEqual(afterCancel.count, 2)
        XCTAssertEqual(TestUtils.parseQueryString(afterCancel[1])["consent"] as? [String: Int], ["session_replay": 0])
    }

    func test_consent_otherConsentsDoNotGiveIt() {
        let config = TestUtils.createBaseConfig()
        config.requiresConsent = true
        config.consents = [CLYConsent.events, CLYConsent.sessions]
        Countly.sharedInstance().start(with: config)

        XCTAssertTrue(CountlyConsentManager.sharedInstance().consentForEvents)
        XCTAssertFalse(CountlyConsentManager.sharedInstance().consentForSessionReplay)

        Countly.sharedInstance().giveConsent(forFeature: CLYConsent.sessionReplay)
        XCTAssertTrue(CountlyConsentManager.sharedInstance().consentForSessionReplay)

        Countly.sharedInstance().cancelConsentForAllFeatures()
        XCTAssertFalse(CountlyConsentManager.sharedInstance().consentForSessionReplay)
    }

    func test_requests_carryTheStreamOnlyWhileTheScreenIsRecorded() {
        let config = TestUtils.createBaseConfig()
        Countly.sharedInstance().start(with: config)

        XCTAssertNil(TestUtils.parseQueryString(CountlyConnectionManager.sharedInstance().queryEssentials())["rsid"])

        CountlyConnectionManager.sharedInstance().recordingStreamID = "s0123456789abcdef01234567"
        let essentials = TestUtils.parseQueryString(CountlyConnectionManager.sharedInstance().queryEssentials())
        XCTAssertEqual(essentials["rsid"] as? String, "s0123456789abcdef01234567")

        CountlyConnectionManager.sharedInstance().recordingStreamID = nil
        XCTAssertNil(TestUtils.parseQueryString(CountlyConnectionManager.sharedInstance().queryEssentials())["rsid"])
    }

    func test_notEnabled_recordsNothingEvenWithConsent() {
        let config = TestUtils.createBaseConfig()
        config.requiresConsent = false
        config.consents = [CLYConsent.sessionReplay]
        Countly.sharedInstance().start(with: config)

        XCTAssertTrue(CountlyConsentManager.sharedInstance().consentForSessionReplay)
        XCTAssertNil(CountlyConnectionManager.sharedInstance().recordingStreamID)
        XCTAssertNil(CountlySessionReplay.sharedInstance().sendRecording(withReason: "test"))
    }

    func test_interface_isThereBeforeStartMarksViewsAndIgnoresTheRest() {
        let view = UIView()
        let sessionReplay: CountlySessionReplay? = CountlySessionReplay.sharedInstance()
        XCTAssertNotNil(sessionReplay)

        sessionReplay?.maskView(view)
        XCTAssertTrue(CountlySessionReplayRecorder.isViewMasked(view), "a mark made before the SDK starts is kept")
        XCTAssertNil(sessionReplay?.sendRecording(withReason: "before start"))

        sessionReplay?.unmaskView(view)
        XCTAssertFalse(CountlySessionReplayRecorder.isViewMasked(view))
    }

    func test_enable_afterTheSDKStartedRecordsAtOnce() {
        let config = TestUtils.createBaseConfig()
        config.requiresConsent = false
        config.consents = [CLYConsent.sessionReplay]
        Countly.sharedInstance().start(with: config)
        XCTAssertNil(CountlyConnectionManager.sharedInstance().recordingStreamID)

        CountlySessionReplay.sharedInstance().enable(with: nil)
        XCTAssertNotNil(CountlyConnectionManager.sharedInstance().recordingStreamID)

        CountlySessionReplay.sharedInstance().enable(with: nil)
        XCTAssertNotNil(CountlyConnectionManager.sharedInstance().recordingStreamID, "a second call changes nothing")
    }

    /// The tap events in the event queue.
    private func actionEvents() -> [CountlyEvent] {
        return (TestUtils.getCurrentEQ() ?? []).filter { $0.key == "[CLY]_action" }
    }

    /// A study answer that runs for another hour, with the given interaction flag.
    private func studyAnswer(collectsInteractions: Any) -> [String: Any] {
        let until = Int64(Date().timeIntervalSince1970 * 1000) + 3_600_000
        return ["id": "study1", "until": until, "ia": collectsInteractions]
    }

    func test_study_anInteractionFlagOfAnotherTypeCollectsNoTapsAndNeverCrashes() {
        startRecording(["rec_st": studyAnswer(collectsInteractions: NSNull())])
        XCTAssertNotNil(CountlyConnectionManager.sharedInstance().recordingStreamID, "the study records")

        let replay = CountlySessionReplayInternal.sharedInstance()
        replay.recordTap(point: CGPoint(x: 10, y: 10), view: UIButton(), timestamp: 1)
        XCTAssertTrue(actionEvents().isEmpty)
    }

    func test_study_collectsTapsWhenItAsksForThem() {
        startRecording(["rec_st": studyAnswer(collectsInteractions: true)])

        let replay = CountlySessionReplayInternal.sharedInstance()
        replay.recordTap(point: CGPoint(x: 10, y: 10), view: UIButton(), timestamp: 1)
        XCTAssertEqual(actionEvents().count, 1)
        XCTAssertEqual(actionEvents().first?.segmentation?["type"] as? String, "click")
    }

    func test_settings_trackingTurnedOffByTheServerStopsRecording() {
        let config = startRecording([:])
        XCTAssertNotNil(CountlyConnectionManager.sharedInstance().recordingStreamID, "the buffer records")

        applyBehaviorSettings(["tracking": false], config: config)
        XCTAssertNil(CountlyConnectionManager.sharedInstance().recordingStreamID)

        applyBehaviorSettings([:], config: config)
        let streamID = CountlyConnectionManager.sharedInstance().recordingStreamID
        XCTAssertNotNil(streamID, "records again once tracking is back")
    }

    func test_settings_numbersOutOfTheirRangeAreDroppedAndTheDefaultsUsed() {
        let config = startRecording([:])
        let outOfRange: [String: Any] = [
            "rec_sr": 1.5, "rec_w": 86400, "rec_a": -1, "rec_md": 1e12, "rec_mb": 10, "rec_pd": 0, "rec_tcf": false
        ]
        applyBehaviorSettings(outOfRange, config: config)

        let kept = CountlyServerConfig.sharedInstance().sessionReplaySettings() as? [String: Any] ?? [:]
        XCTAssertEqual(Set(kept.keys), ["rec_tcf"], "only the value in range is kept")
        let settings = CountlySessionReplayInternal.resolvedSettings(kept, maskAllText: false, now: 1000)
        XCTAssertEqual(settings[kCountlySRSettingWindow] as? Int, 40)
        XCTAssertEqual(settings[kCountlySRSettingAfter] as? Int, 10)

        applyBehaviorSettings(["rec_sr": 0, "rec_w": 600, "rec_a": 0, "rec_pd": 1000], config: config)
        let edges = CountlyServerConfig.sharedInstance().sessionReplaySettings() as? [String: Any] ?? [:]
        XCTAssertEqual(edges.count, 4, "the ends of each range are kept")
    }

    func test_settings_strictMaskingDropsTheChunksKeptWithText() {
        let config = startRecording([:])
        let replay = CountlySessionReplayInternal.sharedInstance()
        replay.seal()
        XCTAssertEqual((replay.value(forKey: "buffer") as? [Any])?.count, 1)

        applyBehaviorSettings(["rec_mask": "strict"], config: config)
        XCTAssertEqual((replay.value(forKey: "buffer") as? [Any])?.count, 0)

        replay.seal()
        XCTAssertEqual((replay.value(forKey: "buffer") as? [Any])?.count, 1, "keeps what it reads from now on")
    }

    /// The waiting chunks an uploader keeps in a directory.
    private func chunkFiles(_ directory: URL) -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "srjob" }
    }

    /// Queues a small chunk of one recording.
    private func addChunk(_ uploader: CountlySessionReplayUploader, sequence: Int) {
        uploader.addChunk(Data([1, 2, 3]), deviceID: "device", recordingID: "r1", stream: "s1", sequence: sequence,
                          isFinal: false, chunkStart: 1, chunkEnd: 2, meta: ["kind": "triggered"])
    }

    /// The waiting chunks of the uploader session replay uses now, read from their files, oldest first.
    private func waitingJobs(_ directory: URL) -> [[String: Any]] {
        return chunkFiles(directory).sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap {
            (try? PropertyListSerialization.propertyList(from: Data(contentsOf: $0), format: nil)) as? [String: Any]
        }
    }

    /// The directory the uploader of session replay keeps its waiting chunks in.
    private func uploaderDirectory() throws -> URL {
        let replay = CountlySessionReplayInternal.sharedInstance()
        let uploader = try XCTUnwrap(replay.value(forKey: "uploader") as? NSObject)
        return try XCTUnwrap(uploader.value(forKey: "directory") as? URL)
    }

    func test_consent_withdrawnDeletesTheChunksWaitingToBeSent() throws {
        startRecording(["networking": false])
        let replay = CountlySessionReplayInternal.sharedInstance()
        let uploader = try XCTUnwrap(replay.value(forKey: "uploader") as? CountlySessionReplayUploader)
        let directory = try uploaderDirectory()
        addChunk(uploader, sequence: 0)
        XCTAssertTrue(TestUtils.waitUntil("the chunk is on disk") { chunkFiles(directory).count == 1 })

        Countly.sharedInstance().cancelConsent(forFeature: CLYConsent.sessionReplay)
        XCTAssertTrue(TestUtils.waitUntil("the chunk is deleted") { chunkFiles(directory).isEmpty })

        addChunk(uploader, sequence: 1)
        let kept = TestUtils.waitUntil("a later chunk is kept") { chunkFiles(directory).count == 1 }
        XCTAssertTrue(kept, "the uploader still takes chunks")
    }

    func test_sendRecording_offTheMainThreadReturnsTheIDItRecordsUnder() throws {
        startRecording(["networking": false])
        var recordingID: String?
        DispatchQueue.global().sync {
            recordingID = CountlySessionReplay.sharedInstance().sendRecording(withReason: "from a queue")
        }

        let returned = try XCTUnwrap(recordingID)
        XCTAssertTrue(TestUtils.waitUntil("the recording is made on the main thread") {
            CountlySessionReplayInternal.sharedInstance().value(forKey: "lastRecordingID") as? String == returned
        })
    }

    func test_triggeredRecording_queuesItsChunksInOrderTheLastOneFinal() throws {
        startRecording(["networking": false, "rec_a": 0])
        let replay = CountlySessionReplayInternal.sharedInstance()
        replay.seal()
        replay.seal()
        let directory = try uploaderDirectory()

        let sent = CountlySessionReplay.sharedInstance().sendRecording(withReason: "checkout failed")
        let recordingID = try XCTUnwrap(sent)
        XCTAssertTrue(TestUtils.waitUntil("the recording is queued") {
            waitingJobs(directory).contains { $0["final"] as? Bool == true }
        })

        let jobs = waitingJobs(directory).filter { $0["rid"] as? String == recordingID }
        XCTAssertGreaterThanOrEqual(jobs.count, 2)
        XCTAssertEqual(jobs.compactMap { $0["seq"] as? Int }.sorted(), Array(0..<jobs.count))
        XCTAssertEqual(jobs.filter { $0["final"] as? Bool == true }.count, 1)
        let metaData = try XCTUnwrap(jobs.first?["meta"] as? Data)
        let meta = try XCTUnwrap(JSONSerialization.jsonObject(with: metaData) as? [String: Any])
        XCTAssertEqual((meta["trigger"] as? [String: Any])?["key"] as? String, "checkout failed")
        XCTAssertEqual(meta["kind"] as? String, "triggered")
    }

    func test_uploader_stoppedWithRemovalDeletesWaitingChunksAndTakesNoMore() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let uploader = CountlySessionReplayUploader(directory: directory)

        addChunk(uploader, sequence: 0)
        XCTAssertTrue(TestUtils.waitUntil("the chunk is on disk") { chunkFiles(directory).count == 1 })

        uploader.stopRemovingChunks(true)
        XCTAssertTrue(TestUtils.waitUntil("the chunk is deleted") { chunkFiles(directory).isEmpty })

        addChunk(uploader, sequence: 1)
        TestUtils.waitUntil("a chunk after the stop is not kept", timeout: 0.5) { !chunkFiles(directory).isEmpty }
        XCTAssertTrue(chunkFiles(directory).isEmpty)
    }

    func test_uploader_stoppedWithoutRemovalKeepsWaitingChunksForTheNextStart() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let uploader = CountlySessionReplayUploader(directory: directory)

        addChunk(uploader, sequence: 0)
        XCTAssertTrue(TestUtils.waitUntil("the chunk is on disk") { chunkFiles(directory).count == 1 })

        uploader.stopRemovingChunks(false)
        addChunk(uploader, sequence: 1)
        TestUtils.waitUntil("a chunk after the stop is not kept", timeout: 0.5) { chunkFiles(directory).count > 1 }
        XCTAssertEqual(chunkFiles(directory).count, 1)
    }
}
#endif
