import Countly
import Foundation
import ObjectiveC
import XCTest

/// How much work each SDK scenario does: how often it writes the request queue to storage, how many bytes those
/// writes rewrite, and the requests it queues and sends. The counts are exact, so CI compares them with the base
/// branch and checks that every round gives the same counts.
///
/// The scenarios are the request scenarios every Countly SDK runs (parity, views, crash, consent, device-id), which run
/// offline as in every SDK's request records: nothing is delivered, so their counts are what the calls cost to record
/// and queue. Two more run online, every request answered with a success: start, and queue_drain, which sends what
/// was queued offline. Each call settles before the next one is made, so the counts never depend on timing.
/// Request bytes are those of each request as it is queued; requests sent are those the server answered.
/// Bytes are those of the request text, percent-encoding undone and each run of digits, hexadecimal address or UUID
/// counted as one byte, so timestamps, durations and memory addresses do not move them; generated event and view IDs
/// are replaced with fixed-width ones while a scenario runs. Each scenario prints one `COUNTLY_WORK {json}` line.
final class WorkCountBenchmarks: XCTestCase {
    private var hooks: [(Method, IMP)] = []

    override func setUp() {
        LocalNetwork.isOffline = false
        Countly.sharedInstance().halt(true)
        WorkCounter.shared.install(into: &hooks)
        LocalNetwork.onRequest = { WorkCounter.shared.countSent($0) }
    }

    override func tearDown() {
        LocalNetwork.onRequest = nil
        LocalNetwork.isOffline = false
        Countly.sharedInstance().halt(true)
        hooks.forEach { method_setImplementation($0.0, $0.1) }
        hooks = []
    }

    /// A session with an event of every segmentation value type and a full user profile.
    func testParity() {
        let countly = startQuietly(offline: true)
        step { countly.beginSession() }
        step {
            countly.recordEvent("purchase", segmentation: WorkCountBenchmarks.paritySegmentation(), count: 2, sum: 9.99, duration: 5)
        }
        step {
            countly.userProfile().setProperties([
                "name": "John Doe", "username": "john_d", "email": "john@example.com", "organization": "Countly",
                "phone": "1234567890", "picture": "https://example.com/picture.jpg", "gender": "M", "byear": 1980,
                "tier": "gold", "age": 30,
            ])
            countly.userProfile().save()
        }
        // a session update reports elapsed seconds, so at least one has to pass for it to be sent
        Bench.settle(1.1)
        step { countly.updateSession() }
        countly.endSession()
        report("parity")
    }

    /// A session with two views, the first one stopped.
    func testViews() {
        let countly = startQuietly(offline: true)
        step { countly.beginSession() }
        step { countly.views().startView("Home", segmentation: ["source": "scenario"]) }
        step { countly.views().stopView(withName: "Home") }
        step { countly.views().startView("Settings") }
        countly.endSession()
        report("views")
    }

    /// A breadcrumb and a handled exception with segmentation.
    func testCrash() {
        let countly = startQuietly(offline: true)
        step { countly.recordCrashLog("breadcrumb one") }
        let exception = NSException(name: NSExceptionName("ParityCrash"), reason: "parity crash", userInfo: nil)
        countly.record(exception, isFatal: false, stackTrace: nil, segmentation: ["tier": "gold"])
        report("crash")
    }

    /// Consent given for sessions and events, then taken back for events.
    func testConsent() {
        let countly = startQuietly(offline: true) { $0.requiresConsent = true }
        step { countly.giveConsent(forFeatures: [.sessions, .events]) }
        step { countly.beginSession() }
        step { countly.recordEvent("consented") }
        step { countly.cancelConsent(forFeature: .events) }
        step { countly.recordEvent("not_consented") }
        countly.endSession()
        report("consent")
    }

    /// The device ID changed with a merge, then without one.
    func testDeviceID() {
        let countly = startQuietly(offline: true)
        step { countly.beginSession() }
        step { countly.changeDeviceID(withMerge: "parity-device-002") }
        step { countly.recordEvent("after_merge") }
        step { countly.changeDeviceIDWithoutMerge("parity-device-003") }
        step { countly.recordEvent("after_new_id") }
        countly.endSession()
        report("device-id")
    }

    /// startWithConfig on an empty store.
    func testStart() {
        quiesce()
        WorkCounter.shared.reset()
        Countly.sharedInstance().start(with: WorkCountBenchmarks.config())
        report("start")
    }

    /// 100 requests queued while offline, then sent: every request sent rewrites the queue that is left.
    func testQueueDrain() {
        let countly = startQuietly()
        LocalNetwork.isOffline = true
        for request in 0..<100 {
            countly.addDirectRequest(["benchmark": "queued", "index": "\(request)"])
        }
        quiesce()
        LocalNetwork.isOffline = false
        WorkCounter.shared.reset()
        countly.attemptToSendStoredRequests()
        report("queue_drain")
    }

    /// The configuration of the request scenarios: their app key, host and device ID, with `Bench.config()`'s network.
    private static func config(_ adjust: (CountlyConfig) -> Void = { _ in }) -> CountlyConfig {
        let config = Bench.config()
        config.appKey = "parity-app-key"
        config.host = "https://parity.example"
        config.deviceID = "parity-device-001"
        adjust(config)
        return config
    }

    /// The event segmentation of the parity scenario, with one value of every type.
    private static func paritySegmentation() -> [String: Any] {
        let maxInt = 2147483647
        return [
            "nar": "uto", "sasuke": maxInt, "sakura": false, "itachi": Double.greatestFiniteMagnitude,
            "kakaski": Double.leastNonzeroMagnitude, "hashirama": -maxInt, "tobi": ["obito": "uchiha", "zetsu": "white"],
            "stringList": ["value1", "value2", "value3"], "intList": [1, 2, 3], "doubleList": [1.1, 2.2, 3.3],
            "boolList": [true, false, true], "mixedList": ["value1", 2, 3.3, true] as [Any],
            "mapList": [["key1": "value1", "key2": 2], ["key1": "value2", "key2": 3], ["key1": "value3", "key2": 4]] as [[String: Any]],
        ]
    }

    /// Makes one scenario call, then waits until the SDK has sent what it queued.
    private func step(_ call: () -> Void) {
        call()
        quiesce()
    }

    /// Starts the SDK with the scenario configuration, offline or online, waits until its start has settled, and
    /// counts from there.
    @discardableResult
    private func startQuietly(offline: Bool = false, _ adjust: (CountlyConfig) -> Void = { _ in }) -> Countly {
        LocalNetwork.isOffline = offline
        Countly.sharedInstance().start(with: WorkCountBenchmarks.config(adjust))
        quiesce()
        WorkCounter.shared.reset()
        return Countly.sharedInstance()
    }

    /// Waits until the SDK has answered every request and finished every save it started, and nothing has moved for a
    /// quarter of a second.
    private func quiesce(timeout: TimeInterval = 30) {
        let deadline = Date().addingTimeInterval(timeout)
        var last = WorkCounter.shared.state()
        var stableSince = Date()
        while Date() < deadline {
            Bench.settle(0.02)
            let now = WorkCounter.shared.state()
            if now != last || !now.idle {
                last = now
                stableSince = Date()
            } else if Date().timeIntervalSince(stableSince) >= 0.25 {
                return
            }
        }
        XCTFail("the SDK was still busy after \(timeout) seconds: \(last)")
    }

    /// Waits for the scenario's work to finish and prints its counts.
    private func report(_ scenario: String) {
        quiesce()
        var fields = WorkCounter.shared.counts()
        fields["scenario"] = scenario
        Bench.emit("COUNTLY_WORK", fields)
    }
}

/// Counts the SDK's queue writes and requests through hooks on its private methods, installed for one test at a time.
final class WorkCounter {
    static let shared = WorkCounter()

    /// What `quiesce` watches: work under way, and totals that move while the SDK is busy.
    struct State: Equatable {
        var unansweredRequests: Int
        var savesStarted: Int
        var storageWrites: Int
        var requestsSent: Int
        var queueLength: Int

        /// Whether no request and no save is under way.
        var idle: Bool { unansweredRequests == 0 && savesStarted == 0 }
    }

    private let lock = NSLock()
    private var storageWrites = 0
    private var storageBytes = 0
    private var requestsQueued = 0
    private var requestsSent = 0
    private var requestBytes = 0
    private var savesStarted = 0
    private var generatedIDs = 0

    /// Puts the counting hooks in place and appends each replaced method and its original implementation to `hooks`.
    func install(into hooks: inout [(Method, IMP)]) {
        let persistency: AnyClass = NSClassFromString("CountlyPersistency")!
        let common: AnyClass = NSClassFromString("CountlyCommon")!

        typealias Void0 = @convention(c) (AnyObject, Selector) -> Void
        typealias Queue1 = @convention(c) (AnyObject, Selector, NSString) -> ObjCBool
        typealias String0 = @convention(c) (AnyObject, Selector) -> NSString

        // saveToFile writes on a background queue, so the queue it saves is read when the save is asked for
        hook(persistency, "saveToFile", into: &hooks) { (original: Void0, selector) in
            { (this: AnyObject) in
                self.saveRequested(asynchronous: true)
                original(this, selector)
            } as @convention(block) (AnyObject) -> Void
        }
        hook(persistency, "saveToFileSync", into: &hooks) { (original: Void0, selector) in
            { (this: AnyObject) in
                self.saveStarts()
                original(this, selector)
                self.lock.withLock { self.storageWrites += 1 }
            } as @convention(block) (AnyObject) -> Void
        }
        hook(persistency, "addToQueue:", into: &hooks) { (original: Queue1, selector) in
            { (this: AnyObject, request: NSString) -> ObjCBool in
                let added = original(this, selector, request)
                if added.boolValue {
                    let bytes = WorkCounter.normalizedBytes(request as String)
                    self.lock.withLock {
                        self.requestsQueued += 1
                        self.requestBytes += bytes
                    }
                }
                return added
            } as @convention(block) (AnyObject, NSString) -> ObjCBool
        }
        hook(common, "randomEventID", into: &hooks) { (_: String0, _) in
            { (_: AnyObject) -> NSString in
                let number = self.lock.withLock { () -> Int in
                    self.generatedIDs += 1
                    return self.generatedIDs
                }
                return String(format: "WorkCount%013d", number) as NSString
            } as @convention(block) (AnyObject) -> NSString
        }
    }

    /// Replaces one instance method with the block `make` builds from the original implementation.
    private func hook<Original>(_ type: AnyClass, _ name: String, into hooks: inout [(Method, IMP)], _ make: (Original, Selector) -> Any) {
        let selector = NSSelectorFromString(name)
        guard let method = class_getInstanceMethod(type, selector) else {
            fatalError("\(type) has no method \(name)")
        }
        let original = method_getImplementation(method)
        let block = make(unsafeBitCast(original, to: Original.self), selector)
        method_setImplementation(method, imp_implementationWithBlock(block))
        hooks.append((method, original))
    }

    /// A save was asked for: counts the bytes of the queue it will write, now for a background save.
    private func saveRequested(asynchronous: Bool) {
        let bytes = Bench.queuedRequests.reduce(0) { $0 + WorkCounter.normalizedBytes($1) }
        lock.withLock {
            storageBytes += bytes
            if asynchronous { savesStarted += 1 }
        }
    }

    /// A save is about to write: either one a background save asked for, or a direct one whose queue is read now.
    private func saveStarts() {
        let fromBackground = lock.withLock { () -> Bool in
            guard savesStarted > 0 else { return false }
            savesStarted -= 1
            return true
        }
        if !fromBackground {
            saveRequested(asynchronous: false)
        }
    }

    /// Counts one request the server answered with a success.
    func countSent(_ request: URLRequest) {
        lock.withLock { requestsSent += 1 }
    }

    /// Starts counting from zero.
    func reset() {
        lock.withLock {
            storageWrites = 0
            storageBytes = 0
            requestsQueued = 0
            requestsSent = 0
            requestBytes = 0
        }
    }

    /// The totals so far, in the result line's field names.
    func counts() -> [String: Any] {
        lock.withLock {
            ["storage_writes": storageWrites, "storage_bytes": storageBytes, "requests_queued": requestsQueued,
             "requests_sent": requestsSent, "request_bytes": requestBytes]
        }
    }

    /// What is under way and what has moved, for `quiesce`.
    func state() -> State {
        let queueLength = Bench.queuedRequests.count
        return lock.withLock {
            State(unansweredRequests: LocalNetwork.pendingCount, savesStarted: savesStarted, storageWrites: storageWrites,
                  requestsSent: requestsSent, queueLength: queueLength)
        }
    }

    /// Hexadecimal addresses and UUIDs, which change from run to run in crash reports.
    private static let volatile = try! NSRegularExpression(pattern: "0x[0-9A-Fa-f]+|[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}")

    /// The bytes of request text with percent-encoding undone and each run of digits, address or UUID counted as one byte.
    static func normalizedBytes(_ text: String) -> Int {
        let decoded = text.removingPercentEncoding ?? text
        let stable = volatile.stringByReplacingMatches(in: decoded, range: NSRange(decoded.startIndex..., in: decoded), withTemplate: "#")
        var count = 0
        var inDigits = false
        for byte in stable.utf8 {
            let digit = byte >= 0x30 && byte <= 0x39
            if !(digit && inDigits) {
                count += 1
            }
            inDigits = digit
        }
        return count
    }
}
