import Countly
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
}
