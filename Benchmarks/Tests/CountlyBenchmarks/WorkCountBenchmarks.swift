import Countly
import Foundation
import ObjectiveC
import XCTest

/// How much work each SDK scenario does: how often it writes the request queue to storage, how many bytes those
/// writes rewrite, and the requests it queues and sends. The counts are exact, so CI compares them with the base
/// branch once instead of in rounds, and checks that every round gives the same counts.
///
/// Bytes are those of the request text, percent-encoding undone and each run of digits counted as one byte, so
/// timestamps, durations and the hour do not move them; generated event and view IDs are replaced with fixed-width
/// ones while a scenario runs. Each scenario prints one `COUNTLY_WORK {json}` line.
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

    /// startWithConfig on an empty store.
    func testStart() {
        quiesce()
        WorkCounter.shared.reset()
        Countly.sharedInstance().start(with: Bench.config())
        report("start")
    }

    /// 100 events with three segmentation keys: the default threshold sends them as one request.
    func testRecordEvent() {
        startQuietly()
        for _ in 0..<100 {
            Countly.sharedInstance().recordEvent("benchmark_event", segmentation: ["plan": "gold", "screen": "home", "variant": "b"], count: 1, sum: 0)
        }
        report("recordEvent_x100")
    }

    /// 50 views started and stopped.
    func testViews() {
        startQuietly()
        for _ in 0..<50 {
            let id = Countly.sharedInstance().views().startView("BenchmarkScreen")
            Countly.sharedInstance().views().stopView(withID: id)
        }
        report("view_start_stop_x50")
    }

    /// 10 user profile saves, each sent before the next one.
    func testUserProfileSave() {
        startQuietly()
        for visit in 0..<10 {
            Countly.sharedInstance().userProfile().setProperties(["tier": "gold", "visits": visit])
            Countly.sharedInstance().userProfile().save()
            quiesce()
        }
        report("user_profile_save_x10")
    }

    /// A manual session begun, updated and ended.
    func testSession() {
        startQuietly()
        Countly.sharedInstance().beginSession()
        quiesce()
        Countly.sharedInstance().updateSession()
        quiesce()
        Countly.sharedInstance().endSession()
        report("session")
    }

    /// 100 requests queued while offline, then sent: every request sent rewrites the queue that is left.
    func testQueueDrain() {
        startQuietly()
        LocalNetwork.isOffline = true
        for request in 0..<100 {
            Countly.sharedInstance().addDirectRequest(["benchmark": "queued", "index": "\(request)"])
        }
        quiesce()
        LocalNetwork.isOffline = false
        WorkCounter.shared.reset()
        Countly.sharedInstance().attemptToSendStoredRequests()
        report("queue_drain_x100")
    }

    /// Starts the SDK, waits until its start has settled, and counts from there.
    private func startQuietly() {
        Countly.sharedInstance().start(with: Bench.config())
        quiesce()
        WorkCounter.shared.reset()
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
                    self.lock.withLock { self.requestsQueued += 1 }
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

    /// Counts one request reaching the network, with the bytes of its query and body.
    func countSent(_ request: URLRequest) {
        var text = request.url?.query ?? ""
        if let body = request.httpBody ?? request.httpBodyStream.map(WorkCounter.read) {
            text += String(decoding: body, as: UTF8.self)
        }
        let bytes = WorkCounter.normalizedBytes(text)
        lock.withLock {
            requestsSent += 1
            requestBytes += bytes
        }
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

    /// The bytes of request text with percent-encoding undone and each run of digits counted as one byte.
    static func normalizedBytes(_ text: String) -> Int {
        var count = 0
        var inDigits = false
        for byte in (text.removingPercentEncoding ?? text).utf8 {
            let digit = byte >= 0x30 && byte <= 0x39
            if !(digit && inDigits) {
                count += 1
            }
            inDigits = digit
        }
        return count
    }

    /// Reads a request body stream to its end.
    private static func read(_ stream: InputStream) -> Data {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 16_384)
        stream.open()
        defer { stream.close() }
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: buffer.count)
            if read <= 0 { break }
            data.append(buffer, count: read)
        }
        return data
    }
}
