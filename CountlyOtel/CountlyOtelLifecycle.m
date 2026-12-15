// CountlyOtelLifecycle.m
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import "CountlyOtelLifecycle.h"
#import "CountlyOtelEncoding.h"
#import "CountlyOtelPipeline.h"
#import <sys/sysctl.h>

static NSString* const kCountlyOtelAppStartSpan = @"app_start";
#if (!TARGET_OS_OSX)
/// Seconds the last export may keep a process awake in the background.
static const NSTimeInterval kCountlyOtelBackgroundFlushTime = 25;
#endif
/// Seconds the last export may hold up the end of the process.
static const NSTimeInterval kCountlyOtelTerminationFlushTime = 1;
/// A start that took longer than this many seconds was not a start in front of the user.
static const uint64_t kCountlyOtelMaxAppStart = 60;
/// An app that becomes active later than this many seconds after telemetry started was launched in the background and opened afterwards.
static const uint64_t kCountlyOtelMaxActivation = 10;

/// When the system created the process, in nanoseconds since 1970, or 0 when it does not tell.
static uint64_t CLYOtelProcessStartTime(void)
{
    struct kinfo_proc info;
    size_t size = sizeof(info);
    int name[4] = {CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()};
    if (sysctl(name, 4, &info, &size, NULL, 0) != 0 || size == 0)
        return 0;

    struct timeval start = info.kp_proc.p_starttime;
    return (uint64_t)start.tv_sec * NSEC_PER_SEC + (uint64_t)start.tv_usec * NSEC_PER_USEC;
}

@implementation CountlyOtelLifecycle
{
    __weak CountlyOtelEngine* _engine;

    // belong to the main thread
    BOOL _isWaitingForAppStart;
    uint64_t _waitStart;
}

- (instancetype)initWithEngine:(CountlyOtelEngine *)engine
{
    if (self = [super init])
    {
        _engine = engine;

#if (TARGET_OS_IOS || TARGET_OS_VISION || TARGET_OS_TV)
        [self observe:UIApplicationDidEnterBackgroundNotification selector:@selector(flushInBackground)];
        [self observe:UIApplicationDidBecomeActiveNotification selector:@selector(appBecameActive)];
        [self observe:UIApplicationWillTerminateNotification selector:@selector(flushBeforeTermination)];
#endif
#if (TARGET_OS_IOS || TARGET_OS_VISION)
        // an app extension has no application, its host tells it when it goes to the background
        [self observe:NSExtensionHostDidEnterBackgroundNotification selector:@selector(flushInBackground)];
        [self observe:NSExtensionHostDidBecomeActiveNotification selector:@selector(appBecameActive)];
#endif
#if (TARGET_OS_WATCH)
        [self observe:WKApplicationDidEnterBackgroundNotification selector:@selector(flushInBackground)];
        [self observe:WKApplicationDidBecomeActiveNotification selector:@selector(appBecameActive)];
#endif
#if (TARGET_OS_OSX)
        [self observe:NSApplicationDidBecomeActiveNotification selector:@selector(appBecameActive)];
        [self observe:NSApplicationWillTerminateNotification selector:@selector(flushBeforeTermination)];
#endif

#if (TARGET_OS_IOS || TARGET_OS_VISION || TARGET_OS_TV)
        // a process the system started ahead of time did not start when the user opened the app
        BOOL isPrewarmed = [NSProcessInfo.processInfo.environment[@"ActivePrewarm"] isEqualToString:@"1"];
        if (engine.config.autoInstrument && engine.config.instrumentAppStart && !isPrewarmed)
        {
            CountlyRunOnMainThread(^{
                // before it is active for the first time, an app with scenes is in the background and one without them is inactive
                UIApplication* application = UIApplication.sharedApplication;
                self->_isWaitingForAppStart = application && application.applicationState != UIApplicationStateActive;
                self->_waitStart = CLYOtelMonotonicNow();
            });
        }
#endif
    }

    return self;
}

- (void)dealloc
{
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

- (void)invalidate
{
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

/// Calls a method on a notification.
- (void)observe:(NSNotificationName)name selector:(SEL)selector
{
    [NSNotificationCenter.defaultCenter addObserver:self selector:selector name:name object:nil];
}

/// Tries failed requests again and ends the measurement of the app start.
- (void)appBecameActive
{
    [_engine retryNow];
    // a start before that of the SDK had no consent to ask for yet
    (void)_engine.currentOwner;

    if (!_isWaitingForAppStart)
        return;

    _isWaitingForAppStart = NO;
    if (CLYOtelMonotonicNow() - _waitStart <= kCountlyOtelMaxActivation * NSEC_PER_SEC)
        [self recordAppStartFrom:CLYOtelProcessStartTime()];
}

- (void)recordAppStartFrom:(uint64_t)startTime
{
    uint64_t now = CLYOtelNow();
    if (startTime == 0 || startTime > now || now - startTime > kCountlyOtelMaxAppStart * NSEC_PER_SEC)
    {
        CLY_LOG_D(@"%s the app start is not recorded, its length is not plausible", __FUNCTION__);
        return;
    }

    CountlyOtelSpanOptions* options = CountlyOtelSpanOptions.new;
    options.startTimeMs = (long long)(startTime / NSEC_PER_MSEC);
    [[_engine startSpan:kCountlyOtelAppStartSpan options:options] end];
}

- (void)flushInBackground
{
    CountlyOtelEngine* engine = _engine;
    if (!engine)
        return;

    CLY_LOG_D(@"%s the app went to the background, sending the waiting telemetry", __FUNCTION__);
    dispatch_semaphore_t finished = dispatch_semaphore_create(0);
    [engine flushWithCompletion:^{ dispatch_semaphore_signal(finished); }];

#if (!TARGET_OS_OSX)
    // unlike a background task of the application, this works in app extensions and on watchOS too
    [NSProcessInfo.processInfo performExpiringActivityWithReason:@"ly.count.otel.flush" usingBlock:^(BOOL isExpired)
    {
        if (isExpired)
            dispatch_semaphore_signal(finished);
        else
            dispatch_semaphore_wait(finished, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kCountlyOtelBackgroundFlushTime * NSEC_PER_SEC)));
    }];
#endif
}

- (void)flushBeforeTermination
{
    CountlyOtelEngine* engine = _engine;
    if (!engine.currentOwner)
        return;

    CLY_LOG_D(@"%s the app terminates, sending the waiting telemetry", __FUNCTION__);
    dispatch_semaphore_t finished = dispatch_semaphore_create(0);
    [engine flushWithCompletion:^{ dispatch_semaphore_signal(finished); }];
    dispatch_semaphore_wait(finished, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kCountlyOtelTerminationFlushTime * NSEC_PER_SEC)));
}

@end
