import Countly
import CoreLocation
import Darwin
import XCTest

/// What public SDK calls cost the app thread that makes them and the whole process, called as an app calls them.
///
/// Each benchmark runs its body `BENCH_ITERATIONS` times (10 by default; CI drops the first as warm-up) and prints one
/// `COUNTLY_BENCH {json}` line per iteration, per call: the calling thread's wall time and instructions across the body,
/// and the whole process's instructions across the body plus a short settle, so work the SDK hands to its queues is
/// counted too. The benchmark names are the ones every Countly SDK uses.
final class CallCostBenchmarks: XCTestCase {
    private let iterations = Int(ProcessInfo.processInfo.environment["BENCH_ITERATIONS"] ?? "") ?? 10
    private let fullQueue = 1000

    override func setUp() {
        XCTAssertTrue(Bench.uiKitLoaded)
        LocalNetwork.isOffline = false
        Countly.sharedInstance().halt(true)
    }

    override func tearDown() {
        LocalNetwork.isOffline = false
        Countly.sharedInstance().halt(true)
    }

    /// Runs `body`, which makes `calls` calls, once per iteration between `prepare` and `cleanup`, both untimed, and
    /// prints what one call cost. Then runs it once more counting the calling thread's allocations, apart from the
    /// timed iterations because the counting hook slows every allocation. `callingThread` is false for a body that
    /// waits, whose own thread's instructions and allocations would only measure the wait.
    private func bench(_ name: String, calls: Int, callingThread: Bool = true, prepare: () -> Void = {}, cleanup: () -> Void = {}, body: () -> Void) {
        for iteration in 0..<iterations {
            prepare()
            Bench.settle(0.05)
            let process0 = Counters.processInstructions()
            let clock0 = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
            let thread0 = Counters.threadInstructions()
            body()
            let thread1 = Counters.threadInstructions()
            let clock1 = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
            Bench.settle(0.3)
            let process1 = Counters.processInstructions()
            cleanup()
            let perCall = { (total: UInt64) in Double(total) / Double(calls) }
            var fields: [String: Any] = ["bench": name, "iteration": iteration, "time_ns": perCall(clock1 - clock0)]
            if callingThread, let thread0, let thread1 { fields["instructions"] = perCall(thread1 - thread0) }
            if let process0, let process1 { fields["all_thread_instructions"] = perCall(process1 - process0) }
            Bench.emit("COUNTLY_BENCH", fields)
        }
        guard callingThread else { return }
        prepare()
        Bench.settle(0.05)
        let counting = Allocations.start()
        body()
        let allocations = Allocations.stop()
        Bench.settle(0.3)
        cleanup()
        if counting {
            Bench.emit("COUNTLY_BENCH", ["bench": name, "iteration": iterations, "allocations": Double(allocations) / Double(calls)])
        }
    }

    /// Queues `count` requests while offline, so they wait in the queue.
    private func queueWhileOffline(_ count: Int) {
        LocalNetwork.isOffline = true
        for request in 0..<count {
            Countly.sharedInstance().addDirectRequest(["benchmark": "queued", "index": "\(request)"])
        }
        Bench.settle(0.2)
    }

    /// startWithConfig on an empty store: what the SDK adds to the app's launch.
    func testInit() {
        bench("init", calls: 1, prepare: { Countly.sharedInstance().halt(true) }) {
            Countly.sharedInstance().start(with: Bench.config())
        }
    }

    /// startWithConfig with 1000 requests stored by an earlier run that was offline; they stay offline while measured.
    func testInitWithFullQueue() {
        bench("initWithFullQueue", calls: 1, prepare: {
            Countly.sharedInstance().halt(true)
            Countly.sharedInstance().start(with: Bench.config())
            queueWhileOffline(fullQueue)
            Countly.sharedInstance().halt(false)
        }, cleanup: { LocalNetwork.isOffline = false }) {
            Countly.sharedInstance().start(with: Bench.config())
        }
    }

    /// 500 events with three segmentation keys, flushed to the request queue five times on the default threshold of 100.
    func testRecordEvent() {
        Countly.sharedInstance().start(with: Bench.config())
        Bench.settle(0.3)
        let segmentation = ["plan": "gold", "screen": "home", "variant": "b"]
        bench("recordEvent", calls: 500, cleanup: { Countly.sharedInstance().flushQueues() }) {
            for _ in 0..<500 {
                Countly.sharedInstance().recordEvent("benchmark_event", segmentation: segmentation, count: 1, sum: 0)
            }
        }
    }

    /// 100 views started and stopped, the calls each screen change makes.
    func testStartAndStopView() {
        Countly.sharedInstance().start(with: Bench.config())
        Bench.settle(0.3)
        bench("startAndStopView", calls: 100, cleanup: { Countly.sharedInstance().flushQueues() }) {
            for _ in 0..<100 {
                let id = Countly.sharedInstance().views().startView("BenchmarkScreen")
                Countly.sharedInstance().views().stopView(withID: id)
            }
        }
    }

    /// 100 requests added to a queue that already holds the 1000 the SDK keeps at most, while offline.
    func testAddRequestToFullQueue() {
        Countly.sharedInstance().start(with: Bench.config())
        Bench.settle(0.3)
        queueWhileOffline(fullQueue)
        bench("addRequestToFullQueue", calls: 100) {
            for request in 0..<100 {
                Countly.sharedInstance().addDirectRequest(["benchmark": "added", "index": "\(request)"])
            }
        }
    }

    /// One tick of the SDK's session timer with 10 events waiting to be sent.
    func testTimerTick() {
        Countly.sharedInstance().start(with: Bench.config())
        Bench.settle(0.3)
        let tick = NSSelectorFromString("onTimer:")
        bench("timerTick", calls: 1, prepare: {
            for _ in 0..<10 {
                Countly.sharedInstance().recordEvent("benchmark_event")
            }
        }) {
            _ = Countly.sharedInstance().perform(tick, with: nil)
        }
    }

    /// 50 user profile saves with custom properties, each of which queues a request.
    func testUserProfileSave() {
        Countly.sharedInstance().start(with: Bench.config())
        Bench.settle(0.3)
        bench("userProfileSave", calls: 50, cleanup: { Countly.sharedInstance().flushQueues() }) {
            for visit in 0..<50 {
                Countly.sharedInstance().userProfile().setProperties(["tier": "gold", "visits": visit])
                Countly.sharedInstance().userProfile().save()
            }
        }
    }

    /// 100 requests queued while offline, sent once the connection is back: each one sent rewrites the stored queue.
    func testQueueDrain() {
        Countly.sharedInstance().start(with: Bench.config())
        Bench.settle(0.3)
        bench("queueDrain", calls: 100, callingThread: false, prepare: {
            queueWhileOffline(100)
            LocalNetwork.isOffline = false
        }, cleanup: { Countly.sharedInstance().flushQueues() }) {
            Countly.sharedInstance().attemptToSendStoredRequests()
            let deadline = Date().addingTimeInterval(30)
            while !Bench.queuedRequests.isEmpty && Date() < deadline {
                usleep(1000)
            }
        }
    }

    /// 20 manual sessions begun, updated and ended.
    func testSessionBeginUpdateEnd() {
        Countly.sharedInstance().start(with: Bench.config())
        Bench.settle(0.3)
        bench("sessionBeginUpdateEnd", calls: 20) {
            for _ in 0..<20 {
                Countly.sharedInstance().beginSession()
                Countly.sharedInstance().updateSession()
                Countly.sharedInstance().endSession()
            }
        }
    }

    /// 20 device ID changes with a merge, each to a new ID.
    func testDeviceIdChangeWithMerge() {
        Countly.sharedInstance().start(with: Bench.config())
        Bench.settle(0.3)
        var change = 0
        bench("deviceIdChangeWithMerge", calls: 20) {
            for _ in 0..<20 {
                change += 1
                Countly.sharedInstance().changeDeviceID(withMerge: "benchmark-merged-\(change)")
            }
        }
    }

    /// 20 device ID changes without a merge, each to a new ID.
    func testDeviceIdChangeWithoutMerge() {
        Countly.sharedInstance().start(with: Bench.config())
        Bench.settle(0.3)
        var change = 0
        bench("deviceIdChangeWithoutMerge", calls: 20) {
            for _ in 0..<20 {
                change += 1
                Countly.sharedInstance().changeDeviceIDWithoutMerge("benchmark-new-\(change)")
            }
        }
    }

    /// Consent given for every feature at once, from none.
    func testConsentGiveAll() {
        let config = Bench.config()
        config.requiresConsent = true
        Countly.sharedInstance().start(with: config)
        Bench.settle(0.3)
        bench("consentGiveAll", calls: 1, prepare: { Countly.sharedInstance().cancelConsentForAllFeatures() }) {
            Countly.sharedInstance().giveAllConsents()
        }
    }

    /// Consent taken back for every feature at once, from all.
    func testConsentRemoveAll() {
        let config = Bench.config()
        config.requiresConsent = true
        Countly.sharedInstance().start(with: config)
        Bench.settle(0.3)
        bench("consentRemoveAll", calls: 1, prepare: { Countly.sharedInstance().giveAllConsents() }) {
            Countly.sharedInstance().cancelConsentForAllFeatures()
        }
    }

    /// 100 timed events started and ended with segmentation.
    func testRecordEventTimed() {
        Countly.sharedInstance().start(with: Bench.config())
        Bench.settle(0.3)
        let segmentation = ["plan": "gold", "screen": "home"]
        bench("recordEventTimed", calls: 100, cleanup: { Countly.sharedInstance().flushQueues() }) {
            for _ in 0..<100 {
                Countly.sharedInstance().startEvent("benchmark_timed")
                Countly.sharedInstance().endEvent("benchmark_timed", segmentation: segmentation, count: 1, sum: 0)
            }
        }
    }

    /// 20 handled exceptions recorded with segmentation, each with the stack trace and binary images the SDK collects.
    func testCrashRecordHandled() {
        Countly.sharedInstance().start(with: Bench.config())
        Bench.settle(0.3)
        let exception = NSException(name: NSExceptionName("BenchmarkException"), reason: "benchmark", userInfo: nil)
        bench("crashRecordHandled", calls: 20) {
            for _ in 0..<20 {
                Countly.sharedInstance().record(exception, isFatal: false, stackTrace: nil, segmentation: ["tier": "gold"])
            }
        }
    }

    /// 100 crash breadcrumbs.
    func testCrashAddBreadcrumb() {
        Countly.sharedInstance().start(with: Bench.config())
        Bench.settle(0.3)
        bench("crashAddBreadcrumb", calls: 100) {
            for crumb in 0..<100 {
                Countly.sharedInstance().recordCrashLog("benchmark breadcrumb \(crumb)")
            }
        }
    }

    /// 50 locations recorded with a city, a country and an IP address.
    func testLocationSet() {
        Countly.sharedInstance().start(with: Bench.config())
        Bench.settle(0.3)
        let location = CLLocationCoordinate2D(latitude: 41.0082, longitude: 28.9784)
        bench("locationSet", calls: 50) {
            for _ in 0..<50 {
                Countly.sharedInstance().recordLocation(location, city: "Istanbul", isoCountryCode: "TR", ip: "10.0.0.1")
            }
        }
    }

    /// One download of every remote config key, until its completion runs.
    func testRemoteConfigDownload() {
        Countly.sharedInstance().start(with: Bench.config())
        Bench.settle(0.3)
        bench("remoteConfigDownload", calls: 1, callingThread: false) {
            var done = false
            Countly.sharedInstance().remoteConfig().downloadKeys { _, _, _, _ in done = true }
            XCTAssertTrue(Bench.wait { done }, "the remote config download never completed")
        }
    }

    /// 500 reads of every remote config value, after a download.
    func testRemoteConfigGetValues() {
        Countly.sharedInstance().start(with: Bench.config())
        var done = false
        Countly.sharedInstance().remoteConfig().downloadKeys { _, _, _, _ in done = true }
        XCTAssertTrue(Bench.wait { done }, "the remote config download never completed")
        bench("remoteConfigGetValues", calls: 500) {
            for _ in 0..<500 {
                _ = Countly.sharedInstance().remoteConfig().getAllValues()
            }
        }
    }

    /// One fetch of the feedback widget list, until its completion runs.
    func testFeedbackGetWidgets() {
        Countly.sharedInstance().start(with: Bench.config())
        Bench.settle(0.3)
        bench("feedbackGetWidgets", calls: 1, callingThread: false) {
            var widgets = 0
            var done = false
            Countly.sharedInstance().feedback().getAvailableFeedbackWidgets { list, _ in
                widgets = list?.count ?? 0
                done = true
            }
            XCTAssertTrue(Bench.wait { done }, "the feedback widget list never arrived")
            XCTAssertEqual(widgets, 3)
        }
    }

    /// 50 rating widget results recorded.
    func testRatingRecord() {
        Countly.sharedInstance().start(with: Bench.config())
        Bench.settle(0.3)
        bench("ratingRecord", calls: 50, cleanup: { Countly.sharedInstance().flushQueues() }) {
            for _ in 0..<50 {
                Countly.sharedInstance().recordRatingWidget(withID: "benchmark-rating", rating: 4, email: nil, comment: "fine", userCanBeContacted: false)
            }
        }
    }

    /// The content zone entered until its content is fetched, which shows nothing, then exited.
    func testContentEnterZone() {
        Countly.sharedInstance().start(with: Bench.config())
        // the SDK fetches content only once 4 seconds have passed since launch
        Bench.settle(4.5)
        bench("contentEnterZone", calls: 1, callingThread: false) {
            let fetched = LocalNetwork.answered("content")
            Countly.sharedInstance().content().enterContentZone()
            XCTAssertTrue(Bench.wait { LocalNetwork.answered("content") > fetched }, "the content was never fetched")
            Countly.sharedInstance().content().exitContentZone()
        }
    }

    /// 100 custom traces started and ended with a metric.
    func testApmCustomTrace() {
        Countly.sharedInstance().start(with: Bench.config())
        Bench.settle(0.3)
        bench("apmCustomTrace", calls: 100) {
            for _ in 0..<100 {
                Countly.sharedInstance().startCustomTrace("benchmark_trace")
                Countly.sharedInstance().endCustomTrace("benchmark_trace", metrics: ["items": 3])
            }
        }
    }

    /// 100 network traces recorded.
    func testApmNetworkTrace() {
        Countly.sharedInstance().start(with: Bench.config())
        Bench.settle(0.3)
        bench("apmNetworkTrace", calls: 100) {
            for _ in 0..<100 {
                let now = Int64(Date().timeIntervalSince1970 * 1000)
                Countly.sharedInstance().recordNetworkTrace("/benchmark", requestPayloadSize: 120, responsePayloadSize: 2048, responseStatusCode: 200, startTime: now - 80, endTime: now)
            }
        }
    }

    /// 20 direct attributions of a Countly campaign.
    func testAttributionDirect() {
        Countly.sharedInstance().start(with: Bench.config())
        Bench.settle(0.3)
        bench("attributionDirect", calls: 20) {
            for _ in 0..<20 {
                Countly.sharedInstance().recordDirectAttribution(withCampaignType: "countly", andCampaignData: #"{"cid":"benchmark-campaign","cly_uid":"benchmark-user"}"#)
            }
        }
    }

    /// 20 indirect attributions with an advertising ID.
    func testAttributionIndirect() {
        Countly.sharedInstance().start(with: Bench.config())
        Bench.settle(0.3)
        bench("attributionIndirect", calls: 20) {
            for _ in 0..<20 {
                Countly.sharedInstance().recordIndirectAttribution(["idfa": "00000000-0000-0000-0000-000000000001"])
            }
        }
    }

    /// 20 push tokens handed to the SDK and sent, as after each registration.
    func testPushToken() {
        Countly.sharedInstance().start(with: Bench.config())
        Bench.settle(0.3)
        bench("pushToken", calls: 20) {
            for token in 0..<20 {
                Push.setToken(String(format: "%064x", token))
                Countly.sharedInstance().recordPushNotificationToken()
            }
        }
    }

    /// 50 push notification actions recorded.
    func testPushAction() {
        Countly.sharedInstance().start(with: Bench.config())
        Bench.settle(0.3)
        let notification: [String: Any] = ["c": ["i": "benchmark-notification"]]
        bench("pushAction", calls: 50, cleanup: { Countly.sharedInstance().flushQueues() }) {
            for button in 0..<50 {
                Countly.sharedInstance().recordAction(forNotification: notification, clickedButtonIndex: button % 3)
            }
        }
    }

    /// 100 requests added to the queue directly.
    func testDirectRequest() {
        Countly.sharedInstance().start(with: Bench.config())
        Bench.settle(0.3)
        bench("directRequest", calls: 100, cleanup: { Countly.sharedInstance().flushQueues() }) {
            for request in 0..<100 {
                Countly.sharedInstance().addDirectRequest(["benchmark": "direct", "index": "\(request)"])
            }
        }
    }
}
