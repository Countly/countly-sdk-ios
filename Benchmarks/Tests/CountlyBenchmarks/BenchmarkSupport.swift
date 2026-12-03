import Countly
import Darwin
import Foundation
import ObjectiveC

/// Answers every request the SDK sends at once, with a success, or with a lost connection while `isOffline` is set,
/// so no measurement waits on a network. The work counts read each request through `onRequest`.
final class LocalNetwork: URLProtocol {
    private static let lock = NSLock()
    private static var offline = false
    private static var unanswered = 0
    private static var observer: ((URLRequest) -> Void)?

    /// Called with each request before it is answered.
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

    override class func canInit(with request: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        LocalNetwork.lock.withLock { LocalNetwork.unanswered += 1 }
        LocalNetwork.onRequest?(request)
        if LocalNetwork.isOffline {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
        } else {
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data("{\"result\":\"Success\"}".utf8))
            client?.urlProtocolDidFinishLoading(self)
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

    /// Runs the main run loop for the given time, so the work the SDK queued goes on.
    static func settle(_ seconds: TimeInterval) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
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
