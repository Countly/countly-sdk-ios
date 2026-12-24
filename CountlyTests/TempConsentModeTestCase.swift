//
//  TempConsentModeTestCase.swift
//  CountlyTests
//
//  What the tests of the temporary consent mode share: a server that keeps every request it gets, a visit to record,
//  and everything the SDK keeps on the device.
//

import XCTest

@testable import Countly

/// A request the mock server received, with its parameters decoded.
struct ReceivedRequest {
    let path: String
    let parameters: [String: Any]
    let receivedAt: Date

    /// What the request is about, by the parameter that tells it apart.
    var kind: String { ReceivedRequest.kind(of: parameters, path: path) }

    /// The events of the request, decoded.
    var events: [[String: Any]] { ReceivedRequest.events(in: parameters) }

    /// The time the SDK gave the request, in milliseconds.
    var timestamp: Int64 { Int64(parameters["timestamp"] as? String ?? "") ?? 0 }

    static func kind(of parameters: [String: Any], path: String = "") -> String {
        if let method = parameters["method"] as? String { return "method=\(method)" }
        if path.hasSuffix("/content") { return "content" }
        if parameters["ct"] != nil { return "connection test" }
        let kinds = [
            "hc", "sdk_logs", "ct_results", "begin_session", "end_session", "session_duration", "old_device_id",
            "events", "user_details", "consent", "crash", "apm", "campaign_id", "aid", "dr", "location", "city",
            "metrics",
        ]
        return kinds.first { parameters[$0] != nil } ?? "unknown"
    }

    static func events(in parameters: [String: Any]) -> [[String: Any]] {
        guard let text = parameters["events"] as? String,
            let events = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [[String: Any]]
        else { return [] }
        return events
    }
}

/// A server for `MockURLProtocol` that keeps every request it gets and answers the behavior settings request.
final class MockCountlyServer {
    private let lock = NSLock()
    private var requests: [ReceivedRequest] = []
    private var heldAnswers: [(answer: String, release: DispatchSemaphore)] = []
    private var answer = ServerConfigBuilder().build()
    private var reachable = true

    /// Whether requests succeed. While they fail, the SDK keeps its queued requests.
    var isReachable: Bool {
        get { locked { reachable } }
        set { locked { reachable = newValue } }
    }

    /// The body of the next answers to a behavior settings request.
    var settingsAnswer: String {
        get { locked { answer } }
        set { locked { answer = newValue } }
    }

    /// Every request received so far, in the order of their arrival.
    var received: [ReceivedRequest] { locked { requests } }

    /// The requests of the request queue, which come one after the other, without the ones the SDK sends at once.
    var queued: [ReceivedRequest] { received.filter { $0.kind != "hc" && !$0.kind.hasPrefix("method=") } }

    func received(_ kind: String) -> [ReceivedRequest] { received.filter { $0.kind == kind } }

    func forgetReceived() { locked { requests = [] } }

    /// Answers the next behavior settings request with the given body once the returned semaphore is signalled.
    func holdNextSettingsAnswer(_ answer: String) -> DispatchSemaphore {
        let release = DispatchSemaphore(value: 0)
        locked { heldAnswers.append((answer, release)) }
        return release
    }

    /// Makes this the server that `MockURLProtocol` asks.
    func install() {
        MockURLProtocol.requestHandler = { [unowned self] request in
            guard let url = request.url, !url.path.hasSuffix("/settle") else { return self.reply(request, "{}") }
            let query = (url.query ?? "") + "&" + MockCountlyServer.body(of: request)
            let parameters = TestUtils.parseQueryString(query)
            let received = ReceivedRequest(path: url.path, parameters: parameters, receivedAt: Date())
            self.locked { self.requests.append(received) }

            guard received.kind == "method=sc" else {
                return self.isReachable
                    ? self.reply(request, #"{"result":"Success"}"#) : self.reply(request, #"{"result":"fail"}"#, 400)
            }
            let held = self.locked { self.heldAnswers.isEmpty ? nil : self.heldAnswers.removeFirst() }
            if let held = held { _ = held.release.wait(timeout: .now() + 10) }
            return self.reply(request, held?.answer ?? self.settingsAnswer)
        }
    }

    private func reply(_ request: URLRequest, _ body: String, _ status: Int = 200) -> (Data?, URLResponse?, Error?) {
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)
        return (Data(body.utf8), response, nil)
    }

    /// The body of a request, which a URL protocol gets as a stream.
    private static func body(of request: URLRequest) -> String {
        if let body = request.httpBody { return String(data: body, encoding: .utf8) ?? "" }
        guard let stream = request.httpBodyStream else { return "" }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 {
            data.append(buffer, count: count)
        }
        return String(data: data, encoding: .utf8) ?? ""
    }

    private func locked<Result>(_ work: () -> Result) -> Result {
        lock.lock()
        defer { lock.unlock() }
        return work()
    }
}

/// Runs a block on another thread in the middle of an SDK call, the first time the SDK logs the given text.
final class MidCallInterruption: NSObject, CountlyLoggerDelegate {
    let finished = DispatchSemaphore(value: 0)
    private let text: String
    private let block: () -> Void
    private let lock = NSLock()
    private var hasRun = false

    init(at text: String, _ block: @escaping () -> Void) {
        self.text = text
        self.block = block
    }

    /// Starts the block and gives it the time to finish, which it can not while the SDK holds it off until the end
    /// of the call.
    func internalLog(_ log: String, with level: CLYInternalLogLevel) {
        guard log.contains(text), claim() else { return }
        let ran = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            self.block()
            ran.signal()
            self.finished.signal()
        }
        _ = ran.wait(timeout: .now() + 0.3)
    }

    private func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        defer { hasRun = true }
        return !hasRun
    }
}

class TempConsentModeTestCase: XCTestCase {
    var server: MockCountlyServer!
    private var urlSessionConfiguration: URLSessionConfiguration!

    var sdk: Countly { Countly.sharedInstance() }

    override func setUpWithError() throws {
        try super.setUpWithError()
        try TestPlatform.skipUnlessHTTPInterceptable()
        #if !os(watchOS)
            TestAppActivation.installIfNeeded()
            TestAppActivation.isActive = true
        #endif
        NSSetUncaughtExceptionHandler(nil)
        server = MockCountlyServer()
        server.install()
        urlSessionConfiguration = URLSessionConfiguration.ephemeral
        urlSessionConfiguration.protocolClasses = [MockURLProtocol.self]
        eraseEverything()
    }

    override func tearDownWithError() throws {
        if server != nil { eraseEverything() }
        MockURLProtocol.replyEmptyToEveryRequest()
        try super.tearDownWithError()
    }

    /// Leaves the SDK halted, with nothing stored and nothing received.
    private func eraseEverything() {
        let config = plainConfig()
        config.manualSessionHandling = true
        // an answer that is still on its way can store its settings after the halt
        config.disableSDKBehaviorSettingsUpdates = true
        sdk.start(with: config)
        TestUtils.drainMainQueue()
        // the count of automatic crashes stays in the queue file, also when halt clears the storage
        _ = CountlyPersistency.sharedInstance().takeAutomaticCrashReportCount()
        sdk.halt(true)
        server.settle(with: urlSessionConfiguration)
        server.forgetReceived()
    }

    // MARK: - Starting

    /// A configuration whose requests go to the mock server, without a consent requirement.
    func plainConfig() -> CountlyConfig {
        let config = TestUtils.createBaseConfig()
        config.enableDebug = false
        config.urlSessionConfiguration = urlSessionConfiguration
        return config
    }

    /// A configuration that requires consent and has the temporary consent mode on.
    func undecidedConfig() -> CountlyConfig {
        let config = plainConfig()
        config.requiresConsent = true
        config.enableTempConsentMode = true
        return config
    }

    /// Ends the run and erases everything, so that a test can start over.
    func endRun() {
        sdk.halt(true)
        settle()
        eraseEverything()
        server.answerSettings(ServerConfigBuilder())
        server.isReachable = true
    }

    /// Ends the run as an app that is closed, which keeps what is stored, and starts the next one.
    func startAgain(with config: CountlyConfig) {
        sdk.halt(false)
        TestUtils.drainMainQueue()
        sdk.start(with: config)
    }

    /// Stores what an app without the option records in a run while the server can not be reached, and ends that run.
    func leaveRequestsOfAnEarlierRun(_ errors: [String]) {
        server.isReachable = false
        let config = plainConfig()
        config.manualSessionHandling = true
        sdk.start(with: config)
        errors.forEach(recordError)
        sdk.halt(false)
        settle()
        server.forgetReceived()
        server.isReachable = true
    }

    // MARK: - Recording

    /// Records an error with the given name, one request each.
    func recordError(_ name: String) {
        sdk.record(NSException(name: NSExceptionName(name), reason: "a handled error"), isFatal: false)
    }

    /// Records one of each kind of thing an app reports in a visit.
    func recordVisit() {
        sdk.views().startView("Home")
        sdk.recordEvent("purchase", segmentation: ["item": "book"])
        Countly.user().set("tier", value: "gold")
        Countly.user().save()
        sdk.recordCrashLog("opened the cart")
        recordError("handled")
        sdk.recordDirectAttribution(withCampaignType: "countly", andCampaignData: #"{"cid":"spring"}"#)
        sdk.recordNetworkTrace(
            "/cart", requestPayloadSize: 1, responsePayloadSize: 2, responseStatusCode: 200, startTime: 1, endTime: 2)
        sdk.recordEvent("not_sent_yet")
    }

    /// What `recordVisit` puts into the request queue after the begin of the session, once its last event is sent too.
    let visitKinds = ["events", "user_details", "crash", "campaign_id", "apm", "events"]

    /// Lets the clock go on, so that what is recorded from now on has a later timestamp.
    func letTimePass() {
        let end = Date().addingTimeInterval(0.02)
        while Date() < end { RunLoop.current.run(mode: .default, before: end) }
    }

    /// The present in milliseconds on the clock of the SDK, which gives no two records the same time.
    func now() -> Int64 { Int64(CountlyCommon.sharedInstance().uniqueTimestamp() * 1000) }

    /// Runs a method of the SDK that only the system calls, such as its timer.
    func systemCalls(_ selector: String) {
        sdk.perform(NSSelectorFromString(selector), with: nil)
    }

    // MARK: - What the server and the device have

    /// Returns once the requests that are on their way have arrived.
    func settle() { server.settle(with: urlSessionConfiguration) }

    /// How long to wait for what has to come. A test that already failed does not wait long for the rest.
    var patience: TimeInterval { (testRun?.totalFailureCount ?? 0) == 0 ? 4 : 0.3 }

    /// Waits until the server has as many requests of a kind as given.
    func waitForRequest(_ kind: String, count: Int = 1, file: StaticString = #filePath, line: UInt = #line) {
        let arrived = TestUtils.waitUntil("\(kind) to arrive", timeout: patience) {
            self.server.received(kind).count >= count
        }
        XCTAssertTrue(arrived, "no \(kind) in \(server.received.map { $0.kind })", file: file, line: line)
    }

    /// Says yes or no for all features.
    func decide(_ isGiven: Bool) {
        if isGiven {
            sdk.giveAllConsents()
        } else {
            sdk.cancelConsentForAllFeatures()
        }
    }

    /// The log codes the health check reports, with their counts.
    func reportedLogCodes() -> [String: Int] {
        let report = server.received("hc").first?.parameters["hc"] as? [String: Any]
        return report?["lc"] as? [String: Int] ?? [:]
    }

    /// The names of the features whose consent a consent request says is given, sorted.
    func givenFeatures(_ request: ReceivedRequest?) -> [String] {
        let consents = request?.parameters["consent"] as? [String: Bool]
        return consents?.filter { $0.value }.keys.sorted() ?? ["no consent request"]
    }

    let everyFeature = [
        "apm", "attribution", "content", "crashes", "events", "feedback", "location", "metrics", "push",
        "remote-config", "sessions", "users", "views",
    ]

    /// The requests in the queue file, as a run that starts now would find them.
    func storedRequests() -> [[String: Any]] {
        let persistency = CountlyPersistency.sharedInstance()!
        persistency.saveToFileSync()
        let url = persistency.perform(NSSelectorFromString("storageFileURL"))?.takeUnretainedValue() as? URL
        let classes = [NSDictionary.self, NSArray.self, NSString.self, NSNumber.self]
        guard let url = url, let data = try? Data(contentsOf: url),
            let stored = try? NSKeyedUnarchiver.unarchivedObject(ofClasses: classes, from: data) as? [String: Any],
            let requests = stored["kCountlyQueuedRequestsPersistencyKey"] as? [String]
        else { return [["unreadable": ""]] }
        return requests.map { TestUtils.parseQueryString($0) }
    }

    func storedKinds() -> [String] { storedRequests().map { ReceivedRequest.kind(of: $0) } }

    /// The names of the errors in the stored requests, and what the other requests are about.
    func storedErrors() -> [String] {
        storedRequests().map { ($0["crash"] as? [String: Any])?["_type"] as? String ?? ReceivedRequest.kind(of: $0) }
    }

    /// The keys the SDK has in the standard user defaults.
    func storedKeys() -> [String] {
        UserDefaults.standard.dictionaryRepresentation().keys.filter { $0.hasPrefix("kCountly") }.sorted()
    }

    /// The device ID, its type, and the behavior settings, which are empty until the server sends some.
    let keysWithoutUserData = [
        "kCountlyIsCustomDeviceIDKey", "kCountlyServerConfigPersistencyKey", "kCountlyStoredDeviceIDKey",
    ]

    /// Whether the file that keeps breadcrumbs for a crash tool of its own exists.
    func storedBreadcrumbs() -> String? {
        let selector = NSSelectorFromString("customCrashLogsFromFile")
        return CountlyPersistency.sharedInstance().perform(selector)?.takeUnretainedValue() as? String
    }

    // MARK: - Behavior settings

    /// Has the running SDK fetch the given behavior settings and returns once they are applied.
    func applySettings(_ settings: ServerConfigBuilder, with extra: [String: Any] = [:], to config: CountlyConfig) {
        server.answerSettings(settings, with: extra)
        CountlyServerConfig.sharedInstance().fetch(config)
        waitForSettings(settings)
    }

    /// Returns once the given behavior settings are stored and applied.
    func waitForSettings(_ settings: ServerConfigBuilder, file: StaticString = #filePath, line: UInt = #line) {
        let expected = settings.buildJson()["c"] as? NSDictionary
        let stored = TestUtils.waitUntil("the behavior settings to be stored", timeout: patience) {
            CountlyPersistency.sharedInstance().retrieveServerConfig()?["c"] as? NSDictionary == expected
        }
        XCTAssertTrue(stored, "the behavior settings did not arrive", file: file, line: line)
        TestUtils.drainMainQueue()
    }
}

extension MockCountlyServer {
    /// Answers the next behavior settings requests with the given settings, and with entries of its own next to them.
    func answerSettings(_ settings: ServerConfigBuilder, with extra: [String: Any] = [:]) {
        settingsAnswer = MockCountlyServer.answer(settings, with: extra)
    }

    static func answer(_ settings: ServerConfigBuilder, with extra: [String: Any] = [:]) -> String {
        let body = settings.buildJson().merging(extra) { $1 }
        let data = try? JSONSerialization.data(withJSONObject: body)
        return data.flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }

    /// Returns once the requests started before are received, which takes a few round trips of requests of its own.
    func settle(with configuration: URLSessionConfiguration) {
        TestUtils.drainMainQueue()
        let session = URLSession(configuration: configuration)
        let url = URL(string: "https://settle.invalid/settle")!
        for _ in 0..<3 {
            let answered = DispatchSemaphore(value: 0)
            session.dataTask(with: url) { _, _, _ in answered.signal() }.resume()
            _ = answered.wait(timeout: .now() + 10)
        }
        session.finishTasksAndInvalidate()
        TestUtils.drainMainQueue()
    }
}
