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
        config.sdkBehaviorSettings = serverAnswer(["rec": true])
        Countly.sharedInstance().start(with: config)
        CountlySessionReplay.sharedInstance().enable(with: nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        let stream = CountlyConnectionManager.sharedInstance().recordingStreamID
        XCTAssertNotNil(stream, "enabled after the halt, it records")
    }

    func test_halt_theNextStartRecordsInAStreamOfItsOwn() {
        startRecording([:])
        let stream = CountlyConnectionManager.sharedInstance().recordingStreamID
        XCTAssertNotNil(stream)
        Countly.sharedInstance().halt(true)

        startRecording([:])
        XCTAssertNotNil(CountlyConnectionManager.sharedInstance().recordingStreamID)
        XCTAssertNotEqual(CountlyConnectionManager.sharedInstance().recordingStreamID, stream)
    }

    func test_seal_countsTheNextKeyframeForTheNextChunk() throws {
        startRecording([:])
        let replay = CountlySessionReplayInternal.sharedInstance()
        let recorder = try XCTUnwrap(replay.value(forKey: "recorder") as? CountlySessionReplayRecorder)
        let screen = CountlySessionReplayTestScreen.make()
        recorder.windowsOverride = [screen.window]

        // the first seal starts a chunk with a keyframe of the screen, the second one packs it
        replay.seal()
        replay.seal()
        XCTAssertGreaterThan(recorder.captureMs, 0, "the keyframe that starts the next chunk counts for that chunk")
    }

    func test_uploader_aChunkTheServerTakesAfterTheStopIsNotKept() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        let arrived = DispatchSemaphore(value: 0)
        startWithStubbedServer(consents: [CLYConsent.sessionReplay]) { request in
            guard self.isChunkUpload(request) else { return }
            arrived.signal()
            // the answer comes after the uploader stopped
            Thread.sleep(forTimeInterval: 0.5)
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let uploader = CountlySessionReplayUploader(directory: directory)

        addChunk(uploader, sequence: 0)
        XCTAssertEqual(arrived.wait(timeout: .now() + 5), .success, "the chunk is being sent")
        uploader.stopRemovingChunks(false)
        XCTAssertTrue(TestUtils.waitUntil("the chunk the server took is deleted") { chunkFiles(directory).isEmpty })
    }

    /// The query string of the first chunk an uploader sends for a device whose ID needs escaping.
    private func sentQuery(salt: String?) throws -> String {
        var query: String?
        let arrived = DispatchSemaphore(value: 0)
        startWithStubbedServer(consents: [CLYConsent.sessionReplay], salt: salt) { request in
            guard self.isChunkUpload(request), query == nil else { return }
            query = request.url?.absoluteString.components(separatedBy: "?").last
            arrived.signal()
        }
        let uploader = CountlySessionReplayUploader(directory: nil)
        defer { uploader.stopRemovingChunks(true) }
        addChunk(uploader, sequence: 0, deviceID: "o'neil & sön")
        XCTAssertEqual(arrived.wait(timeout: .now() + 5), .success, "the chunk is sent")
        return try XCTUnwrap(query)
    }

    func test_uploader_signsAChunkWithTheSalt() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        let parts = try sentQuery(salt: "secret").components(separatedBy: "&checksum256=")
        XCTAssertEqual(parts.count, 2, "one checksum, after every other field")
        XCTAssertEqual(parts.last, ((parts[0] + "secret") as NSString).cly_SHA256())
    }

    func test_uploader_withoutASaltAddsNoChecksum() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        XCTAssertFalse(try sentQuery(salt: nil).contains("checksum256"))
    }
}
#endif
