//
//  CountlyOtelNetworkTests.swift
//  CountlyTests
//

import XCTest

@testable import Countly
@testable import CountlyOtel

/// The requests of an app, made in every way NSURLSession offers, with the automatic instrumentation on.
final class CountlyOtelNetworkTests: CountlyOtelTestCase {

    /// The server of the app, which is another one than the server of the SDK.
    private let api = CountlyOtelTestServer()
    private var session: URLSession!

    override func setUpWithError() throws {
        try super.setUpWithError()
        try api.start()
        session = URLSession(configuration: .ephemeral)
        startCountly()
    }

    override func tearDownWithError() throws {
        session?.invalidateAndCancel()
        api.stop()
        try super.tearDownWithError()
    }

    /// Starts telemetry with only the network instrumentation on.
    private func startNetworkOtel(customize: (CountlyOtelConfig) -> Void = { _ in }) {
        startOtel {
            $0.autoInstrument = true
            $0.instrumentScreens = false
            $0.instrumentAppStart = false
            $0.deviceMetrics = false
            customize($0)
        }
    }

    private func url(_ path: String) throws -> URL {
        try XCTUnwrap(URL(string: api.url + path))
    }

    /// Waits until a number of spans has arrived, sending them as they end.
    private func waitForSpans(_ count: Int, file: StaticString = #filePath, line: UInt = #line) {
        assertEventually("\(count) spans", file: file, line: line) {
            CountlyOtel.sharedInstance().flush()
            return self.spans.count >= count
        }
        waitForFlush()
        XCTAssertEqual(spans.count, count, file: file, line: line)
    }

    /// Waits until a number of spans has arrived, in a test that runs as an async function.
    private func waitForSpans(_ count: Int, file: StaticString = #filePath, line: UInt = #line) async {
        let deadline = Date().addingTimeInterval(TestUtils.asyncTimeout)
        while spans.count < count && Date() < deadline {
            await withCheckedContinuation { done in otel.flush { done.resume() } }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        await withCheckedContinuation { done in otel.flush { done.resume() } }
        XCTAssertEqual(spans.count, count, file: file, line: line)
    }

    /// What a completion handler got.
    private struct Answer {
        var data: Data?
        var response: HTTPURLResponse?
        var error: Error?
    }

    /// Runs a request with a completion handler and returns what the handler got.
    @discardableResult
    private func get(_ url: URL, with session: URLSession? = nil) -> Answer {
        var result = Answer()
        let completed = expectation(description: "completion handler")
        (session ?? self.session).dataTask(with: url) { data, response, error in
            result = Answer(data: data, response: response as? HTTPURLResponse, error: error)
            completed.fulfill()
        }.resume()
        wait(for: [completed], timeout: TestUtils.asyncTimeout)
        return result
    }

    // MARK: - Names

    func test_name_isTheKindOfRequestAndNotTheRecord() throws {
        let named = [
            "/orders/7841/items?page=2": "/orders/{id}/items", "": "/", "/": "/", "/v2/cart/": "/v2/cart/",
            "/users/3f2504e0-4f89-11d3-9a0c-0305e82c3301": "/users/{id}", "/o/5f3a9c21d4": "/o/{id}",
            "/deadbeef": "/deadbeef", "/t/eyJhbGciOiJIUzI1NiJ9": "/t/{id}",
            "/assets/checkout-page-v12.min.js": "/assets/checkout-page-v12.min.js",
            "/products/garden-furniture-sale": "/products/garden-furniture-sale"
        ]
        for (path, name) in named {
            XCTAssertEqual(CountlyOtelNetworkInstrumentation.pathTemplate(of: try url(path)), name, path)
        }
        startNetworkOtel()
        get(try url("/orders/7841"))
        waitForSpans(1)
        XCTAssertEqual(spans.first?.name, "GET /orders/{id}")
    }

    // MARK: - Outcomes

    func test_success_isAClientSpanWithTheStableAttributes() throws {
        api.handler = { _ in .init(body: Data("hello".utf8), delay: 0.1) }
        startNetworkOtel()
        let result = get(try url("/cart?page=2&token=secret"))
        XCTAssertEqual(result.data, Data("hello".utf8))
        waitForSpans(1)

        let span = try XCTUnwrap(spans.first)
        XCTAssertEqual(span.name, "GET /cart")
        XCTAssertEqual(span["kind"] as? Int, 3)
        XCTAssertEqual((span["status"] as? [String: Any])?.count, 0)
        XCTAssertNil(span["parentSpanId"])
        let attributes = span.attributes
        XCTAssertEqual(
            Set(attributes.keys),
            ["http.request.method", "http.response.status_code", "url.full", "server.address", "server.port"])
        XCTAssertEqual(attributes["http.request.method"] as? String, "GET")
        XCTAssertEqual(attributes["http.response.status_code"] as? Int, 200)
        XCTAssertEqual(attributes["url.full"] as? String, api.url + "/cart?page=2&token=REDACTED")
        XCTAssertEqual(attributes["server.address"] as? String, "127.0.0.1")
        XCTAssertEqual(attributes["server.port"] as? Int, Int(api.port))
        let start = try XCTUnwrap((span["startTimeUnixNano"] as? String).flatMap(UInt64.init))
        let end = try XCTUnwrap((span["endTimeUnixNano"] as? String).flatMap(UInt64.init))
        XCTAssertGreaterThanOrEqual(end - start, 100_000_000)
        XCTAssertNil(api.requests(to: "/cart").first?.headers["traceparent"], "no header unless the server is allowed")
    }

    func test_HTTPErrors_failTheSpan() throws {
        startNetworkOtel()
        for code in [404, 500] {
            api.handler = { _ in .init(status: code) }
            XCTAssertEqual(get(try url("/\(code)")).response?.statusCode, code)
        }
        waitForSpans(2)
        for span in spans {
            let code = try XCTUnwrap(span.attributes["http.response.status_code"] as? Int)
            XCTAssertEqual(span.attributes["error.type"] as? String, "\(code)")
            XCTAssertEqual(span["status"] as? NSDictionary, ["code": 2])
        }
    }

    func test_transportError_failsTheSpan() throws {
        startNetworkOtel()
        let url = try url("/gone")
        api.stop()
        let error = try XCTUnwrap(get(url).error as? URLError)
        waitForSpans(1)
        let span = try XCTUnwrap(spans.first)
        XCTAssertEqual(span.attributes["error.type"] as? String, "NSURLErrorDomain:\(error.errorCode)")
        XCTAssertNil(span.attributes["http.response.status_code"])
        XCTAssertEqual(span["status"] as? NSDictionary, ["code": 2, "message": error.localizedDescription])
    }

    func test_cancelledRequest_isNotAFailure() throws {
        api.handler = { _ in .init(delay: 30) }
        startNetworkOtel()
        let completed = expectation(description: "completion handler")
        let task = session.dataTask(with: try url("/slow")) { _, _, error in
            XCTAssertEqual((error as? URLError)?.code, .cancelled)
            completed.fulfill()
        }
        task.resume()
        assertEventually("the request arrives") { self.api.requests(to: "/slow").count == 1 }
        task.cancel()
        wait(for: [completed], timeout: TestUtils.asyncTimeout)
        waitForSpans(1)
        XCTAssertEqual(spans.first?.attributes["error.type"] as? String, "cancelled")
        XCTAssertEqual((spans.first?["status"] as? [String: Any])?.count, 0)
    }

    // MARK: - Ways to make a request

    /// Counts every callback of a session delegate.
    private final class Delegate: NSObject, URLSessionDataDelegate, URLSessionDownloadDelegate {
        private let lock = NSLock()
        private var storedCalls: [String] = []
        var calls: [String] { lock.withLock { storedCalls } }
        var data = Data()
        let completed: XCTestExpectation

        init(completed: XCTestExpectation) { self.completed = completed }

        private func record(_ call: String) { lock.withLock { storedCalls.append(call) } }

        func urlSession(
            _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
            completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
        ) {
            record("response")
            completionHandler(.allow)
        }
        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            self.data += data
            if !calls.contains("data") { record("data") }
        }
        func urlSession(
            _ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64, totalBytesSent: Int64,
            totalBytesExpectedToSend: Int64
        ) {
            if totalBytesSent == totalBytesExpectedToSend { record("sent") }
        }
        func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics)
        { record("metrics") }
        func urlSession(
            _ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL
        ) {
            data = (try? Data(contentsOf: location)) ?? Data()
            record("file")
        }
        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            record(error == nil ? "complete" : "failed")
            completed.fulfill()
        }
    }

    /// Runs a task on a session with a delegate and returns the delegate once it is told of the end.
    private func runWithDelegate(_ makeTask: (URLSession) throws -> URLSessionTask) rethrows -> Delegate {
        let delegate = Delegate(completed: expectation(description: "delegate is told of the end"))
        let session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        try makeTask(session).resume()
        wait(for: [delegate.completed], timeout: TestUtils.asyncTimeout)
        return delegate
    }

    func test_delegateTasks_getEveryCallbackOnce() throws {
        api.handler = { _ in .init(body: Data("hello".utf8)) }
        var upload = URLRequest(url: try url("/upload"))
        upload.httpMethod = "PUT"

        /// What the delegate is told by each kind of task, sorted, since the OS versions differ in the order.
        func callbacks() throws -> [[String]] {
            let data = try runWithDelegate { $0.dataTask(with: try url("/data")) }
            XCTAssertEqual(data.data, Data("hello".utf8))
            let uploaded = runWithDelegate { $0.uploadTask(with: upload, from: Data(repeating: 1, count: 2000)) }
            XCTAssertEqual(uploaded.data, Data("hello".utf8))
            let downloaded = try runWithDelegate { $0.downloadTask(with: try url("/file")) }
            XCTAssertEqual(downloaded.data, Data("hello".utf8))
            return [data, uploaded, downloaded].map { $0.calls.sorted() }
        }
        let callbacksWithoutTelemetry = try callbacks()
        XCTAssertEqual(
            callbacksWithoutTelemetry,
            [
                ["complete", "data", "metrics", "response"], ["complete", "data", "metrics", "response", "sent"],
                ["complete", "file", "metrics"]
            ])
        startNetworkOtel()
        XCTAssertEqual(try callbacks(), callbacksWithoutTelemetry)
        XCTAssertEqual(api.requests(to: "/upload").map(\.body.count), [2000, 2000])

        waitForSpans(3)
        XCTAssertEqual(
            Set(spans.compactMap { $0.attributes["url.full"] as? String }),
            Set(["/data", "/upload", "/file"].map { api.url + $0 }))
        XCTAssertEqual(spans.compactMap(\.name).sorted(), ["GET /data", "GET /file", "PUT /upload"])
    }

    func test_completionHandlerTasks_ofEveryKind() throws {
        api.handler = { _ in .init(body: Data("hello".utf8)) }
        startNetworkOtel()
        var request = URLRequest(url: try url("/upload"))
        request.httpMethod = "POST"
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data("content".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }

        let completed = expectation(description: "completion handlers")
        completed.expectedFulfillmentCount = 4
        completed.assertForOverFulfill = true
        session.uploadTask(with: request, from: Data("body".utf8)) { data, _, _ in
            XCTAssertEqual(data, Data("hello".utf8))
            completed.fulfill()
        }.resume()
        session.uploadTask(with: request, fromFile: file) { data, _, _ in
            XCTAssertEqual(data, Data("hello".utf8))
            completed.fulfill()
        }.resume()
        session.downloadTask(with: try url("/file")) { location, _, _ in
            XCTAssertEqual(location.flatMap { try? Data(contentsOf: $0) }, Data("hello".utf8))
            completed.fulfill()
        }.resume()
        URLSession.shared.dataTask(with: try url("/shared")) { data, _, _ in
            XCTAssertEqual(data, Data("hello".utf8))
            completed.fulfill()
        }.resume()
        wait(for: [completed], timeout: TestUtils.asyncTimeout)
        waitForSpans(4)
        XCTAssertEqual(Set(api.requests(to: "/upload").map(\.body)), [Data("body".utf8), Data("content".utf8)])
    }

    func test_asyncMethods_areRecordedAndKeepTheirDelegate() async throws {
        final class TaskDelegate: NSObject, URLSessionTaskDelegate {
            let metricsCollected = XCTestExpectation(description: "task delegate gets the metrics")
            func urlSession(
                _ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics
            ) { metricsCollected.fulfill() }
        }
        api.handler = { _ in .init(body: Data("hello".utf8)) }
        startNetworkOtel()
        var request = URLRequest(url: try url("/upload"))
        request.httpMethod = "POST"

        let (data, response) = try await session.data(from: try url("/data"))
        XCTAssertEqual(data, Data("hello".utf8))
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        let (uploaded, _) = try await session.upload(for: request, from: Data("body".utf8))
        XCTAssertEqual(uploaded, Data("hello".utf8))
        let (file, _) = try await session.download(from: try url("/file"))
        XCTAssertEqual(try Data(contentsOf: file), Data("hello".utf8))
        let (bytes, _) = try await session.bytes(from: try url("/bytes"))
        var received = Data()
        for try await byte in bytes { received.append(byte) }
        XCTAssertEqual(received, Data("hello".utf8))
        let delegate = TaskDelegate()
        _ = try await session.data(from: try url("/delegate"), delegate: delegate)
        await fulfillment(of: [delegate.metricsCollected], timeout: TestUtils.asyncTimeout)

        await waitForSpans(5)
        XCTAssertEqual(
            Set(spans.compactMap { $0.attributes["url.full"] as? String }),
            Set(["/data", "/upload", "/file", "/bytes", "/delegate"].map { api.url + $0 }))
    }

    func test_cancelledAsyncTask_isRecordedOnce() async throws {
        api.handler = { _ in .init(delay: 30) }
        startNetworkOtel()
        let url = try url("/slow")
        let request = Task { [session] in try await session!.data(from: url) }
        await MainActor.run { assertEventually("the request arrives") { self.api.requests(to: "/slow").count == 1 } }
        request.cancel()
        let result = await request.result
        XCTAssertThrowsError(try result.get())
        await waitForSpans(1)
        XCTAssertEqual(spans.first?.attributes["error.type"] as? String, "cancelled")
    }

    func test_dataTaskThatBecomesADownload_keepsItsCallbacks() throws {
        final class Delegate: NSObject, URLSessionDataDelegate, URLSessionDownloadDelegate {
            let completed = XCTestExpectation(description: "download completes")
            var content: Data?
            func urlSession(
                _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
            ) {
                completionHandler(.becomeDownload)
            }
            func urlSession(
                _ session: URLSession, dataTask: URLSessionDataTask, didBecome downloadTask: URLSessionDownloadTask
            ) {}
            func urlSession(
                _ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL
            ) {
                content = try? Data(contentsOf: location)
                completed.fulfill()
            }
        }
        api.handler = { _ in .init(body: Data("hello".utf8)) }
        startNetworkOtel()
        let delegate = Delegate()
        let session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
        session.dataTask(with: try url("/becomes")).resume()
        wait(for: [delegate.completed], timeout: TestUtils.asyncTimeout)
        session.finishTasksAndInvalidate()
        XCTAssertEqual(delegate.content, Data("hello".utf8))
        waitForSpans(1)
    }

    func test_suspendedAndResumedTask_isOneSpan() throws {
        // without an answer the task cannot complete before it is resumed again
        let resumedAgain = DispatchSemaphore(value: 0)
        api.handler = { _ in
            _ = resumedAgain.wait(timeout: .now() + TestUtils.asyncTimeout)
            return .init()
        }
        startNetworkOtel()
        let completed = expectation(description: "completion handler")
        let task = session.dataTask(with: try url("/once")) { _, _, _ in completed.fulfill() }
        task.resume()
        task.suspend()
        let suspended = Date().timeIntervalSince1970
        assertEventually("some time passes") { Date().timeIntervalSince1970 > suspended + 0.05 }
        XCTAssertNotEqual(task.state, .completed)
        task.resume()
        task.resume()
        resumedAgain.signal()
        wait(for: [completed], timeout: TestUtils.asyncTimeout)
        waitForSpans(1)
        XCTAssertEqual(api.requests(to: "/once").count, 1)
        let start = try XCTUnwrap((spans.first?["startTimeUnixNano"] as? String).flatMap(Double.init)) / 1e9
        XCTAssertLessThan(start, suspended + 0.01, "the span starts with the first resume")
    }

    func test_redirectedRequest_isOneSpanOfTheFirstURL() throws {
        api.handler = { $0.path == "/old" ? .init(status: 302, headers: ["Location": "/new"]) : .init() }
        startNetworkOtel()
        XCTAssertEqual(get(try url("/old")).response?.url?.path, "/new")
        waitForSpans(1)
        XCTAssertEqual(spans.first?.attributes["url.full"] as? String, api.url + "/old")
        XCTAssertEqual(spans.first?.attributes["http.response.status_code"] as? Int, 200)
    }

    func test_manyRequestsAtOnce_areEachRecordedOnce() throws {
        startNetworkOtel()
        let completed = expectation(description: "completion handlers")
        completed.expectedFulfillmentCount = 60
        completed.assertForOverFulfill = true
        let urls = try (0..<60).map { try url("/\($0)") }
        DispatchQueue.concurrentPerform(iterations: 60) { index in
            session.dataTask(with: urls[index]) { _, _, error in
                XCTAssertNil(error)
                completed.fulfill()
            }.resume()
        }
        wait(for: [completed], timeout: 60)
        waitForSpans(60)
        XCTAssertEqual(Set(spans.compactMap { $0.attributes["url.full"] as? String }).count, 60)
        XCTAssertEqual(Set(spans.compactMap { $0["spanId"] as? String }).count, 60)
    }

    // MARK: - What is left out

    func test_requestsOfTheSDK_areNotRecorded() throws {
        startNetworkOtel()
        Countly.sharedInstance().recordEvent("event")
        Countly.sharedInstance().flushQueues()
        Countly.sharedInstance().addDirectRequest(["a": "b"])
        Countly.sharedInstance().attemptToSendStoredRequests()
        assertEventually("a request of the SDK") { !self.server.requests(to: "/i").isEmpty }
        otel.emitLog("log")
        waitForFlush()
        XCTAssertEqual(logRequests.count, 1)
        XCTAssertEqual(traceRequests.count, 0)
    }

    func test_requestsOfTheAppToTheHostOfTheServer_areRecorded() throws {
        startNetworkOtel()
        get(try XCTUnwrap(URL(string: server.url + "/shop/cart?reset_token=abc")))
        get(try XCTUnwrap(URL(string: server.url + "/items")))
        waitForSpans(2)
        XCTAssertEqual(
            spans.compactMap { $0.attributes["url.full"] as? String },
            [server.url + "/shop/cart?reset_token=REDACTED", server.url + "/items"])
    }

    func test_withoutAutoInstrument_nothingIsRecorded() throws {
        startOtel()
        get(try url("/a"))
        otel.stop()
        startNetworkOtel { $0.instrumentNetwork = false }
        get(try url("/b"))
        otel.stop()
        get(try url("/c"))
        waitForFlush()
        XCTAssertEqual(api.requests(to: "/").count, 3)
        XCTAssertEqual(traceRequests.count, 0)
    }

    func test_withoutConsent_requestsWorkAndAreNotRecorded() throws {
        Countly.sharedInstance().halt(true)
        startCountly(requiresConsent: true)
        startNetworkOtel { $0.propagateTargets = ["127.0.0.1"] }
        XCTAssertEqual(get(URLRequest(url: try url("/a"))).response?.statusCode, 200)
        waitForFlush()
        XCTAssertEqual(traceRequests.count, 0)
        XCTAssertNil(api.requests(to: "/a").first?.headers["traceparent"])
    }

    /// Runs a request object with a completion handler.
    @discardableResult
    private func get(_ request: URLRequest) -> Answer {
        var result = Answer()
        let completed = expectation(description: "completion handler")
        session.dataTask(with: request) { data, response, error in
            result = Answer(data: data, response: response as? HTTPURLResponse, error: error)
            completed.fulfill()
        }.resume()
        wait(for: [completed], timeout: TestUtils.asyncTimeout)
        return result
    }

    // MARK: - With the performance monitoring of the SDK

    func test_bothPerformanceMonitorings_recordEachRequestOnce() throws {
        startNetworkOtel()
        let start = Int64(Date().timeIntervalSince1970 * 1000)
        XCTAssertEqual(get(try url("/api")).response?.statusCode, 200)
        Countly.sharedInstance().recordNetworkTrace(
            "/api", requestPayloadSize: 0, responsePayloadSize: 2, responseStatusCode: 200, startTime: start,
            endTime: start + 5)
        waitForSpans(1)

        func apmRequests() -> [CountlyOtelTestServer.Request] {
            server.requests(to: "/i").filter {
                $0.path.contains("apm=") || String(decoding: $0.body, as: UTF8.self).contains("apm=")
            }
        }
        assertEventually("the legacy trace") { apmRequests().count == 1 }
        waitForFlush()
        XCTAssertEqual(spans.count, 1)
        XCTAssertEqual(apmRequests().count, 1)
    }

    // MARK: - Trace header

    func test_traceHeader_goesOnlyToAllowedServers() throws {
        let other = CountlyOtelTestServer()
        try other.start()
        defer { other.stop() }
        startNetworkOtel { $0.propagateTargets = [self.api.url] }
        get(URLRequest(url: try url("/allowed")))
        get(URLRequest(url: try XCTUnwrap(URL(string: other.url + "/other"))))
        waitForSpans(2)

        let span = try XCTUnwrap(spans.first { ($0.attributes["url.full"] as? String)?.hasSuffix("/allowed") == true })
        let header = try XCTUnwrap(api.requests(to: "/allowed").first?.headers["traceparent"])
        XCTAssertEqual(header, "00-\(span["traceId"] ?? "")-\(span["spanId"] ?? "")-01")
        XCTAssertNil(other.requests(to: "/other").first?.headers["traceparent"])
        XCTAssertTrue(telemetryRequests.allSatisfy { $0.headers["traceparent"] == nil })
    }

    func test_traceHeader_reachesEveryKindOfRequest() async throws {
        startNetworkOtel { $0.propagateTargets = ["127.0.0.1"] }
        var request = URLRequest(url: try url("/upload"))
        request.httpMethod = "POST"
        _ = try await session.data(for: URLRequest(url: try url("/data")))
        _ = try await session.data(from: try url("/url"))
        _ = try await session.upload(for: request, from: Data("body".utf8))
        _ = try await session.download(for: URLRequest(url: try url("/file")))
        let completed = expectation(description: "completion handlers")
        completed.expectedFulfillmentCount = 2
        session.uploadTask(with: request, from: Data("body".utf8)) { _, _, _ in completed.fulfill() }.resume()
        session.downloadTask(with: URLRequest(url: try url("/file"))) { _, _, _ in completed.fulfill() }.resume()
        await fulfillment(of: [completed], timeout: TestUtils.asyncTimeout)
        await waitForSpans(6)
        let headers = api.requests(to: "/").compactMap { $0.headers["traceparent"] }
        let sent = spans.map { "00-\($0["traceId"] ?? "")-\($0["spanId"] ?? "")-01" }
        XCTAssertEqual(Set(headers), Set(sent))
        XCTAssertEqual(headers.count, 6)
        XCTAssertEqual(
            api.requests(to: "/upload").map(\.body), Array(repeating: Data("body".utf8), count: 2),
            "the body survives the new header")
    }

    func test_traceHeaderOfTheApp_isKeptAndJoined() throws {
        startNetworkOtel { $0.propagateTargets = ["127.0.0.1"] }
        let parent = otel.startSpan("checkout")
        var request = URLRequest(url: try url("/a"))
        request.setValue(parent.traceparent, forHTTPHeaderField: "traceparent")
        get(request)
        parent.end()
        waitForSpans(2)
        XCTAssertEqual(api.requests(to: "/a").first?.headers["traceparent"], parent.traceparent)
        let child = try XCTUnwrap(spans.first { $0.name == "GET /a" })
        XCTAssertEqual(child["traceId"] as? String, parent.traceID)
        XCTAssertEqual(child["parentSpanId"] as? String, parent.spanID)
    }

    func test_unsampledRequest_tellsTheServerSo() throws {
        startNetworkOtel {
            $0.propagateTargets = ["127.0.0.1"]
            $0.sampleRate = 0
        }
        get(URLRequest(url: try url("/a")))
        waitForFlush()
        XCTAssertEqual(traceRequests.count, 0)
        XCTAssertEqual(api.requests(to: "/a").first?.headers["traceparent"]?.hasSuffix("-00"), true)
    }
}
