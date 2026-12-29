//
//  CountlySessionReplayUploadTests.swift
//  CountlyTests
//
//  This code is provided under the MIT License.
//
//  Please visit www.count.ly for more information.
//

import XCTest
@testable import Countly

#if os(iOS)
/// An uploader that keeps how long it was to wait each time before it goes on, and does not wait. A recording that is
/// put off waits 100 times shorter.
private final class ImpatientUploader: CountlySessionReplayUploader {
    private let lock = NSLock()
    private var asked: [TimeInterval] = []

    var waits: [TimeInterval] {
        lock.lock()
        defer { lock.unlock() }
        return asked
    }

    override func retry(after delay: TimeInterval) {
        lock.lock()
        asked.append(delay)
        lock.unlock()
        super.retry(after: 0.01)
    }

    override class func putOffTime(forReply reply: Any?, lastTime: TimeInterval) -> TimeInterval {
        super.putOffTime(forReply: reply, lastTime: lastTime * 100) / 100
    }
}

/// The chunks of a recording as a server gets them, and what it means for them how it answers.
final class CountlySessionReplayUploadTests: CountlySessionReplayTestCase {

    /// What a server answers to a chunk: a status and a text, or nothing.
    private struct Answer {
        var status: Int
        var text: String

        static let taken = Answer(status: 200, text: #"{"result":"Success"}"#)
        static let nothing = Answer(status: 0, text: "")
    }

    /// What every request carries, in the order it does.
    private let parameters = [
        "app_key", "device_id", "t", "timestamp", "hour", "dow", "tz", "sdk_version", "sdk_name", "av", "rr"
    ]
    private var directory = URL(fileURLWithPath: NSTemporaryDirectory())

    override func setUp() {
        super.setUp()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDown() {
        Countly.sharedInstance().halt(true)
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    /// Starts the SDK with a server that answers the chunks as given, one after the other, and then takes every one.
    /// Returns the chunks it gets.
    private func startAnswering(_ answers: [Answer], salt: String? = nil) -> SentForms {
        startServer(salt: salt) { _, count in count <= answers.count ? answers[count - 1] : .taken }
    }

    /// Starts the SDK with a server that asks what to answer to a chunk, with how many it got so far. Returns the
    /// chunks it gets.
    private func startServer(salt: String? = nil, answering: @escaping (SentForm, Int) -> Answer) -> SentForms {
        startWithStubbedServer(consents: [CLYConsent.sessionReplay], salt: salt) { _ in }
        let forms = SentForms()
        MockURLProtocol.requestHandler = { request in
            let form = self.isChunkUpload(request) ? forms.keep(request) : nil
            let answer = form.map { answering($0, forms.all.count) } ?? Answer.taken
            if answer.status == 0 { return (nil, nil, URLError(.notConnectedToInternet)) }
            let url = request.url ?? URL(fileURLWithPath: "/")
            let response = HTTPURLResponse(url: url, statusCode: answer.status, httpVersion: nil, headerFields: nil)
            return (Data(answer.text.utf8), response, nil)
        }
        return forms
    }

    /// The recordings of the chunks a server got, in the order they came in.
    private func recordings(_ forms: SentForms) -> [String] {
        forms.all.compactMap { $0["rid"] }
    }

    /// How long after the one before it each chunk was sent, in seconds.
    private func gaps(_ forms: [SentForm]) -> [Double] {
        let times = forms.compactMap { $0["timestamp"].flatMap { Double($0) } }
        return zip(times.dropFirst(), times).map { ($0 - $1) / 1000 }
    }

    /// While the server takes nothing, whatever it answers, nothing is sent for a while, twice as long each time up to
    /// an hour, and the chunk is kept.
    func test_noAnswer_waitsTwiceAsLongEachTime() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        let forms = startAnswering([
            .nothing, Answer(status: 500, text: Answer.taken.text), Answer(status: 503, text: #"{"retry_after":5}"#),
            Answer(status: 502, text: "<html>"), Answer(status: 200, text: "<html>sign in</html>"),
            Answer(status: 200, text: "[]"), Answer(status: 200, text: "{}"),
            Answer(status: 400, text: Answer.taken.text), Answer(status: 413, text: Answer.taken.text)
        ])
        let uploader = ImpatientUploader(directory: directory)
        defer { uploader.stopRemovingChunks(true) }
        forms.hold {
            addChunk(uploader, sequence: 0)
            addChunk(uploader, sequence: 0, recordingID: "r2")
        }

        XCTAssertTrue(TestUtils.waitUntil("both chunks arrive") { forms.all.count == 11 })
        XCTAssertEqual(uploader.waits, [30, 60, 120, 240, 480, 960, 1920, 3600, 3600])
        XCTAssertEqual(recordings(forms), (0..<11).map { $0 % 2 == 0 ? "r1" : "r2" }, "each has its turn")
        XCTAssertTrue(TestUtils.waitUntil("nothing waits") { chunkFiles(directory).isEmpty })
    }

    /// While the server does not answer, the other recordings wait too.
    func test_noAnswer_holdsBackEveryRecording() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        let forms = startAnswering([.nothing])
        let uploader = CountlySessionReplayUploader(directory: nil)
        defer { uploader.stopRemovingChunks(true) }
        addChunk(uploader, sequence: 0)
        addChunk(uploader, sequence: 0, recordingID: "r2")

        XCTAssertTrue(TestUtils.waitUntil("the first chunk is sent") { !forms.all.isEmpty })
        TestUtils.waitUntil("another chunk", timeout: 1) { forms.all.count > 1 }
        XCTAssertEqual(recordings(forms), ["r1"])
    }

    /// A firewall can answer a chunk with a page each time it comes. A recording without an answer lets the others go
    /// first, so that these arrive, and is sent again after them. Two such recordings do not hold up the rest either.
    func test_aRecordingWithoutAnAnswer_letsTheOthersGoFirst() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        let page = Answer(status: 403, text: "<html>")
        for (blocked, order) in [(["r1"], ["r1", "r2", "r2", "r3", "r3"]),
                                 (["r1", "r2"], ["r1", "r2", "r3", "r3"])] {
            let forms = startAnswering(order.map { blocked.contains($0) ? page : .taken })
            let uploader = ImpatientUploader(directory: directory)
            forms.hold {
                for recordingID in ["r1", "r2", "r3"] {
                    addChunk(uploader, sequence: 0, recordingID: recordingID)
                    addChunk(uploader, sequence: 1, recordingID: recordingID)
                }
            }

            // the pages end after that order, so every chunk arrives at last
            XCTAssertTrue(TestUtils.waitUntil("nothing waits") {
                !forms.all.isEmpty && chunkFiles(directory).isEmpty
            })
            XCTAssertEqual(Array(recordings(forms).prefix(order.count)), order)
            uploader.stopRemovingChunks(true)
            Countly.sharedInstance().halt(true)
        }
    }

    /// Once the server answers for another recording, one without an answer waits on its own as if it was put off. It
    /// is not sent again with each chunk that arrives, and waits twice as long the next time.
    func test_aBlockedRecording_waitsLongerWhileAnotherOneArrives() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        let uploader = ImpatientUploader(directory: nil)
        defer { uploader.stopRemovingChunks(true) }
        let forms = startServer { form, count in
            guard form["rid"] == "r1" else { return .taken }
            // meanwhile the other recording goes on, with two more chunks
            self.addChunk(uploader, sequence: count, recordingID: "r2")
            self.addChunk(uploader, sequence: count + 1, recordingID: "r2")
            return Answer(status: 403, text: "<html>")
        }
        addChunk(uploader, sequence: 0)

        let tries = { forms.all.filter { $0["rid"] == "r1" } }
        XCTAssertTrue(TestUtils.waitUntil("the third try") { tries().count == 3 })
        XCTAssertEqual(Array(recordings(forms).prefix(7)), ["r1", "r2", "r2", "r1", "r2", "r2", "r1"])
        let waits = gaps(tries())
        guard waits.count == 2 else { return XCTFail("\(waits)") }
        XCTAssertGreaterThanOrEqual(waits[0], 0.6, "a minute")
        XCTAssertGreaterThanOrEqual(waits[1], 1.2, "twice as long")
    }

    /// An answer that takes a chunk or puts off its recording ends the longer waits, whoever puts it off, and no other
    /// answer does.
    func test_anAnswerThatTakesOrPutsOff_endsTheLongerWaits() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        let expected: [(answer: Answer, nextWait: TimeInterval)] = [
            (.taken, 30), (Answer(status: 409, text: #"{"result":"later","retry_after":600}"#), 30),
            (Answer(status: 429, text: "Too many requests"), 30), (Answer(status: 200, text: "<html>"), 120),
            (Answer(status: 403, text: #"{"result":"no"}"#), 120), (Answer(status: 413, text: "<html>"), 120)
        ]
        for (answer, nextWait) in expected {
            let forms = startAnswering([.nothing, .nothing, answer, .nothing])
            let uploader = ImpatientUploader(directory: nil)
            forms.hold {
                addChunk(uploader, sequence: 0)
                addChunk(uploader, sequence: 0, recordingID: "r2")
            }
            XCTAssertTrue(TestUtils.waitUntil("the other recording arrives") { forms.all.count >= 5 })
            XCTAssertEqual(Array(recordings(forms).prefix(4)), ["r1", "r2", "r1", "r2"], "\(answer.status)")
            XCTAssertEqual(Array(uploader.waits.prefix(3)), [30, 60, nextWait], "\(answer.status)")
            uploader.stopRemovingChunks(true)
            Countly.sharedInstance().halt(true)
        }
    }

    /// A recording that is put off again waits twice as long as the last time, also when the server asks for less. A
    /// chunk of it that arrives ends that.
    func test_aRecordingPutOffAgain_waitsLonger() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        let later = Answer(status: 409, text: #"{"result":"later","retry_after":1}"#)
        let forms = startAnswering([later, later, .taken, later])
        let uploader = CountlySessionReplayUploader(directory: directory)
        defer { uploader.stopRemovingChunks(true) }
        addChunk(uploader, sequence: 0)
        addChunk(uploader, sequence: 1)

        XCTAssertTrue(TestUtils.waitUntil("both chunks arrive", timeout: 15) { forms.all.count == 5 })
        XCTAssertEqual(forms.all.map { $0["seq"] }, ["0", "0", "0", "1", "1"])
        let waits = gaps(forms.all)
        guard waits.count == 4 else { return XCTFail("\(waits)") }
        XCTAssertGreaterThanOrEqual(waits[0], 0.9)
        XCTAssertGreaterThanOrEqual(waits[1], 1.9, "twice as long")
        XCTAssertGreaterThanOrEqual(waits[3], 0.9)
        XCTAssertLessThan(waits[3], 3.5, "it starts again")
    }

    /// The recordings with a chunk on disk.
    private func waiting() -> String {
        let names = chunkFiles(directory).map { $0.lastPathComponent }
        let recordings = ["r1", "r2"].filter { recording in names.contains { $0.contains("-\(recording)-") } }
        return "[\(recordings.joined(separator: ", "))]"
    }

    /// Has the SDK send the chunks of two recordings to a server on this device, which answers the first one as given
    /// and takes the others.
    /// - Returns: What waits when the second recording comes to the server and for how many seconds nothing was sent
    ///   before it, then what still waits and for how many seconds of its own.
    private func afterAnswer(_ answer: Answer) throws -> String {
        let uploader = ImpatientUploader(directory: directory)
        let areQueued = DispatchSemaphore(value: 0)
        var atTheSecond = ""
        let server = try LocalServer { path, body in
            let isChunk = path == "/i/session-replays/chunk"
            if isChunk, body.range(of: Data("\r\n\r\nr1\r\n".utf8)) != nil {
                _ = areQueued.wait(timeout: .now() + 10)
                areQueued.signal()
                if answer.status == 0 { return nil }
                return (answer.status, answer.text)
            }
            if isChunk {
                atTheSecond = "\(self.waiting()) after \(uploader.waits.map { Int($0) })"
            }
            return (Answer.taken.status, Answer.taken.text)
        }
        let config = TestUtils.createBaseConfig()
        config.host = server.address
        Countly.sharedInstance().start(with: config)
        addChunk(uploader, sequence: 0)
        addChunk(uploader, sequence: 0, recordingID: "r2")
        areQueued.signal()

        let isTaken = TestUtils.waitUntil("the second recording is taken") {
            !atTheSecond.isEmpty && !waiting().contains("r2")
        }
        XCTAssertTrue(isTaken, "\(answer)")
        let ownWaits = uploader.value(forKey: "putOffTime") as? [String: TimeInterval] ?? [:]
        let after = "\(waiting()) for \(Int(((ownWaits["r1"] ?? 0) * 100).rounded()))"
        uploader.stopRemovingChunks(true)
        TestUtils.waitUntil("the next one starts without chunks") { chunkFiles(directory).isEmpty }
        Countly.sharedInstance().halt(true)
        server.stop()
        return "\(atTheSecond), then \(after)"
    }

    /// A chunk goes only once the server says it is done with it. With 409 and 429 its recording waits on its own, a
    /// minute when no time comes with it. After anything else nothing is sent for half a minute, and then the other
    /// recording goes first.
    func test_anAnswerOfARealServer_saysWhatWaitsAndForHowLong() throws {
        let ignored = #"{"result":"Success","info":"Recording ignored: the study is paused"}"#
        let other = #"{"result":"App does not exist"}"#
        let page = "<html>Sign in</html>"
        let expected: [String: [Answer]] = [
            "[r2] after [], then [] for 0": [
                .taken, Answer(status: 200, text: ignored), Answer(status: 201, text: Answer.taken.text)
            ],
            "[r1, r2] after [], then [r1] for 120": [
                Answer(status: 409, text: #"{"result":"User not known yet","retry_after":120}"#),
                Answer(status: 429, text: #"{"retry_after":120}"#)
            ],
            "[r1, r2] after [], then [r1] for 60": [
                Answer(status: 409, text: other), Answer(status: 429, text: page)
            ],
            "[r1, r2] after [30], then [r1] for 60": [
                Answer(status: 200, text: page), Answer(status: 200, text: "{}"), Answer(status: 200, text: ""),
                Answer(status: 400, text: other), Answer(status: 400, text: page), Answer(status: 403, text: other),
                Answer(status: 403, text: page), Answer(status: 413, text: other), Answer(status: 413, text: page),
                Answer(status: 500, text: Answer.taken.text), Answer(status: 503, text: #"{"retry_after":5}"#), .nothing
            ]
        ]
        for (whatFollows, answers) in expected {
            for answer in answers {
                XCTAssertEqual(try afterAnswer(answer), whatFollows, "\(answer)")
            }
        }
    }

    /// A chunk is a request like any other of the SDK: nothing in its URL, the parameters of every request for the user
    /// who was recorded, the fields of the chunk, the checksum when there is a salt, and the chunk as a file.
    func test_aChunk_isSentAsARequestOfTheSDK() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        let fields = ["rid", "stream", "seq", "final", "ct0", "ct1", "meta"]
        let chunk = Data([31, 139, 8, 0, 13, 10, 45, 45])
        let meta: [String: Any] = ["kind": "triggered", "trigger": ["key": "a & b = 100 % \u{FC}"]]
        for salt in ["salt & 100%", nil] {
            let forms = startAnswering([], salt: salt)
            CountlyConnectionManager.sharedInstance().recordingStreamID = "stream-now"
            let uploader = CountlySessionReplayUploader(directory: nil)
            for (sequence, isFinal) in [(3, false), (4, true)] {
                uploader.addChunk(chunk, deviceID: "jane & \u{FC}", deviceIDType: 1, recordingID: "r1", stream: "s1",
                                  sequence: sequence, isFinal: isFinal, chunkStart: 1000, chunkEnd: 9000, meta: meta,
                                  owner: nil)
            }
            XCTAssertTrue(TestUtils.waitUntil("the chunks are sent") { forms.all.count == 2 })
            uploader.stopRemovingChunks(true)

            for (form, expected) in zip(forms.all, [["seq": "3", "final": "0"], ["seq": "4", "final": "1"]]) {
                XCTAssertEqual(form.request.httpMethod, "POST")
                XCTAssertEqual(form.request.url?.path, "/i/session-replays/chunk")
                XCTAssertNil(form.request.url?.query)
                let signature = salt == nil ? [] : ["checksum256"]
                XCTAssertEqual(form.names, parameters + fields + signature + ["chunk"])

                let common = ["app_key": TestUtils.commonAppKey, "device_id": "jane & \u{FC}", "t": "1", "rid": "r1",
                              "stream": "s1", "ct0": "1000", "ct1": "9000"]
                for (name, value) in common.merging(expected, uniquingKeysWith: { first, _ in first }) {
                    XCTAssertEqual(form[name], value, name)
                }
                let sentMeta = try JSONSerialization.jsonObject(with: Data((form["meta"] ?? "").utf8))
                XCTAssertEqual(sentMeta as? NSDictionary, meta as NSDictionary)
                XCTAssertEqual(form["checksum256"], salt.map { form.checksum(salt: $0) })
                XCTAssertEqual(form.fields.last?.value, chunk)
                XCTAssertEqual(form.fields.last?.head,
                               "Content-Disposition: form-data; name=\"chunk\"; filename=\"chunk.gz\"\r\n"
                                + "Content-Type: application/gzip")
            }
            Countly.sharedInstance().halt(true)
        }
    }
}
#endif
