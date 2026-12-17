// CountlyOtelHost.h
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/**
 * Who a record belongs to: the app key and device ID it was recorded under, and the consent it was recorded with. What is recorded in temporary device ID mode gets its device ID when that mode ends.
 */
@interface CountlyOtelOwner : NSObject

/// The app key at the time of the record.
@property (nonatomic, readonly, copy) NSString* appKey;
/// The device ID at the time of the record, nil in temporary device ID mode.
@property (atomic, readonly, copy, nullable) NSString* deviceID;
/// The app version at the time of the record.
@property (nonatomic, readonly, copy, nullable) NSString* appVersion;
/// Number of times the consent had been withdrawn at the time of the record.
@property (nonatomic, readonly) NSUInteger consentGeneration;

/// The same owner with the device ID and app version of an earlier launch.
- (instancetype)ownerWithDeviceID:(NSString * _Nullable)deviceID appVersion:(NSString * _Nullable)appVersion;

@end

/**
 * What telemetry needs to know about the running SDK. It watches the consent, the device ID and the app key, so a change counts from the moment it is made.
 */
@interface CountlyOtelHost : NSObject

/// Called right after the consent is withdrawn, on the thread that notices it first: the one that withdraws it, or one that asks for the owner of a record at that moment.
@property (copy, nullable) void (^consentWithdrawalHandler)(void);
/// Called on any thread when recording becomes possible: the SDK is started and the consent is given.
@property (copy, nullable) void (^ownerAvailableHandler)(void);

/// The owner of something recorded now, or nil when nothing may be recorded: the SDK is not started, the consent is not given, or tracking is turned off in SDK behavior settings.
- (nullable CountlyOtelOwner *)currentOwner;

/// The owner of something recorded now, or nil when that is not known without waiting for a lock. Only for the moment an uncaught exception ends the app.
- (nullable CountlyOtelOwner *)ownerWithoutWaiting;

/// Whether the consent a record was made with still stands, so it may be sent.
- (BOOL)mayExportRecordOf:(CountlyOtelOwner *)owner;

/// Whether the consent a record was made with stood the last time the SDK told about a change. Unlike the method above it never calls the withdrawal handler, so it can be used under a lock.
- (BOOL)isConsentStandingForRecordOf:(CountlyOtelOwner *)owner;

/// Whether SDK behavior settings allow requests.
- (BOOL)isNetworkingEnabled;

- (BOOL)isDeviceIDTemporary;

/// URL of the server the SDK is started with, without a slash at its end, or nil before the start.
- (nullable NSString *)serverURL;

/// Stops watching the SDK.
- (void)invalidate;

@end

NS_ASSUME_NONNULL_END
