//
//  CountlySessionReplayUploaderQueueTests.swift
//  CountlyTests
//
//  This code is provided under the MIT License.
//
//  Please visit www.count.ly for more information.
//

import XCTest
@testable import Countly

#if os(iOS)
/// Whose chunks the uploader sends, when and in what order: a device ID merged into another one, the offline mode, a
/// recording the server puts off, and a chunk that waited for too long.
final class CountlySessionReplayUploaderQueueTests: CountlySessionReplayTestCase {
    private var directory = URL(fileURLWithPath: NSTemporaryDirectory())

    override func setUp() {
        super.setUp()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    /// The value of a field in the query string of a request.
    private func value(_ field: String, of request: URLRequest) -> String {
        let components = request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }
        return components?.queryItems?.first { $0.name == field }?.value ?? ""
    }

    /// Starts the SDK with chunks answered by the given status and JSON, and every other request with a success.
    private func startAnsweringChunks(_ answer: @escaping (URLRequest) -> (Int, String)) {
        startWithStubbedServer(consents: [CLYConsent.sessionReplay]) { _ in }
        MockURLProtocol.requestHandler = { request in
            let (status, reply) = self.isChunkUpload(request) ? answer(request) : (200, "{\"result\":\"Success\"}")
            let url = request.url ?? URL(fileURLWithPath: "/")
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)
            return (Data(reply.utf8), response, nil)
        }
    }

    func test_merge_movesTheWaitingChunksToTheNewDeviceID() throws {
        // networking is off, so the chunks wait
        startRecording(["networking": false])
        let uploader = CountlySessionReplayUploader(directory: directory)
        defer { uploader.stopRemovingChunks(true) }

        addChunk(uploader, sequence: 0, deviceID: "first", deviceIDType: 1)
        addChunk(uploader, sequence: 1, deviceID: "other", deviceIDType: 2)
        uploader.mergeDeviceID("first", into: "second", type: 1)
        uploader.mergeDeviceID("second", into: "third", type: 0)
        // recorded before the merge, packed after it
        addChunk(uploader, sequence: 2, deviceID: "first", deviceIDType: 1)

        XCTAssertTrue(TestUtils.waitUntil("the chunks are on disk") { chunkFiles(directory).count == 3 })
        let jobs = waitingJobs(directory).sorted { ($0["seq"] as? Int ?? 0) < ($1["seq"] as? Int ?? 0) }
        XCTAssertEqual(jobs.map { $0["device_id"] as? String }, ["third", "other", "third"])
        XCTAssertEqual(jobs.map { $0["device_id_type"] as? Int }, [0, 2, 0])
        XCTAssertEqual(jobs.map { $0["chunk"] as? Data }, Array(repeating: Data([1, 2, 3]), count: 3))
    }

    func test_merge_ofTheSDKReachesTheWaitingChunks() throws {
        startRecording(["networking": false])
        let replay = CountlySessionReplayInternal.sharedInstance()
        let uploader = try XCTUnwrap(replay.value(forKey: "uploader") as? CountlySessionReplayUploader)
        let waiting = try uploaderDirectory()
        let oldID = try XCTUnwrap(Countly.sharedInstance().deviceID())
        addChunk(uploader, sequence: 0, deviceID: oldID, deviceIDType: 1)

        Countly.sharedInstance().changeDeviceID(withMerge: "merged-id")
        XCTAssertTrue(TestUtils.waitUntil("the chunk goes under the new device ID, which the app gave") {
            waitingJobs(waiting).contains {
                $0["rid"] as? String == "r1" && $0["device_id"] as? String == "merged-id" &&
                    $0["device_id_type"] as? Int == 0
            }
        })
    }

    /// What the SDK records is kept with the device ID of its user and the type of that, also when a user the app names
    /// goes on before it is sent.
    func test_theDeviceIDAndItsType_areThoseOfTheUserWhoWasRecorded() throws {
        // the app gives no device ID, so the SDK makes one
        let config = createBaseConfig()
        config.sdkBehaviorSettings = serverAnswer(["networking": false, "rec": true])
        CountlySessionReplay.sharedInstance().enable()
        Countly.sharedInstance().start(with: config)
        XCTAssertEqual(Countly.sharedInstance().deviceIDType(), TestPlatform.defaultDeviceIDType)
        let recordedID = try XCTUnwrap(Countly.sharedInstance().deviceID())
        let directory = try uploaderDirectory()
        XCTAssertNotNil(CountlySessionReplay.sharedInstance().sendRecording(withReason: "test"))

        Countly.sharedInstance().changeDeviceIDWithoutMerge("next_user")
        XCTAssertTrue(TestUtils.waitUntil("the recording is kept") { !waitingJobs(directory).isEmpty })
        for job in waitingJobs(directory) {
            XCTAssertEqual(job["device_id"] as? String, recordedID)
            XCTAssertEqual((job["device_id_type"] as? Int).map { "\($0)" }, TestPlatform.defaultDeviceIDTypeValue)
        }
    }

    func test_offlineMode_holdsBackWhatIsRecorded() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        var sent: [String] = []
        startAnsweringChunks { request in
            sent.append(self.value("device_id", of: request))
            return (200, "{}")
        }
        Countly.sharedInstance().enableTemporaryDeviceIDMode()
        let uploader = CountlySessionReplayUploader(directory: directory)
        defer { uploader.stopRemovingChunks(true) }

        addChunk(uploader, sequence: 0)
        TestUtils.waitUntil("a chunk upload", timeout: 1) { !sent.isEmpty }
        XCTAssertEqual(sent, [])
        XCTAssertEqual(chunkFiles(directory).count, 1, "it waits")

        Countly.sharedInstance().changeDeviceIDWithoutMerge("user_after_offline")
        XCTAssertTrue(TestUtils.waitUntil("the chunk is sent when the mode ends", timeout: 15) {
            chunkFiles(directory).isEmpty
        })
        XCTAssertEqual(sent, ["device"], "as the user who was recorded")
    }

    func test_putOffRecording_doesNotHoldTheOthers() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        let lock = NSLock()
        var sent: [String] = []
        startAnsweringChunks { request in
            let recordingID = self.value("rid", of: request)
            lock.lock()
            sent.append(recordingID)
            lock.unlock()
            return recordingID == "r1" ? (409, "{\"retry_after\":3600}") : (200, "{}")
        }
        let uploader = CountlySessionReplayUploader(directory: directory)
        defer { uploader.stopRemovingChunks(true) }

        addChunk(uploader, sequence: 0)
        addChunk(uploader, sequence: 1)
        addChunk(uploader, sequence: 0, recordingID: "r2")
        addChunk(uploader, sequence: 1, recordingID: "r2")

        XCTAssertTrue(TestUtils.waitUntil("the other recording is sent") {
            lock.lock()
            defer { lock.unlock() }
            return sent.filter { $0 == "r2" }.count == 2
        })
        XCTAssertEqual(sent.filter { $0 == "r1" }.count, 1)
        XCTAssertTrue(TestUtils.waitUntil("only the recording put off waits") { chunkFiles(directory).count == 2 })
    }

    func test_putOffRecording_isSentAfterItsWait() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        var tries = 0
        startAnsweringChunks { _ in
            tries += 1
            return tries == 1 ? (409, "{\"retry_after\":1}") : (200, "{}")
        }
        let uploader = CountlySessionReplayUploader(directory: directory)
        defer { uploader.stopRemovingChunks(true) }

        addChunk(uploader, sequence: 0)
        XCTAssertTrue(TestUtils.waitUntil("the chunk is sent again", timeout: 5) {
            tries == 2 && chunkFiles(directory).isEmpty
        })
    }

    /// A chunk recorded for an app, with this much hidden of every screen.
    private func addChunk(_ uploader: CountlySessionReplayUploader, recordingID: String, appKey: String, hides: Int) {
        uploader.addChunk(Data([1]), deviceID: "device", deviceIDType: 0, recordingID: recordingID, stream: "s1",
                          sequence: 0, isFinal: false, chunkStart: 1, chunkEnd: 2, meta: ["kind": "triggered"],
                          owner: ["app_key": appKey, "privacy": ["hides": hides]])
    }

    func test_whatHidesLess_isDropped_andAChunkOfAnotherAppWaits() throws {
        startRecording(["networking": false])
        let uploader = CountlySessionReplayUploader(directory: directory)
        defer { uploader.stopRemovingChunks(true) }
        let appKey = try XCTUnwrap(CountlyConnectionManager.sharedInstance().appKey)
        addChunk(uploader, recordingID: "open", appKey: appKey, hides: 0)
        addChunk(uploader, recordingID: "strict", appKey: appKey, hides: 3)
        addChunk(uploader, recordingID: "other", appKey: "another-app", hides: 0)
        XCTAssertTrue(TestUtils.waitUntil("the chunks are on disk") { chunkFiles(directory).count == 3 })
        uploader.keepChunksHidingEnough { privacy in (privacy["hides"] as? Int ?? 0) >= 1 }
        XCTAssertTrue(TestUtils.waitUntil("what hides less is gone") { chunkFiles(directory).count == 2 })
        XCTAssertEqual(Set(waitingJobs(directory).compactMap { $0["rid"] as? String }), ["strict", "other"])
    }

    func test_oldChunk_isDropped() throws {
        startRecording(["networking": false])
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let week: Int64 = 7 * 24 * 3_600_000
        for (recordingID, created) in [("old", now - week - 60_000), ("young", now - week + 60_000)] {
            let job: [String: Any] = ["rid": recordingID, "stream": "s1", "seq": 0, "meta": Data("{}".utf8),
                                      "chunk": Data([1, 2, 3]),
                                      "created": created, "device_id": "device", "device_id_type": 0]
            let data = try PropertyListSerialization.data(fromPropertyList: job, format: .binary, options: 0)
            try data.write(to: directory.appendingPathComponent("\(recordingID).srjob"))
        }

        let uploader = CountlySessionReplayUploader(directory: directory)
        defer { uploader.stopRemovingChunks(true) }
        XCTAssertTrue(TestUtils.waitUntil("the old chunk is dropped") { chunkFiles(directory).count == 1 })
        XCTAssertEqual(chunkFiles(directory).first?.lastPathComponent, "young.srjob")
    }
}
#endif
