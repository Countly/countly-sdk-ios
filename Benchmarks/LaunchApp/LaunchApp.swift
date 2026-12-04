import Darwin
import UIKit
#if WITH_SDK
import CoreLocation
import Countly

/// Answers every request the SDK sends at once, so a launch never waits on a network: with what a server answers
/// (`ServerAnswers`), or, in the build that launches with a full queue, with a lost connection, so the stored requests
/// stay stored.
final class LocalNetwork: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        #if FULL_QUEUE
        client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
        #else
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: ServerAnswers.body(for: request))
        client?.urlProtocolDidFinishLoading(self)
        #endif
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

    /// The memory this process holds now, in KB: its footprint, which is what the system counts against an app, and its
    /// resident size.
    static func memory() -> (footprint: Double, resident: Double)? {
        var vm = task_vm_info_data_t()
        var vmCount = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let vmStatus = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(vmCount)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &vmCount) }
        }
        var basic = mach_task_basic_info()
        var basicCount = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<integer_t>.size)
        let basicStatus = withUnsafeMutablePointer(to: &basic) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(basicCount)) { task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &basicCount) }
        }
        guard vmStatus == KERN_SUCCESS, basicStatus == KERN_SUCCESS else { return nil }
        return (Double(vm.phys_footprint) / 1024, Double(basic.resident_size) / 1024)
    }

    /// What startWithConfig cost on the main thread, when this build starts the SDK.
    static var sdkInit: [String: Any] = [:]

    /// The name the CI scripts give this build's launches.
    #if FULL_QUEUE
    static let scenario = "coldStartWithFullQueue"
    #else
    static let scenario = "coldStart"
    #endif

    /// Prints the launch's result line in the format the CI scripts collect, then ends the process. The build that
    /// launches with a full queue first stores 1000 requests again, as after a long time offline, for its next launch.
    static func report() {
        var coldStart: [String: Any] = ["bench": scenario, "iteration": 1, "timeToInitialDisplay_ms": millisecondsSinceProcessStart()]
        if let instructions = processInstructions() { coldStart["instructions"] = instructions }
        if let memory = memory() {
            coldStart["memoryFootprintLast_kb"] = memory.footprint
            coldStart["residentSizeLast_kb"] = memory.resident
        }
        coldStart.merge(sdkInit) { current, _ in current }
        let data = try! JSONSerialization.data(withJSONObject: coldStart, options: [.sortedKeys])
        print("COUNTLY_BENCH \(String(decoding: data, as: UTF8.self))")
        fflush(stdout)
        #if FULL_QUEUE
        for request in 0..<1000 {
            Countly.sharedInstance().addDirectRequest(["launch": "offline", "index": "\(request)"])
        }
        Countly.sharedInstance().halt(false)
        #endif
        exit(0)
    }
}

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    /// Starts the SDK where an app usually does, with every feature that runs without showing anything turned on, when
    /// this build includes it.
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        #if WITH_SDK
        let config = CountlyConfig()
        config.appKey = "launch-benchmark-app-key"
        config.host = "https://benchmark.invalid"
        config.deviceID = "launch-benchmark-device"
        config.features = [CLYFeature.crashReporting, CLYFeature.pushNotifications]
        config.enableAutomaticViewTracking = true
        config.enableRemoteConfigAutomaticTriggers = true
        // the SDK records the app start time only once the app says it has loaded
        config.apm().enableAppStartTimeTracking = true
        config.apm().enableManualAppLoadedTrigger = true
        config.apm().enableForegroundBackgroundTracking = true
        config.location = CLLocationCoordinate2D(latitude: 41.0082, longitude: 28.9784)
        config.city = "Istanbul"
        config.isoCountryCode = "TR"
        config.ip = "10.0.0.1"
        config.campaignType = "countly"
        config.campaignData = #"{"cid":"launch-campaign","cly_uid":"launch-user"}"#
        config.indirectAttribution = ["idfa": "00000000-0000-0000-0000-000000000001"]
        let session = URLSessionConfiguration.ephemeral
        session.protocolClasses = [LocalNetwork.self]
        config.urlSessionConfiguration = session
        let clock0 = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        let thread0 = Launch.threadInstructions()
        Countly.sharedInstance().start(with: config)
        let thread1 = Launch.threadInstructions()
        let clock1 = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        Launch.sdkInit = ["sdkInit_ms": Double(clock1 - clock0) / 1e6]
        if let thread0, let thread1 { Launch.sdkInit["sdkInitInstructions"] = thread1 - thread0 }
        Countly.sharedInstance().content().enterContentZone()
        Countly.sharedInstance().feedback().getAvailableFeedbackWidgets { _, _ in }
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

    /// Tells the SDK the app has loaded, as an app that tracks its start time does, then reports on the main queue's
    /// next turn, once the first frame is committed.
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        #if WITH_SDK
        Countly.sharedInstance().appLoadingFinished()
        #endif
        DispatchQueue.main.async { Launch.report() }
    }
}
