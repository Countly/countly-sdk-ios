import Darwin
import UIKit
#if WITH_SDK
import Countly

/// Answers every request the SDK sends at once, so a launch never waits on a network.
final class LocalNetwork: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("{\"result\":\"Success\"}".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
#endif

/// The process's own counters, read once at the first frame.
enum Launch {
    private typealias ThreadSelfCounts = @convention(c) (Int32, UnsafeMutableRawPointer, Int) -> Int32
    private typealias ProcPidRusage = @convention(c) (Int32, Int32, UnsafeMutableRawPointer) -> Int32
    private static let rtldDefault = UnsafeMutableRawPointer(bitPattern: -2)
    private static let threadSelfCounts = dlsym(rtldDefault, "thread_selfcounts").map { unsafeBitCast($0, to: ThreadSelfCounts.self) }
    private static let procPidRusage = dlsym(rtldDefault, "proc_pid_rusage").map { unsafeBitCast($0, to: ProcPidRusage.self) }

    /// Milliseconds since the kernel created this process.
    static func millisecondsSinceProcessStart() -> Double {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        sysctl(&mib, 4, &info, &size, nil, 0)
        let start = info.kp_proc.p_un.__p_starttime
        var now = timeval()
        gettimeofday(&now, nil)
        return Double(now.tv_sec - start.tv_sec) * 1000 + Double(now.tv_usec - start.tv_usec) / 1000
    }

    /// Instructions the calling thread has retired, or nil where the kernel does not count them.
    static func threadInstructions() -> UInt64? {
        guard let threadSelfCounts else { return nil }
        var counts: (UInt64, UInt64) = (0, 0)
        let status = withUnsafeMutableBytes(of: &counts) { threadSelfCounts(1, $0.baseAddress!, 16) }
        return status == 0 && counts.0 > 0 ? counts.0 : nil
    }

    /// Instructions every thread of this process has retired since it started, or nil where they are not counted.
    static func processInstructions() -> UInt64? {
        guard let procPidRusage else { return nil }
        var info = rusage_info_v4()
        let status = withUnsafeMutableBytes(of: &info) { procPidRusage(getpid(), RUSAGE_INFO_V4, $0.baseAddress!) }
        return status == 0 && info.ri_instructions > 0 ? info.ri_instructions : nil
    }

    /// What startWithConfig cost on the main thread, when this build starts the SDK.
    static var sdkStart: [String: Any] = [:]

    /// Prints the launch's result lines in the format the CI scripts collect, then ends the process.
    static func report() {
        var launch: [String: Any] = ["bench": "launch", "iteration": 1, "time_ms": millisecondsSinceProcessStart()]
        if let instructions = processInstructions() { launch["all_thread_instructions"] = instructions }
        emit(launch)
        if !sdkStart.isEmpty { emit(sdkStart) }
        exit(0)
    }

    /// Prints one `COUNTLY_BENCH {json}` line.
    private static func emit(_ fields: [String: Any]) {
        let data = try! JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys])
        print("COUNTLY_BENCH \(String(decoding: data, as: UTF8.self))")
        fflush(stdout)
    }
}

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    /// Starts the SDK where an app usually does, when this build includes it.
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        #if WITH_SDK
        let config = CountlyConfig()
        config.appKey = "launch-benchmark-app-key"
        config.host = "https://benchmark.invalid"
        config.deviceID = "launch-benchmark-device"
        config.manualSessionHandling = true
        let session = URLSessionConfiguration.ephemeral
        session.protocolClasses = [LocalNetwork.self]
        config.urlSessionConfiguration = session
        let clock0 = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        let thread0 = Launch.threadInstructions()
        Countly.sharedInstance().start(with: config)
        let thread1 = Launch.threadInstructions()
        let clock1 = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        Launch.sdkStart = ["bench": "launch_sdk_start", "iteration": 1, "time_ms": Double(clock1 - clock0) / 1e6]
        if let thread0, let thread1 { Launch.sdkStart["instructions"] = thread1 - thread0 }
        #endif
        return true
    }

    /// Uses the one scene this app has.
    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        configuration.delegateClass = SceneDelegate.self
        return configuration
    }
}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    /// Shows the first screen.
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: windowScene)
        window.rootViewController = FirstScreen()
        window.makeKeyAndVisible()
        self.window = window
    }
}

final class FirstScreen: UIViewController {
    /// A screen with one label, about as light as an app's first screen gets.
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        let label = UILabel()
        label.text = "Launch benchmark"
        label.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: view.centerYAnchor),
        ])
    }

    /// Reports on the main queue's next turn after the screen appeared, once its first frame is committed.
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        DispatchQueue.main.async { Launch.report() }
    }
}
