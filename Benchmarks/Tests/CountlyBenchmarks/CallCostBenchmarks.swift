import Countly
import Darwin
import XCTest

/// What public SDK calls cost the app thread that makes them and the whole process, called as an app calls them.
///
/// Each benchmark runs its body `BENCH_ITERATIONS` times (10 by default; CI drops the first as warm-up) and prints one
/// `COUNTLY_BENCH {json}` line per iteration: the calling thread's instructions and wall time across the body, and the
/// whole process's instructions across the body plus a short settle, so work the SDK hands to its queues is counted too.
final class CallCostBenchmarks: XCTestCase {
    private let iterations = Int(ProcessInfo.processInfo.environment["BENCH_ITERATIONS"] ?? "") ?? 10

    override func setUp() {
        LocalNetwork.isOffline = false
        Countly.sharedInstance().halt(true)
    }

    override func tearDown() {
        LocalNetwork.isOffline = false
        Countly.sharedInstance().halt(true)
    }

    /// Runs `body` once per iteration between `prepare` and `cleanup`, both untimed, and prints what each iteration cost.
    /// `callingThread` is false for a body that waits, whose own thread's instructions would only measure the wait.
    private func bench(_ name: String, callingThread: Bool = true, prepare: () -> Void = {}, cleanup: () -> Void = {}, body: () -> Void) {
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
            var fields: [String: Any] = ["bench": name, "iteration": iteration, "time_ms": Double(clock1 - clock0) / 1e6]
            if callingThread, let thread0, let thread1 { fields["instructions"] = thread1 - thread0 }
            if let process0, let process1 { fields["all_thread_instructions"] = process1 - process0 }
            Bench.emit("COUNTLY_BENCH", fields)
        }
    }

    /// startWithConfig on an empty store: what the SDK adds to the app's launch.
    func testStart() {
        bench("start", prepare: { Countly.sharedInstance().halt(true) }) {
            Countly.sharedInstance().start(with: Bench.config())
        }
    }

    /// 500 events with three segmentation keys, flushed to the request queue five times on the default threshold of 100.
    func testRecordEvent() {
        Countly.sharedInstance().start(with: Bench.config())
        Bench.settle(0.3)
        let segmentation = ["plan": "gold", "screen": "home", "variant": "b"]
        bench("recordEvent_x500", cleanup: { Countly.sharedInstance().flushQueues() }) {
            for _ in 0..<500 {
                Countly.sharedInstance().recordEvent("benchmark_event", segmentation: segmentation, count: 1, sum: 0)
            }
        }
    }

    /// 100 views started and stopped, the calls each screen change makes.
    func testViews() {
        Countly.sharedInstance().start(with: Bench.config())
        Bench.settle(0.3)
        bench("view_start_stop_x100", cleanup: { Countly.sharedInstance().flushQueues() }) {
            for _ in 0..<100 {
                let id = Countly.sharedInstance().views().startView("BenchmarkScreen")
                Countly.sharedInstance().views().stopView(withID: id)
            }
        }
    }

    /// 50 user profile saves with custom properties, each of which queues a request.
    func testUserProfileSave() {
        Countly.sharedInstance().start(with: Bench.config())
        Bench.settle(0.3)
        bench("user_profile_save_x50", cleanup: { Countly.sharedInstance().flushQueues() }) {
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
        bench("queue_drain_x100", callingThread: false, prepare: {
            LocalNetwork.isOffline = true
            for request in 0..<100 {
                Countly.sharedInstance().addDirectRequest(["benchmark": "queued", "index": "\(request)"])
            }
            Bench.settle(0.2)
            LocalNetwork.isOffline = false
        }, cleanup: { Countly.sharedInstance().flushQueues() }) {
            Countly.sharedInstance().attemptToSendStoredRequests()
            let deadline = Date().addingTimeInterval(30)
            while !Bench.queuedRequests.isEmpty && Date() < deadline {
                usleep(1000)
            }
        }
    }
}
