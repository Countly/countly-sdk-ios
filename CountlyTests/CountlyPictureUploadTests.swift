//
//  CountlyPictureUploadTests.swift
//  CountlyTests
//
//  This code is provided under the MIT License.
//
//  Please visit www.count.ly for more information.
//

import XCTest

@testable import Countly

#if os(iOS) || os(visionOS)
/// The picture of a user, as a server gets it.
final class CountlyPictureUploadTests: CountlyBaseTestCase {

    private let boundary = "0cae04a8b698d63ff6ea55d168993f21"
    private let picture = Data([255, 216, 0, 13, 10, 45, 45, 1, 13, 10, 13, 10, 255, 217])

    override func tearDownWithError() throws {
        Countly.sharedInstance().halt(true)
        try super.tearDownWithError()
    }

    /// The form of a request with the picture, byte by byte: the picture, each parameter, and the checksum with a salt.
    private func form(of query: String, salt: String?) throws -> Data {
        var fields = try query.components(separatedBy: "&").map { parameter -> [String] in
            try parameter.components(separatedBy: "=").map { try XCTUnwrap($0.removingPercentEncoding) }
        }
        if let salt = salt {
            let signed = try XCTUnwrap(query.removingPercentEncoding) + salt
            fields.append(["checksum256", (signed as NSString).cly_SHA256()])
        }
        let head = "--\(boundary)\r\nContent-Disposition: form-data; name=\"pictureFile\"; filename=\"me.jpg\"\r\n"
        var form = Data((head + "Content-Type: image/jpeg\r\n\r\n").utf8) + picture
        for field in fields {
            let start = "\r\n--\(boundary)\r\nContent-Disposition: form-data; name=\"\(field[0])\";\r\n\r\n"
            form += Data((start + field[1]).utf8)
        }
        return form + Data("\r\n--\(boundary)--\r\n".utf8)
    }

    /**
     * <pre>
     * The form of a picture is the picture, then each parameter of its request, then the checksum if there is a salt.
     *
     * 1- Save a user with a local picture, with a salt and without one
     * 2- Verify the address, the headers and every byte of the form
     * </pre>
     */
    func test_aPicture_isSentWithTheParametersOfItsRequest() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("me.jpg")
        try picture.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }

        for salt in ["salt & 100%", nil] {
            let forms = SentForms()
            MockURLProtocol.requestHandler = { request in
                // the request with the picture is refused, so it stays in the queue for the test to read
                let isPicture = forms.keep(request) != nil
                let answer = isPicture ? #"{"result":"fail"}"# : #"{"result":"Success"}"#
                let response = HTTPURLResponse(
                    url: request.url!, statusCode: isPicture ? 400 : 200, httpVersion: nil, headerFields: nil)
                return (Data(answer.utf8), response, nil)
            }
            let config = createBaseConfig()
            config.appKey = "app & key"
            config.deviceID = "device & \u{FC}"
            if let salt = salt { config.secretSalt = salt }
            config.manualSessionHandling = true
            let session = URLSessionConfiguration.default
            session.protocolClasses = [MockURLProtocol.self]
            config.urlSessionConfiguration = session
            Countly.sharedInstance().start(with: config)
            Countly.user().pictureLocalPath = file.absoluteString as NSString
            Countly.user().save()

            XCTAssertTrue(TestUtils.waitUntil("the picture is sent") { forms.all.count == 1 })
            let sent = try XCTUnwrap(forms.all.first)
            XCTAssertEqual("POST", sent.request.httpMethod)
            XCTAssertEqual("https://testing.count.ly/i", sent.request.url?.absoluteString)
            XCTAssertEqual("multipart/form-data; boundary=\(boundary)",
                           sent.request.value(forHTTPHeaderField: "Content-Type"))
            let queued = try XCTUnwrap(TestUtils.getCurrentRQ()?.first { $0.contains("kCountlyLocalPicturePath") })
            XCTAssertEqual(try form(of: queued + "&rr=0", salt: salt), sent.body)
            Countly.sharedInstance().halt(true)
        }
    }
}
#endif
