//
//  CountlySessionReplayUserTests.swift
//  CountlyTests
//
//  This code is provided under the MIT License.
//
//  Please visit www.count.ly for more information.
//

import XCTest
@testable import Countly

#if os(iOS)
/// What becomes of an open recording when the device ID changes or the consent is removed, and as whose it is sent.
final class CountlySessionReplayUserTests: CountlySessionReplayTestCase {

    private var replay: CountlySessionReplayInternal { CountlySessionReplayInternal.sharedInstance() }

    /// How many entries a list of session replay holds.
    private func count(_ list: String) -> Int? {
        (replay.value(forKey: list) as? [Any])?.count
    }

    /// Starts to record and makes a recording that goes on for a minute. Networking is off, so its chunks wait on disk.
    private func startWithAnOpenRecording(requiresConsent: Bool = false) throws -> String {
        startRecording(["networking": false, "rec_a": 60], requiresConsent: requiresConsent)
        replay.seal()
        let recording = try XCTUnwrap(CountlySessionReplay.sharedInstance().sendRecording(withReason: "test"))
        XCTAssertEqual(count("triggeredRecordings"), 1)
        return recording
    }

    /// Waits until a recording is closed and returns its chunks.
    private func chunksOfClosed(_ recording: String) throws -> [[String: Any]] {
        let directory = try uploaderDirectory()
        let isClosed = TestUtils.waitUntil("the last chunk is kept") {
            waitingJobs(directory).contains { $0["rid"] as? String == recording && $0["final"] as? Bool == true }
        }
        XCTAssertTrue(isClosed)
        return waitingJobs(directory).filter { $0["rid"] as? String == recording }
    }

    func test_anotherUser_endsTheOpenRecordingOfTheUserBefore() throws {
        let recording = try startWithAnOpenRecording()
        let stream = try XCTUnwrap(CountlyConnectionManager.sharedInstance().recordingStreamID)

        Countly.sharedInstance().changeDeviceIDWithoutMerge("next_user")
        XCTAssertEqual(count("triggeredRecordings"), 0, "the recording is closed")
        XCTAssertEqual(count("buffer"), 0, "nothing is kept of the user before")
        let nextStream = try XCTUnwrap(CountlyConnectionManager.sharedInstance().recordingStreamID)
        XCTAssertNotEqual(nextStream, stream, "the next user is recorded, in a stream of their own")

        let chunks = try chunksOfClosed(recording)
        XCTAssertGreaterThanOrEqual(chunks.count, 2)
        XCTAssertEqual(Set(chunks.compactMap { $0["device_id"] as? String }), [TestUtils.commonDeviceId])
        XCTAssertEqual(Set(chunks.compactMap { $0["stream"] as? String }), [stream])
        XCTAssertEqual(waitingJobs(try uploaderDirectory()).count, chunks.count, "nothing else is sent")
    }

    func test_anotherUser_isRecordedAfterTheirOwnConsentWhenItIsRequired() throws {
        let recording = try startWithAnOpenRecording(requiresConsent: true)

        Countly.sharedInstance().changeDeviceIDWithoutMerge("next_user")
        XCTAssertNil(CountlyConnectionManager.sharedInstance().recordingStreamID, "the consent was of the user before")
        let chunks = try chunksOfClosed(recording)
        XCTAssertEqual(Set(chunks.compactMap { $0["device_id"] as? String }), [TestUtils.commonDeviceId])

        Countly.sharedInstance().giveConsent(forFeature: CLYConsent.sessionReplay)
        XCTAssertNotNil(CountlyConnectionManager.sharedInstance().recordingStreamID)
    }

    func test_removedConsent_endsTheOpenRecordingAndStillSendsIt() throws {
        let recording = try startWithAnOpenRecording(requiresConsent: true)

        Countly.sharedInstance().cancelConsent(forFeature: CLYConsent.sessionReplay)
        XCTAssertEqual(count("triggeredRecordings"), 0, "the recording is closed")
        XCTAssertEqual(count("buffer"), 0, "nothing else is kept")
        XCTAssertNil(CountlyConnectionManager.sharedInstance().recordingStreamID, "nothing more is recorded")
        XCTAssertNil(CountlySessionReplay.sharedInstance().sendRecording(withReason: "test"))

        let chunks = try chunksOfClosed(recording)
        XCTAssertGreaterThanOrEqual(chunks.count, 2)
        XCTAssertEqual(Set(chunks.compactMap { $0["device_id"] as? String }), [TestUtils.commonDeviceId])
    }

    func test_offlineMode_endsTheOpenRecording_andTheUserAfterItIsRecorded() throws {
        let recording = try startWithAnOpenRecording()

        Countly.sharedInstance().enableTemporaryDeviceIDMode()
        XCTAssertNil(CountlyConnectionManager.sharedInstance().recordingStreamID, "nothing is recorded in it")
        XCTAssertNil(CountlySessionReplay.sharedInstance().sendRecording(withReason: "test"))
        let chunks = try chunksOfClosed(recording)
        XCTAssertEqual(Set(chunks.compactMap { $0["device_id"] as? String }), [TestUtils.commonDeviceId])

        Countly.sharedInstance().changeDeviceIDWithoutMerge("user_after_offline")
        XCTAssertNotNil(CountlyConnectionManager.sharedInstance().recordingStreamID)
    }

    func test_sameUserWithAnotherDeviceID_keepsTheRecordingOpen() throws {
        let recording = try startWithAnOpenRecording()
        let stream = CountlyConnectionManager.sharedInstance().recordingStreamID

        Countly.sharedInstance().changeDeviceID(withMerge: "same_user")
        XCTAssertEqual(count("triggeredRecordings"), 1)
        XCTAssertEqual(CountlyConnectionManager.sharedInstance().recordingStreamID, stream)

        CountlySessionReplay.sharedInstance().stop()
        let chunks = try chunksOfClosed(recording)
        XCTAssertEqual(Set(chunks.compactMap { $0["device_id"] as? String }), ["same_user"])
    }
}
#endif
