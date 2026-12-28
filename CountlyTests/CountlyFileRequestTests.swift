//
//  CountlyFileRequestTests.swift
//  CountlyTests
//
//  This code is provided under the MIT License.
//
//  Please visit www.count.ly for more information.
//

import XCTest

@testable import Countly

/// A file that is sent with some fields as a request of the SDK, as a server gets it.
final class CountlyFileRequestTests: CountlyBaseTestCase {

    /// What the server answers to a file: a status and a text, or nothing.
    private struct Answer {
        var status = 200
        var text = #"{"result":"Success"}"#
        var error: Error?
    }

    private let endpoint = "/i/files/part"
    /// Bytes of a file, with line breaks and dashes in them as a form has around its fields.
    private let content = Data([31, 139, 0, 13, 10, 45, 45, 1, 13, 10, 13, 10, 255, 0])
    /// What every request carries, in the order it does.
    private let parameters = [
        "app_key", "device_id", "t", "timestamp", "hour", "dow", "tz", "sdk_version", "sdk_name", "av", "rr"
    ]
    /// A value with all that has to be encoded in a query string.
    private let text = "{\"text\":\"a & b = 100 % +1 \u{FC} \u{1F600}\"}"
    private var forms = SentForms()
    private var answer = Answer()

    override func setUpWithError() throws {
        try super.setUpWithError()
        try TestPlatform.skipUnlessHTTPInterceptable()
        forms = SentForms()
        answer = Answer()
    }

    override func tearDownWithError() throws {
        Countly.sharedInstance().halt(true)
        try super.tearDownWithError()
    }

    /// Starts the SDK with a server that takes files only, so what the queue sends stays in the queue.
    private func start(_ configure: (CountlyConfig) -> Void = { _ in }) {
        let forms = self.forms
        MockURLProtocol.requestHandler = { [weak self] request in
            guard let self = self, request.url?.path == self.endpoint, forms.keep(request) != nil else {
                let refused = HTTPURLResponse(url: request.url!, statusCode: 400, httpVersion: nil, headerFields: nil)
                return (Data(#"{"result":"fail"}"#.utf8), refused, nil)
            }
            if let error = self.answer.error { return (nil, nil, error) }
            let status = self.answer.status
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)
            return (Data(self.answer.text.utf8), response, nil)
        }
        let config = createBaseConfig()
        config.appKey = "app & key"
        config.deviceID = "device now"
        config.manualSessionHandling = true
        let session = URLSessionConfiguration.default
        session.protocolClasses = [MockURLProtocol.self]
        config.urlSessionConfiguration = session
        configure(config)
        Countly.sharedInstance().start(with: config)
    }

    /// Sends the file for a device ID that is not the one of now, and waits for the answer. Nil when nothing may be
    /// sent.
    private func send(fields: [URLQueryItem]? = nil) -> (status: Int, answer: Data?)? {
        let answered = XCTestExpectation(description: "the answer to the file")
        var result: (status: Int, answer: Data?)?
        let isSent = CountlyConnectionManager.sharedInstance().sendFile(
            content, field: "part", fileName: "part.gz", contentType: "application/gzip",
            fields: fields ?? [URLQueryItem(name: "second", value: "2"), URLQueryItem(name: "first", value: text)],
            endpoint: endpoint, deviceID: "device & before", deviceIDType: 1
        ) { status, answer in
            result = (status, answer)
            answered.fulfill()
        }
        guard isSent else { return nil }
        wait(for: [answered], timeout: TestUtils.asyncTimeout)
        return result
    }

    /**
     * <pre>
     * Nothing is in the URL. The parameters of every request come first, for the given device ID, then the fields in
     * their order, then the file.
     *
     * 1- Queue two requests, and name a stream that is recorded now
     * 2- Send the file, and verify the address, each field as it was sent, and that the stream is not named
     * </pre>
     */
    func test_aFile_isSentAfterTheParametersOfEveryRequestAndItsFields() throws {
        start()
        Countly.sharedInstance().addDirectRequest(["waits": "1"])
        Countly.sharedInstance().addDirectRequest(["waits": "2"])
        CountlyConnectionManager.sharedInstance().recordingStreamID = "stream-now"
        let others = TestUtils.parseQueryString(CountlyConnectionManager.sharedInstance().queryEssentials())
        XCTAssertEqual("stream-now", others["rsid"] as? String, "control: other requests name the stream")

        let before = Int64(Date().timeIntervalSince1970 * 1000)
        XCTAssertEqual(200, send()?.status)
        let form = try XCTUnwrap(forms.all.last)
        XCTAssertEqual("POST", form.request.httpMethod)
        XCTAssertEqual("https://testing.count.ly/i/files/part", form.request.url?.absoluteString)
        XCTAssertEqual(parameters + ["second", "first", "part"], form.names)

        XCTAssertEqual("app & key", form["app_key"])
        XCTAssertEqual("device & before", form["device_id"])
        XCTAssertEqual("1", form["t"])
        let timestamp = try XCTUnwrap(form["timestamp"].flatMap { Int64($0) })
        XCTAssertGreaterThanOrEqual(timestamp, before)
        XCTAssertLessThan(timestamp, before + 60_000)
        for name in ["hour", "dow", "tz", "sdk_version", "sdk_name"] {
            XCTAssertEqual(others[name] as? String, form[name], name)
        }
        XCTAssertEqual(CountlyDeviceInfo.appVersion() ?? "(null)", form["av"])
        XCTAssertEqual("\(CountlyPersistency.sharedInstance().remainingRequestCount())", form["rr"])
        XCTAssertGreaterThanOrEqual(CountlyPersistency.sharedInstance().remainingRequestCount(), 2)
        XCTAssertEqual("2", form["second"])
        XCTAssertEqual(text, form["first"])

        for field in form.fields.dropLast() {
            // a server takes a field with a type of its own for a file
            XCTAssertEqual("Content-Disposition: form-data; name=\"\(field.name)\";", field.head)
        }
        let file = try XCTUnwrap(form.fields.last)
        let disposition = "Content-Disposition: form-data; name=\"part\"; filename=\"part.gz\""
        XCTAssertEqual(disposition + "\r\nContent-Type: application/gzip", file.head)
        XCTAssertEqual(content, file.value)
    }

    /**
     * <pre>
     * With a salt the checksum of the fields is the last one before the file. Without one there is none.
     *
     * 1- Send the file with a salt and without one
     * 2- Verify the fields, and the checksum over what was sent
     * </pre>
     */
    func test_aFile_isSignedWhenThereIsASalt() throws {
        for salt in ["salt & 100%", nil] {
            start { config in
                if let salt = salt { config.secretSalt = salt }
            }
            XCTAssertNotNil(send())
            let form = try XCTUnwrap(forms.all.last)
            let signature = salt == nil ? [] : ["checksum256"]
            XCTAssertEqual(parameters + ["second", "first"] + signature + ["part"], form.names)
            XCTAssertEqual(salt.map { form.checksum(salt: $0) }, form["checksum256"])
            Countly.sharedInstance().halt(true)
        }
    }

    /**
     * <pre>
     * A file that is sent again is a new request, with the time of that attempt and a checksum of its own.
     *
     * 1- Send the file twice with a salt
     * 2- Verify the times and the checksums
     * </pre>
     */
    func test_aFileThatIsSentAgain_isANewRequest() throws {
        start { $0.secretSalt = "salt" }
        XCTAssertNotNil(send())
        Thread.sleep(forTimeInterval: 0.05)
        let before = Int64(Date().timeIntervalSince1970 * 1000)
        XCTAssertNotNil(send())

        let times = forms.all.compactMap { $0["timestamp"].flatMap { Int64($0) } }
        XCTAssertEqual(2, times.count)
        XCTAssertLessThan(try XCTUnwrap(times.first), before)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(times.last), before)
        let again = try XCTUnwrap(forms.all.last)
        XCTAssertEqual(again.checksum(salt: "salt"), again["checksum256"])
        XCTAssertNotEqual(forms.all.first?["checksum256"], again["checksum256"])
    }

    /**
     * <pre>
     * The request goes through the session of the SDK's other requests, also the one kept for pinned certificates.
     *
     * 1- Start with a header, without pinned certificates and with them, and add a header after the start
     * 2- Send the file, and verify it has both headers
     * </pre>
     */
    func test_aFile_goesThroughTheSessionOfTheSDK() throws {
        for certificates in [nil, ["pinned.cer"]] {
            start { config in
                config.urlSessionConfiguration.httpAdditionalHeaders = ["X-At-Start": "1"]
                if let certificates = certificates { config.pinnedCertificates = certificates }
            }
            Countly.sharedInstance().addCustomNetworkRequestHeaders(["X-Later": "2"])
            XCTAssertNotNil(send())
            let request = try XCTUnwrap(forms.all.last).request
            XCTAssertEqual("1", request.value(forHTTPHeaderField: "X-At-Start"))
            XCTAssertEqual("2", request.value(forHTTPHeaderField: "X-Later"))
            Countly.sharedInstance().halt(true)
        }
    }

    /**
     * <pre>
     * Nothing is sent while networking is off or the device ID is a temporary one, and the caller is told.
     *
     * 1- Start with networking off and send the file, and verify nothing is sent
     * 2- Start with networking on, enter the offline mode, and verify the same
     * 3- Leave the offline mode, and verify the file is sent
     * </pre>
     */
    func test_aFile_isNotSentWhileNothingMayBe() {
        start { $0.sdkBehaviorSettings = #"{"v": 1, "t": 1, "c": {"networking": false}}"# }
        XCTAssertNil(send())
        Countly.sharedInstance().halt(true)

        start()
        Countly.sharedInstance().enableTemporaryDeviceIDMode()
        XCTAssertNil(send())
        XCTAssertEqual(0, forms.all.count)

        Countly.sharedInstance().changeDeviceIDWithoutMerge("device after")
        XCTAssertEqual(200, send()?.status)
        XCTAssertEqual(1, forms.all.count)
    }

    /**
     * <pre>
     * The caller gets the status and the text of every answer, and the status 0 when none came.
     *
     * 1- Send the file to a server that answers with several statuses, and to one that can not be reached
     * 2- Verify what the caller got
     * </pre>
     */
    func test_theAnswer_isGivenBackAsItCame() {
        start()
        for status in [200, 409, 413, 500] {
            answer = Answer(status: status, text: "<html>\(status)</html>")
            let answered = send()
            XCTAssertEqual(status, answered?.status)
            XCTAssertEqual(Data("<html>\(status)</html>".utf8), answered?.answer)
        }
        answer = Answer(error: URLError(.notConnectedToInternet))
        let none = send()
        XCTAssertEqual(0, none?.status)
        XCTAssertNil(none?.answer)
    }

    /// A field without a value is sent as an empty one.
    func test_aFieldWithoutAValue_isEmpty() throws {
        start()
        XCTAssertNotNil(send(fields: [URLQueryItem(name: "empty", value: ""), URLQueryItem(name: "none", value: nil)]))
        let form = try XCTUnwrap(forms.all.last)
        XCTAssertEqual(parameters + ["empty", "none", "part"], form.names)
        XCTAssertEqual("", form["empty"])
        XCTAssertEqual("", form["none"])
    }
}
