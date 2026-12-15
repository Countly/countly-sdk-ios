// CountlyOtelExceptionCapture.h
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import "CountlyOtelEngine.h"

NS_ASSUME_NONNULL_BEGIN

/// An uncaught exception of an earlier launch, as it was stored when it ended the app.
@interface CountlyOtelStoredException : NSObject

/// The log in its OTLP/JSON form.
@property (nonatomic, readonly) NSDictionary* log;
/// The device ID at the time of the exception, nil in temporary device ID mode.
@property (nonatomic, readonly, nullable) NSString* deviceID;
/// The app version at the time of the exception.
@property (nonatomic, readonly, nullable) NSString* appVersion;
/// Hash of the app key at the time of the exception. The key itself is not stored.
@property (nonatomic, readonly) NSString* appKeyHash;

@end

/**
 * Stores an uncaught NSException, so the next launch can send it as a log.
 * @discussion The process ends right after such an exception, so nothing can be sent at that moment. The handler stores one small file and then calls the handler it replaced, which is how it lives together with crash reporting. Signals are not touched: what ends an app without an NSException, such as a Swift runtime failure or a bad memory access, is left to crash reporting.
 */
@interface CountlyOtelExceptionCapture : NSObject

/// Installs the handler over the current one, unless it is already part of the chain.
+ (void)install;

/// Puts the replaced handler back, unless another handler was installed over this one. It then stays in the chain and only passes exceptions on.
+ (void)uninstall;

/// Stores an exception for the next launch when the consent is given. Takes no lock it could wait for, since the exception may have left any of them locked.
+ (void)storeException:(NSException *)exception engine:(CountlyOtelEngine * _Nullable)engine;

/// The exception stored before the given time in seconds since 1970, or nil when there is none. One too old for the server to keep its time is removed, and one stored later is left for the next launch.
+ (nullable CountlyOtelStoredException *)exceptionStoredBefore:(NSTimeInterval)time;

/// Removes the stored exception.
+ (void)removeStoredException;

/// Where the exception is stored.
+ (NSURL *)fileURL;

@end

NS_ASSUME_NONNULL_END
