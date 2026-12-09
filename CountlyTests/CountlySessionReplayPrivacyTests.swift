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
/// What Session Replay keeps from the server: the chunks of an earlier run while this run has no consent, the text a
/// tapped view holds hidden, and the stream while nothing is recorded.
final class CountlySessionReplayPrivacyTests: CountlySessionReplayTestCase {

    func test_consent_chunksOfAnEarlierRunWaitForTheConsentOfThisRun() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        startRecording([:])
        let replay = CountlySessionReplayInternal.sharedInstance()
        let uploader = try XCTUnwrap(replay.value(forKey: "uploader") as? CountlySessionReplayUploader)
        let directory = try uploaderDirectory()
        addChunk(uploader, sequence: 0)
        XCTAssertTrue(TestUtils.waitUntil("the chunk is on disk") { chunkFiles(directory).count == 1 })
        Countly.sharedInstance().halt(false)

        var uploads = 0
        let lock = NSLock()
        let sent = { () -> Int in
            lock.lock()
            defer { lock.unlock() }
            return uploads
        }
        CountlySessionReplay.sharedInstance().enable(with: nil)
        startWithStubbedServer(consents: []) { request in
            guard self.isChunkUpload(request) else { return }
            lock.lock()
            uploads += 1
            lock.unlock()
        }
        TestUtils.waitUntil("a chunk upload", timeout: 2) { sent() > 0 }
        XCTAssertEqual(sent(), 0, "without the consent of this run the chunk waits")
        XCTAssertEqual(chunkFiles(directory).count, 1)

        Countly.sharedInstance().giveConsent(forFeature: CLYConsent.sessionReplay)
        let sentWithConsent = TestUtils.waitUntil("the chunk is sent once the consent is given") {
            sent() == 1 && chunkFiles(directory).isEmpty
        }
        XCTAssertTrue(sentWithConsent)
    }
}
#endif
