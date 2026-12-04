import Countly
import Darwin
import Foundation
import ObjectiveC
import UIKit

/// Answers every request the SDK sends at once, with what a server answers (`ServerAnswers`), or with a lost connection
/// while `isOffline` is set, so no measurement waits on a network. The work counts read each request it delivers through
/// `onRequest`.
final class LocalNetwork: URLProtocol {
    private static let lock = NSLock()
    private static var offline = false
    private static var unanswered = 0
    private static var answeredKinds: [String: Int] = [:]
    private static var observer: ((URLRequest) -> Void)?

    /// Called with each request it answers with a success, before answering.
    static var onRequest: ((URLRequest) -> Void)? {
        get { lock.withLock { observer } }
        set { lock.withLock { observer = newValue } }
    }

    /// Whether requests fail as if the device had no connection.
    static var isOffline: Bool {
        get { lock.withLock { offline } }
        set { lock.withLock { offline = newValue } }
    }

    /// Requests started and not answered yet.
    static var pendingCount: Int {
        lock.withLock { unanswered }
    }

    /// How many requests of a kind (`ServerAnswers.kind(of:)`) were answered with a success so far.
    static func answered(_ kind: String) -> Int {
        lock.withLock { answeredKinds[kind, default: 0] }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        LocalNetwork.lock.withLock { LocalNetwork.unanswered += 1 }
        if LocalNetwork.isOffline {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
        } else {
            LocalNetwork.onRequest?(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: ServerAnswers.body(for: request))
            client?.urlProtocolDidFinishLoading(self)
            let kind = ServerAnswers.kind(of: request)
            LocalNetwork.lock.withLock { LocalNetwork.answeredKinds[kind, default: 0] += 1 }
        }
        LocalNetwork.lock.withLock { LocalNetwork.unanswered -= 1 }
    }

    override func stopLoading() {}
}

/// Reads the CPU's own counters: the instructions the calling thread retired, and those the whole process retired.
///
/// Both functions are looked up at run time; where the kernel does not count instructions, as on some virtual
/// machines, they answer nil and only the clock is reported.
enum Counters {
    private typealias ThreadSelfCounts = @convention(c) (Int32, UnsafeMutableRawPointer, Int) -> Int32
    private typealias ProcPidRusage = @convention(c) (Int32, Int32, UnsafeMutableRawPointer) -> Int32
    private static let rtldDefault = UnsafeMutableRawPointer(bitPattern: -2)
    private static let threadSelfCounts = dlsym(rtldDefault, "thread_selfcounts").map { unsafeBitCast($0, to: ThreadSelfCounts.self) }
    private static let procPidRusage = dlsym(rtldDefault, "proc_pid_rusage").map { unsafeBitCast($0, to: ProcPidRusage.self) }

    /// Instructions retired so far by the calling thread, or nil where the kernel does not count them.
    static func threadInstructions() -> UInt64? {
        guard let threadSelfCounts else { return nil }
        var counts: (UInt64, UInt64) = (0, 0)
        // 1 asks for instructions and cycles, in that order
        let status = withUnsafeMutableBytes(of: &counts) { threadSelfCounts(1, $0.baseAddress!, 16) }
        return status == 0 && counts.0 > 0 ? counts.0 : nil
    }

    /// Instructions retired so far by every thread of this process, or nil where the kernel does not count them.
    static func processInstructions() -> UInt64? {
        guard let procPidRusage else { return nil }
        var info = rusage_info_v4()
        let status = withUnsafeMutableBytes(of: &info) { procPidRusage(getpid(), RUSAGE_INFO_V4, $0.baseAddress!) }
        return status == 0 && info.ri_instructions > 0 ? info.ri_instructions : nil
    }
}

/// Counts the memory allocations one thread makes, through the allocator's logging hook (`malloc_logger`), which works
/// the same on any Mac, virtual machines included. Counting is on only between `start()` and `stop()`, because the hook
/// runs on every allocation of the process.
enum Allocations {
    private typealias Logger = @convention(c) (UInt32, UInt, UInt, UInt, UInt, UInt32) -> Void
    private static let hook = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "malloc_logger")?.assumingMemoryBound(to: Logger?.self)
    private static let counter: UnsafeMutablePointer<UInt64> = {
        let pointer = UnsafeMutablePointer<UInt64>.allocate(capacity: 1)
        pointer.initialize(to: 0)
        return pointer
    }()
    private static var counted = pthread_self()
    // 2 is MALLOC_LOG_TYPE_ALLOCATE: malloc, calloc and the new block of a realloc
    private static let logger: Logger = { type, _, _, _, _, _ in
        if type & 2 != 0 && pthread_equal(pthread_self(), Allocations.counted) != 0 {
            Allocations.counter.pointee += 1
        }
    }

    /// Whether a sanitizer's runtime is loaded: it brings its own allocator, which the hook must not be set beside.
    private static let sanitized: Bool = {
        let runtimes: [String] = ["__tsan_init", "__asan_init"]
        return runtimes.contains { dlsym(UnsafeMutableRawPointer(bitPattern: -2), $0) != nil }
    }()

    /// Starts counting the calling thread's allocations; false where the hook is missing or already in use, or a
    /// sanitizer runs.
    static func start() -> Bool {
        guard !sanitized, let hook, hook.pointee == nil else { return false }
        counted = pthread_self()
        counter.pointee = 0
        hook.pointee = logger
        return true
    }

    /// Stops counting and answers how many allocations the thread made since `start()`.
    static func stop() -> UInt64 {
        hook?.pointee = nil
        return counter.pointee
    }
}

/// What the benchmarks share: the SDK configuration, the SDK's queue, waiting, and the result lines.
enum Bench {
    /// A production-like configuration: logging off, manual sessions, every request answered by `LocalNetwork`.
    static func config() -> CountlyConfig {
        let config = CountlyConfig()
        config.appKey = "benchmark-app-key"
        config.host = "https://benchmark.invalid"
        config.deviceID = "benchmark-device"
        config.manualSessionHandling = true
        config.enableOrientationTracking = false
        let session = URLSessionConfiguration.ephemeral
        session.protocolClasses = [LocalNetwork.self]
        config.urlSessionConfiguration = session
        return config
    }

    /// Asks UIKit for the device's interface idiom once, which in a test process with no app loads the app's
    /// initialization context over a system connection that can take seconds; an app has it loaded before it starts
    /// the SDK, so the benchmarks load it before they measure.
    static let uiKitLoaded: Bool = {
        _ = UIDevice.current.userInterfaceIdiom
        return true
    }()

    /// Runs the main run loop for the given time, so the work the SDK queued goes on.
    static func settle(_ seconds: TimeInterval) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }

    /// Runs the main run loop until `done` answers true, so completions the SDK calls on the main queue can run, or
    /// until `timeout` passes; answers whether `done` came true.
    @discardableResult
    static func wait(timeout: TimeInterval = 30, until done: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !done() {
            if Date() >= deadline { return false }
            RunLoop.current.run(until: Date().addingTimeInterval(0.001))
        }
        return true
    }

    /// The SDK's request queue holder, which is not public, or nil while the SDK is not started.
    static var persistency: NSObject? {
        let type = NSClassFromString("CountlyPersistency") as? NSObject.Type
        return type?.perform(NSSelectorFromString("sharedInstance"))?.takeUnretainedValue() as? NSObject
    }

    /// The requests waiting in the SDK's queue, read under the lock the SDK changes it under.
    static var queuedRequests: [String] {
        guard let holder = persistency else { return [] }
        objc_sync_enter(holder)
        defer { objc_sync_exit(holder) }
        return holder.value(forKey: "queuedRequests") as? [String] ?? []
    }

    /// Prints one result line, `<tag> {json}` with sorted keys, for the CI scripts to collect.
    static func emit(_ tag: String, _ fields: [String: Any]) {
        let data = try! JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys])
        print("\(tag) \(String(decoding: data, as: UTF8.self))")
        fflush(stdout)
    }
}

/// The SDK's push module, which is not public.
enum Push {
    /// Hands the SDK a push token, as the system does after each registration for remote notifications, and lets it
    /// send the token without asking the notification center for the permission, which a test bundle cannot reach.
    static func setToken(_ token: String) {
        let type = NSClassFromString("CountlyPushNotifications") as? NSObject.Type
        let push = type?.perform(NSSelectorFromString("sharedInstance"))?.takeUnretainedValue() as? NSObject
        push?.setValue(true, forKey: "sendPushTokenAlways")
        push?.setValue(token, forKey: "token")
    }
}
