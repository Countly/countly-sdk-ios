// CountlyConnectionManager.h
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import <Foundation/Foundation.h>
#import "Resettable.h"

NS_ASSUME_NONNULL_BEGIN

extern NSString* const kCountlyQSKeyAppKey;
extern NSString* const kCountlyQSKeyDeviceID;
extern NSString* const kCountlyQSKeyDeviceIDType;
extern NSString* const kCountlyQSKeySDKVersion;
extern NSString* const kCountlyQSKeySDKName;
extern NSString* const kCountlyQSKeyMethod;
extern NSString* const kCountlyQSKeyMetrics;
extern NSString* const kCountlyQSKeyTheme;
extern NSString* const kCountlyQSSdkLogs;

extern NSString* const kCountlyEndpointI;
extern NSString* const kCountlyEndpointO;
extern NSString* const kCountlyEndpointSDK;
extern NSString* const kCountlyEndpointFeedback;
extern NSString* const kCountlyEndpointWidget;
extern NSString* const kCountlyEndpointSurveys;
extern NSString* const kCountlyRCKeyKeys;
extern NSString* const kCountlyQSKeyTimestamp;
extern NSString* const kCountlyQSKeyRecordingStream;

extern const NSInteger kCountlyGETRequestMaxLength;
extern const NSUInteger kCountlyRequestCompressionMinBytes;
extern const NSUInteger kCountlyRequestCompressionMaxBytes;
extern NSString* const kCountlyRequestCompressionMarker;

@interface CountlyConnectionManager : NSObject <NSURLSessionDelegate, Resettable>

@property (nonatomic, nullable) NSString* appKey;
@property (nonatomic, nullable) NSString* host;
@property (nonatomic, nullable) NSURLSessionTask* connection;
@property (nonatomic, nullable) NSArray* pinnedCertificates;
@property (nonatomic, nullable) NSString* secretSalt;
@property (nonatomic) BOOL alwaysUsePOST;
@property (nonatomic) BOOL requestCompressionEnabled;
/// The server URL whose last SDK behavior settings answer said it reads gzip request bodies, nil when none did.
@property (atomic, nullable) NSString* gzipAcceptingHost;
@property (atomic) BOOL requestCompressionBlocked;
@property (nonatomic, nullable) NSURLSessionConfiguration* URLSessionConfiguration;

@property (nonatomic) BOOL isTerminating;
/// The session replay stream the requests made from now on belong to, nil while the screen is not recorded.
@property (atomic, copy, nullable) NSString* recordingStreamID;

/// The shared instance, nil until the SDK starts. Unspecified rather than nullable, so Swift callers reach it without unwrapping, as they do now.
+ (null_unspecified instancetype)sharedInstance;

- (void)recordMetrics:(nullable NSDictionary *)metricsOverride;

- (void)beginSession;
- (void)updateSession;
- (void)endSession;
/// Forgets the running session without telling the server that it ended.
- (void)forgetSession;

- (void)sendEventsWithSaveIfNeeded;
- (void)sendEvents;
/// Queues one serialised 'sdk_logs' batch. Returns NO when the queue refuses it and the caller still owns the lines.
- (BOOL)sendSdkLogs:(NSString *)sdkLogsJSON;
/// Queues the connection test report as its own 'ct_results' request under the given device ID, and drops it when there is no app key.
- (void)sendConnectionTestResults:(NSString *)resultsJSON deviceID:(NSString *)deviceID deviceIDType:(NSUInteger)deviceIDType;
/// Sends a file with some fields at once, as a request outside the queue. The parameters every request carries come first and are
/// made at each call, so a file that is sent again carries the time of that attempt.
/// @param file the content of the file, which is the last field of the form
/// @param field the name of the field with the file
/// @param fileName the name of the file
/// @param contentType what the file is, such as "application/gzip"
/// @param fields the fields that follow the parameters, in the order they are sent in
/// @param endpoint the path on the server
/// @param deviceID the device ID the request is filed under
/// @param deviceIDType the type value of that device ID
/// @param completion gets the HTTP status and the body of the answer, or 0 and nil when no answer came, on a background queue
/// @return NO when nothing may be sent now, as networking is off or the device ID is a temporary one. The completion is not called then.
- (BOOL)sendFile:(NSData *)file field:(NSString *)field fileName:(NSString *)fileName contentType:(NSString *)contentType fields:(NSArray<NSURLQueryItem *> *)fields endpoint:(NSString *)endpoint deviceID:(NSString *)deviceID deviceIDType:(NSUInteger)deviceIDType completion:(void (^)(NSInteger status, NSData * _Nullable answer))completion;
- (void)attemptToSendStoredRequests;
- (void)sendPushToken:(NSString *)token;
- (void)sendLocationInfo;
- (void)sendUserDetails:(NSString *)userDetails;
- (void)sendCrashReport:(nullable NSString *)report immediately:(BOOL)immediately;
- (void)sendOldDeviceID:(NSString *)oldDeviceID;
- (void)sendDirectAttributionWithCampaignID:(NSString *)campaignID andCampaignUserID:(nullable NSString *)campaignUserID;
- (void)sendAttributionData:(NSString *)attributionData;
- (void)sendIndirectAttribution:(NSDictionary *)attribution;
- (void)sendConsents:(NSString *)consents;
- (void)sendPerformanceMonitoringTrace:(NSString *)trace;

- (void)sendEnrollABRequestForKeys:(nullable NSArray*)keys;
- (void)sendExitABRequestForKeys:(nullable NSArray*)keys;

- (void)addDirectRequest:(nullable NSDictionary<NSString *, NSString *> *)requestParameters;
- (void)addCustomNetworkRequestHeaders:(nullable NSDictionary<NSString *, NSString *> *)customHeaderValues;

- (void)proceedOnQueue;

- (NSString *)queryEssentials;
- (NSString *)appendChecksum:(NSString *)queryString;

/// Compresses the body of a POST request in place and marks its URL, when request compression may be used now, the body is at least kCountlyRequestCompressionMinBytes and at most kCountlyRequestCompressionMaxBytes, and it gets smaller.
/// @return YES when the request was compressed
- (BOOL)compressRequestIfAllowed:(NSMutableURLRequest *)request;
/// Tells whether a request carries the request compression marker in its URL.
+ (BOOL)isCompressedRequest:(nullable NSURLRequest *)request;
/// Stops request compression after a compressed request was answered without being accepted, until the next SDK behavior settings answer says that the server reads compressed bodies, or the SDK starts again.
- (void)blockRequestCompression;
/// Lets request compression be used again, after an SDK behavior settings answer said that the server reads compressed bodies.
- (void)unblockRequestCompression;

- (BOOL)isSessionStarted;
/// Whether the running session was started by the SDK's automatic session tracking rather than by the app.
- (BOOL)isSessionStartedAutomatically;

#pragma mark - Request Callbacks

/**
 * Callback block type for individual request results.
 * @param response Response string from server (or error description if failed)
 * @param success YES if request succeeded, NO if failed
 */
typedef void (^CLYRequestCallback)(NSString * _Nullable response, BOOL success);

/**
 * Runnable block type for queue flush completion.
 * @discussion Executed when all requests in the queue complete successfully.
 */
typedef void (^CLYQueueFlushRunnable)(void);

/**
 * Adds a runnable to be executed when the request queue is successfully flushed.
 * @discussion Multiple runnables can be registered and will all execute when queue becomes empty.
 * @discussion Runnables are automatically removed after successful execution.
 * @discussion Runnables only execute when ALL requests complete successfully.
 * @param runnable Block to be executed when queue is successfully flushed
 */
- (void)addQueueFlushRunnable:(CLYQueueFlushRunnable)runnable;

/**
 * Removes all registered queue flush runnables.
 */
- (void)clearQueueFlushRunnables;

/**
 * Adds a request to the queue with an associated callback.
 * @discussion The callback will be executed when this specific request completes.
 * @discussion A unique callback ID will be automatically generated internally using UUID.
 * @discussion Callback IDs are managed internally and cannot be accessed or modified by developers.
 * @param queryString Query string for the request
 * @param callback Block to be executed when this request completes
 */
- (void)addToQueueWithCallback:(NSString *)queryString callback:(nullable CLYRequestCallback)callback;

/**
 * Sends pending events with an associated callback.
 * @discussion Used for Journey Trigger Events (JTE) to get notified when the events request succeeds.
 * @discussion Serializes recorded events, adds them to queue with callback, and proceeds on queue.
 * @param callback Block to be executed when the events request completes
 */
- (void)sendEventsWithCallback:(nullable CLYRequestCallback)callback;

@end

NS_ASSUME_NONNULL_END
