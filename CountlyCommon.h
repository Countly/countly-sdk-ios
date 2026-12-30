// CountlyCommon.h
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import <Foundation/Foundation.h>
#import "Countly.h"
#import "CountlyServerConfig.h"
#import "CountlyPersistency.h"
#import "CountlyConnectionManager.h"
#import "CountlyEvent.h"
#import "CountlyUserDetails.h"
#import "CountlyDeviceInfo.h"
#import "CountlyCrashReporter.h"
#import "CountlyConfig.h"
#import "CountlyViewTrackingInternal.h"
#import "CountlyFeedbacksInternal.h"
#import "CountlyFeedbackWidget.h"
#import "CountlyPushNotifications.h"
#import "CountlyNotificationService.h"
#import "CountlyConsentManager.h"
#import "CountlyLocationManager.h"
#import "CountlyRemoteConfigInternal.h"
#import "CountlyPerformanceMonitoring.h"
#import "CountlyRCData.h"
#import "CountlyViewData.h"
#import "CountlyRemoteConfig.h"
#import "CountlyViewTracking.h"
#import "Resettable.h"
#import "CountlyCrashData.h"
#import "CountlyContentBuilderInternal.h"
#import "CountlyExperimentalConfig.h"
#import "CountlyHealthTracker.h"
#import "CountlyConnectionTest.h"
#import "CountlyAgentSignals.h"
#import "CountlyRageClickTracker.h"

//NOTE: Error and Warning call through unconditionally, because CountlyInternalLog also increments the
//health tracker's error and warning counters, which must keep counting even when logging is disabled.
#define CLY_LOG_E(fmt, ...) CountlyInternalLog(CLYInternalLogLevelError, fmt, ##__VA_ARGS__)
#define CLY_LOG_W(fmt, ...) CountlyInternalLog(CLYInternalLogLevelWarning, fmt, ##__VA_ARGS__)

//NOTE: Info, Debug and Verbose are guarded so their arguments are not evaluated when nobody wants the line.
//Gated on 'wanted', not 'enabled': log gathering has to receive these lines while console logging is off.
#define CLY_LOG_I(fmt, ...) do { if (CountlyInternalLogIsWanted(CLYInternalLogLevelInfo)) CountlyInternalLog(CLYInternalLogLevelInfo, fmt, ##__VA_ARGS__); } while (0)
#define CLY_LOG_D(fmt, ...) do { if (CountlyInternalLogIsWanted(CLYInternalLogLevelDebug)) CountlyInternalLog(CLYInternalLogLevelDebug, fmt, ##__VA_ARGS__); } while (0)
#define CLY_LOG_V(fmt, ...) do { if (CountlyInternalLogIsWanted(CLYInternalLogLevelVerbose)) CountlyInternalLog(CLYInternalLogLevelVerbose, fmt, ##__VA_ARGS__); } while (0)

#if (TARGET_OS_IOS || TARGET_OS_VISION)
#import <UIKit/UIKit.h>
#import <WebKit/WebKit.h>
#endif

#if (TARGET_OS_WATCH)
#import <WatchKit/WatchKit.h>
#import "WatchConnectivity/WatchConnectivity.h"
#endif

#if (TARGET_OS_TV)
#import <UIKit/UIKit.h>
#endif

#import <objc/runtime.h>

NS_ASSUME_NONNULL_BEGIN

extern NSString* const kCountlyErrorDomain;

extern NSString* const kCountlyReservedEventOrientation;
extern NSString* const kCountlyReservedEventAction;
extern NSString* const kCountlyVisibility;

NS_ERROR_ENUM(kCountlyErrorDomain)
{
    CLYErrorFeedbackWidgetNotAvailable = 10001,
    CLYErrorFeedbackWidgetNotTargetedForDevice = 10002,
    CLYErrorRemoteConfigGeneralAPIError = 10011,
    CLYErrorFeedbacksGeneralAPIError = 10012,
    CLYErrorServerConfigGeneralAPIError = 10013,
    CLYErrorAgentsIgnored = 10014,
};

extern NSString* const kCountlySDKVersion;
extern NSString* const kCountlySDKName;

@interface CountlyCommon : NSObject <Resettable>

@property (nonatomic, copy) NSString* SDKVersion;
@property (nonatomic, copy) NSString* SDKName;

@property (nonatomic) BOOL hasStarted;
@property (nonatomic) BOOL hasFinishedInit;
@property (nonatomic) BOOL enableDebug;

@property (nonatomic) BOOL shouldIgnoreTrustCheck;
@property (nonatomic, weak) id <CountlyLoggerDelegate> loggerDelegate;
@property (nonatomic) CLYInternalLogLevel internalLogLevel;
@property (nonatomic) BOOL manualSessionHandling;
@property (nonatomic) BOOL enableManualSessionControlHybridMode;
@property (nonatomic) BOOL enableOrientationTracking;

@property (nonatomic) BOOL enableVisibiltyTracking;


@property (nonatomic) NSUInteger maxKeyLength;
@property (nonatomic) NSUInteger maxValueLength;
@property (nonatomic) NSUInteger maxValueLengthPicture;
@property (nonatomic) NSUInteger maxSegmentationValues;

/// Counts the device ID changes made without merge this run, so work started for one user can tell that it now belongs to another.
@property (atomic) NSUInteger deviceIDChangeWithoutMergeCount;
/// Counts the device ID changes made with merge this run. The server cancels the connection test it armed for a merged user.
@property (atomic) NSUInteger deviceIDMergeCount;

void CountlyInternalLog(CLYInternalLogLevel level, NSString *format, ...) NS_FORMAT_FUNCTION(2, 3);
/// YES when console output or the logger delegate would show a line of this level. Gate expensive dumps with this, it says nothing about log gathering.
BOOL CountlyInternalLogIsEnabled(CLYInternalLogLevel level);
/// YES when anything at all wants a line of this level: a developer facing sink, or the log gathering capture.
BOOL CountlyInternalLogIsWanted(CLYInternalLogLevel level);
/// Stops log gathering capture until crash reporting starts again or the SDK is halted, so the threads that log while a
/// crash is reported never wait for a gathering lock the crashing thread may hold. Async signal safe.
void CountlySDKLogsStopCaptureForCrash(void);
/// Lifts CountlySDKLogsStopCaptureForCrash once crash reporting starts again, since the app can outlive a reported crash
/// through a handler of its own.
void CountlySDKLogsResumeCaptureAfterCrash(void);
void CountlyPrint(NSString *stringToPrint);
NSString* CountlyJSONFromObject(id object);
/// The object as JSON can represent it: every half of a cut emoji in its strings and keys is replaced, see cly_withoutHalfCharacters,
/// and each value JSON has no form for, such as NaN or a date, is left out with a warning. Nil when the object is such a value.
id _Nullable CountlyJSONRepresentable(id object);
BOOL CountlyIsSupportedNumber(id value);
/// Runs the block right away when called on the main thread, so the state it reads is the state at the call, and queues it there otherwise.
void CountlyRunOnMainThread(dispatch_block_t block);

+ (instancetype)sharedInstance;
- (NSInteger)hourOfDay;
- (NSInteger)dayOfWeek;
- (NSInteger)timeZone;
- (NSInteger)timeSinceLaunch;
- (NSTimeInterval)uniqueTimestamp;
/// Seconds on a clock that a change of the system clock does not move and that keeps counting while the device sleeps. Only the difference of two readings means anything, so it is for durations, never for timestamps.
- (NSTimeInterval)monotonicTime;
- (NSString *)randomEventID;

- (void)startBackgroundTask;
- (void)finishBackgroundTask;

#if (TARGET_OS_IOS || TARGET_OS_VISION || TARGET_OS_TV )
- (UIViewController *)topViewController;
- (void)tryPresentingViewController:(UIViewController *)viewController;
- (void)tryPresentingViewController:(UIViewController *)viewController withCompletion:(void (^ __nullable) (void))completion;
+ (UIWindow *)keyWindow;
+ (CGRect)screenBounds;
#endif

#if (TARGET_OS_IOS || TARGET_OS_VISION)
- (UIInterfaceOrientation)interfaceOrientation;

/// The size content and feedback widgets are laid out against within the given bounds: a top cutout and both side insets are always left clear, the status bar and the home indicator only in the safe area display option.
- (CGSize)contentSizeInBounds:(CGSize)bounds safeAreaInsets:(UIEdgeInsets)safeArea;

/// How far content placed against contentSizeInBounds:safeAreaInsets: moves to sit in the area that size leaves clear.
- (CGPoint)contentOffsetForSafeAreaInsets:(UIEdgeInsets)safeArea;

/// The safe area a content or feedback widget page is told of, given its web view's own insets and those of the window it is shown in: the top inset the web view lies under, such as a visible status bar, when contentOffsetForSafeAreaInsets: leaves the top of the screen in place, and no other inset.
- (UIEdgeInsets)contentPageSafeAreaInsetsForViewInsets:(UIEdgeInsets)viewInsets windowSafeAreaInsets:(UIEdgeInsets)windowInsets;

/// The size content is laid out against in the orientation the device is not in, given the size and safe area insets of the one it is in: a cutout is left out once at the top when upright and once on each side when held sideways, and without a cutout the size is turned on its side.
- (CGSize)otherOrientationContentSize:(CGSize)size safeAreaInsets:(UIEdgeInsets)safeArea isLandscape:(BOOL)isLandscape;
#endif

- (void)observeDeviceOrientationChanges;

- (void)recordOrientation;
/** Records the current orientation also when it is the last recorded one, as every session begin reports it. */
- (void)recordOrientationOnSessionBegin;

/// Counts the SDK as started on the calling thread only, until hasStarted is set, so a call of another thread meets either the settings of the config or an SDK that has not started. Returns NO when the SDK has been started before.
- (BOOL)beginStart;

- (NSURLSession *)URLSession;

- (NSURLSession *)ImmediateURLSession;

/// Creates a task on the immediate session. A header or configuration change can drop the session kept while certificates are pinned at any time, and creating a task on a dropped session raises, so the task is created under the lock that drops it. In a run that is ignored as an agent's there is no task: this returns nil and the completion handler gets an error.
- (nullable NSURLSessionDataTask *)immediateDataTaskWithRequest:(NSURLRequest *)request completionHandler:(void (^)(NSData * _Nullable data, NSURLResponse * _Nullable response, NSError * _Nullable error))completionHandler;

/// Creates a task like immediateDataTaskWithRequest:completionHandler:, but with evenIfAgentsAreIgnored also in a run that is ignored.
- (nullable NSURLSessionDataTask *)immediateDataTaskWithRequest:(NSURLRequest *)request evenIfAgentsAreIgnored:(BOOL)evenIfAgentsAreIgnored completionHandler:(void (^)(NSData * _Nullable data, NSURLResponse * _Nullable response, NSError * _Nullable error))completionHandler;

/// Drops the immediate session kept while certificates are pinned, so the next immediate request builds one from the current URL session configuration. Requests in flight finish first.
- (void)invalidatePinnedImmediateURLSession;

- (CGSize)getWindowSize;

/// Applies a live 'lg' directive. Enabling adopts the held lines, disabling or a different gather id drops them.
- (void)updateLogGatheringState:(BOOL)enabled levels:(nullable NSString *)levels batch:(NSInteger)batch lgid:(nullable NSString *)lgid;

/// Decides against gathering when no directive has been seen yet and none can arrive this run (failed fetch, temporary device id, updates disabled). A running gather is left alone.
- (void)decideLogGatheringOffIfUndecided:(NSString *)reason;

/// Uploads every held line now, partial batch included, on the calling thread, also while another batch waits in the request queue. Background, terminate and a device ID change call this, since the held lines live in memory only.
- (void)flushSdkLogs;

/// Uploads one batch, partial included, on the delivery queue, and waits for the request queue to send it before the next. The timer tick and init end call this.
- (void)scheduleSdkLogsFlush;

/// Moves held lines between the buffer and the awaiting list to match the current consent, keeping capture order.
- (void)redecideSdkLogLinesConsent;

/// Deletes the lines that wait for a consent the user refused, so that a later consent does not release them.
- (void)dropSdkLogLinesAwaitingConsent;

/// Counts the lines of a queued 'sdk_logs' request the queue had to drop into the next batch's drop count, when it belongs to the running gather.
- (void)countEvictedSdkLogRequest:(NSString *)queryString;

/// Called before the device ID changes without merge. Uploads what consent allows under the current device ID, then stops gathering and drops the rest, since the gather belongs to the current user.
- (void)stopSdkLogGatheringForDeviceIDChange;
/// Lets log gathering capture again from the first line of a start, after halt paused it so the lines the app logged
/// between the halt and this start are not gathered for the user who starts now.
- (void)resumeSdkLogCaptureForStart;

/// YES while lines are still being held or gathered, so log calls can skip formatting when nothing wants them.
- (BOOL)isCapturingSdkLogs;

/// YES while lines of this level are still being held or gathered, so log calls of the levels a gather leaves out skip formatting.
- (BOOL)isCapturingSdkLogLevel:(CLYInternalLogLevel)level;

/// Marks the calling thread as sending a gathered batch, so what it logs meanwhile is not gathered again.
- (void)setSdkLogsTransportWork:(BOOL)transporting;

/// Whether the calling thread is currently marked as transport work.
- (BOOL)isSdkLogsTransportWork;

// the capture funnel, called from CountlyInternalLog above the console logging gates. Declared here
// so tests can feed it exact lines instead of going through a variadic C function
- (void)captureSdkLogLine:(NSString *)logString level:(char)levelChar;
@end


#if (TARGET_OS_IOS || TARGET_OS_VISION)
@interface CLYInternalViewController : UIViewController <WKNavigationDelegate>
@property (nonatomic, weak) WKWebView* webView;
@end

@interface CLYButton : UIButton
@property (nonatomic, copy) void (^onClick)(id sender);
+ (CLYButton *)dismissAlertButton;
+ (CLYButton *)dismissAlertButton:(NSString * _Nullable)closeButtonText;
- (void)positionToTopRight;
- (void)positionToTopRightConsideringStatusBar;
@end
#endif

@interface CLYDelegateInterceptor : NSObject
@property (nonatomic, weak) id originalDelegate;
@end

@interface NSString (Countly)
- (NSString *)cly_URLEscaped;
- (NSString *)cly_SHA256;
- (NSData *)cly_dataUTF8;
- (NSString *)cly_valueForQueryStringKey:(NSString *)key;
- (NSString *)cly_truncatedKey:(NSString *)explanation;
- (NSString *)cly_truncatedValue:(NSString *)explanation;
- (NSString *)cly_truncatedPictureValue:(NSString *)explanation;
- (NSString *)cly_cutToLength:(NSUInteger)limit;
- (NSString *)cly_withoutHalfCharacters;
@end

@interface NSArray (Countly)
- (NSString *)cly_JSONify;
- (NSArray *)cly_filterSupportedDataTypes;
@end

@interface NSDictionary (Countly)
- (NSString *)cly_JSONify;
- (NSDictionary *)cly_truncated:(NSString *)explanation;
- (NSDictionary *)cly_limited:(NSString *)explanation;
- (NSMutableDictionary *)cly_filterSupportedDataTypes;
@end

@interface NSData (Countly)
- (NSString *)cly_stringUTF8;
/// The data in gzip format (RFC 1952), or nil when compressing fails.
- (nullable NSData *)cly_gzipCompressed;
@end

@interface Countly (RecordReservedEvent)
/// The segmentation the behavior settings let through, for log lines that log gathering may upload.
- (NSDictionary *)loggableSegmentation:(NSDictionary *)segmentation eventKey:(NSString *)key;
- (void)recordReservedEvent:(NSString *)key segmentation:(NSDictionary *)segmentation;
- (void)recordReservedEvent:(NSString *)key segmentation:(NSDictionary *)segmentation ID:(NSString *)ID;
- (void)recordReservedEvent:(NSString *)key segmentation:(NSDictionary *)segmentation count:(NSUInteger)count sum:(double)sum duration:(NSTimeInterval)duration ID:(NSString *)ID timestamp:(NSTimeInterval)timestamp;
/// Ends the chain of events that name the one before them, so the next event names none.
- (void)forgetPreviousEvent;
/// Records an event as the public recordEvent does, without counting it as a recordEvent call of the app for the health check.
- (void)recordEventInternal:(NSString *)key segmentation:(NSDictionary<NSString *, id> * _Nullable)segmentation count:(NSUInteger)count sum:(double)sum duration:(NSTimeInterval)duration;
/// Records an event of the AI module, which has checked the consent and the tracking switch and applied its own caps: the custom
/// event settings, the event filters and the internal limits do not apply, and it does not move the chain of previous event IDs.
- (void)recordAIEvent:(NSString *)key segmentation:(NSDictionary<NSString *, id> *)segmentation timestampMs:(long long)timestampMs;
@end

@interface Countly (AutomaticSessionTracking)
/// Ends a session the SDK started once automatic session tracking is off, and starts one in the foreground once it is on. Main thread only.
- (void)applyAutomaticSessionTracking;
@end

@interface CountlyUserDetails (ClearUserDetails)
- (void)clearUserDetails;
@end

#if (TARGET_OS_IOS || TARGET_OS_VISION)
@interface CountlyContentConfig (ZoneTimerIntervalRestore)
/// Sets the zone timer interval without the lower bound of the public setter, so the unset value 0 can be put back.
- (void)restoreZoneTimerInterval:(NSUInteger)zoneTimerIntervalSeconds;
@end
#endif

NS_ASSUME_NONNULL_END
