//
//  TempConsentModeTestCase.swift
//  CountlyTests
//
//  What the tests of the temporary consent mode share: a visit to record, and everything the SDK keeps on the device.
//

import XCTest

@testable import Countly

class TempConsentModeTestCase: XCTestCase {
    var server: MockCountlyServer!
    private var urlSessionConfiguration: URLSessionConfiguration!

    /// The saves of the request queue that the SDK does on another thread. A late one can write what the queue held
    /// before over what is stored since.
    private let backgroundSaves = DispatchGroup()
    private var stopTrackingBackgroundSaves: (() -> Void)?

    var sdk: Countly { Countly.sharedInstance() }

    override func setUpWithError() throws {
        try super.setUpWithError()
        try TestPlatform.skipUnlessHTTPInterceptable()
        #if !os(watchOS)
            TestAppActivation.installIfNeeded()
            TestAppActivation.isActive = true
        #endif
        NSSetUncaughtExceptionHandler(nil)
        stopTrackingBackgroundSaves = try trackBackgroundSaves()
        server = MockCountlyServer()
        server.install()
        urlSessionConfiguration = URLSessionConfiguration.ephemeral
        urlSessionConfiguration.protocolClasses = [MockURLProtocol.self]
        eraseEverything()
    }

    override func tearDownWithError() throws {
        if server != nil { eraseEverything() }
        stopTrackingBackgroundSaves?()
        MockURLProtocol.replyEmptyToEveryRequest()
        try super.tearDownWithError()
    }

    /// Leaves the SDK halted, with nothing stored and nothing received.
    private func eraseEverything() {
        haltAndEraseStorage()
        settle()
        server.isReachable = true
        // An answer that comes while the SDK halts can store settings, or open the storage again with what it held.
        // A run that sends nothing ends without this.
        let config = plainConfig()
        config.manualSessionHandling = true
        config.disableHealthCheck = true
        config.disableSDKBehaviorSettingsUpdates = true
        sdk.start(with: config)
        TestUtils.drainMainQueue()
        // the count of automatic crashes stays in the queue file, also when halt clears the storage
        _ = CountlyPersistency.sharedInstance().takeAutomaticCrashReportCount()
        haltAndEraseStorage()
        server.settle(with: urlSessionConfiguration)
        server.forgetReceived()
    }

    /// Halts the SDK and erases the request queue it stored.
    private func haltAndEraseStorage() {
        let file = queueFile
        sdk.halt(true)
        backgroundSaves.wait()
        if let file = file { try? FileManager.default.removeItem(at: file) }
    }

    /// Halts the SDK as an app that is closed, which keeps what is stored. The queue is stored once more in the end,
    /// because a late save can have stored an older one.
    func haltAndKeepStorage() {
        let persistency = CountlyPersistency.sharedInstance()
        sdk.halt(false)
        backgroundSaves.wait()
        persistency?.saveToFileSync()
    }

    /// Counts the saves that the SDK does on another thread, so that a test can wait for them. Returns a block that
    /// ends this.
    private func trackBackgroundSaves() throws -> () -> Void {
        let method = try XCTUnwrap(
            class_getInstanceMethod(CountlyPersistency.self, #selector(CountlyPersistency.saveToFile)))
        let save: @convention(block) (CountlyPersistency) -> Void = { [backgroundSaves] persistency in
            DispatchQueue.global().async(group: backgroundSaves) { persistency.saveToFileSync() }
        }
        let original = method_setImplementation(method, imp_implementationWithBlock(save))
        return { method_setImplementation(method, original) }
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
        eraseEverything()
        server.answerSettings(ServerConfigBuilder())
    }

    /// Ends the run as an app that is closed, which keeps what is stored, and starts the next one.
    func startAgain(with config: CountlyConfig) {
        haltAndKeepStorage()
        TestUtils.drainMainQueue()
        sdk.start(with: config)
    }

    /// Stores what an app without the option records in a run whose requests fail, and its behavior settings, and ends
    /// that run.
    func leaveRequestsOfAnEarlierRun(_ errors: [String]) {
        server.isReachable = false
        let config = plainConfig()
        config.manualSessionHandling = true
        sdk.start(with: config)
        errors.forEach(recordError)
        waitForSettings(ServerConfigBuilder())
        haltAndKeepStorage()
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
        "apm", "attribution", "clicks", "content", "crashes", "events", "feedback", "location", "metrics", "push",
        "remote-config", "session-replay", "sessions", "users", "views"
    ]

    /// The requests in the queue file, as a run that starts now would find them.
    func storedRequests() -> [[String: Any]] {
        backgroundSaves.wait()
        CountlyPersistency.sharedInstance().saveToFileSync()
        guard let requests = requests(in: queueFile) else { return [["unreadable": ""]] }
        return requests.map { TestUtils.parseQueryString($0) }
    }

    /// The file with the request queue, which only a running SDK tells.
    private var queueFile: URL? {
        let persistency = CountlyPersistency.sharedInstance() as CountlyPersistency?
        return persistency?.perform(NSSelectorFromString("storageFileURL"))?.takeUnretainedValue() as? URL
    }

    /// The requests in a queue file, or nil for a file that is not there.
    private func requests(in file: URL?) -> [String]? {
        let classes = [NSDictionary.self, NSArray.self, NSString.self, NSNumber.self]
        guard let file = file, let data = try? Data(contentsOf: file),
            let stored = try? NSKeyedUnarchiver.unarchivedObject(ofClasses: classes, from: data) as? [String: Any]
        else { return nil }
        return stored["kCountlyQueuedRequestsPersistencyKey"] as? [String]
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
        "kCountlyIsCustomDeviceIDKey", "kCountlyServerConfigPersistencyKey", "kCountlyStoredDeviceIDKey"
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
