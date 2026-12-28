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
/// The chunks of a recording as a server gets them.
final class CountlySessionReplayUploadTests: CountlySessionReplayTestCase {

    /// A chunk is a request like any other of the SDK: nothing in its URL, the parameters of every request for the user
    /// who was recorded, the fields of the chunk, the checksum when there is a salt, and the chunk as a file.
    func test_aChunk_isSentAsARequestOfTheSDK() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        let parameters = ["app_key", "device_id", "t", "timestamp", "hour", "dow", "tz", "sdk_version", "sdk_name", "av",
                          "rr"]
        let fields = ["rid", "stream", "seq", "final", "ct0", "ct1", "meta"]
        let chunk = Data([31, 139, 8, 0, 13, 10, 45, 45])
        let meta: [String: Any] = ["kind": "triggered", "trigger": ["key": "a & b = 100 % \u{FC}"]]
        for salt in ["salt & 100%", nil] {
            let forms = SentForms()
            startWithStubbedServer(consents: [CLYConsent.sessionReplay], salt: salt) { request in
                guard self.isChunkUpload(request) else { return }
                forms.keep(request)
            }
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
