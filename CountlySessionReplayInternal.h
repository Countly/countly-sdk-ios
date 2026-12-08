// CountlySessionReplayInternal.h
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import <Foundation/Foundation.h>
#import "CountlySessionReplayConfig.h"

NS_ASSUME_NONNULL_BEGIN

extern NSString* const kCountlyReservedEventRecordingStart;
extern NSString* const kCountlyReservedEventAction;

extern NSString* const kCountlySRSettingEnabled;
extern NSString* const kCountlySRSettingSampleRate;
extern NSString* const kCountlySRSettingWindow;
extern NSString* const kCountlySRSettingAfter;
extern NSString* const kCountlySRSettingMaxDuration;
extern NSString* const kCountlySRSettingMaxBytes;
extern NSString* const kCountlySRSettingMaxPerDay;
extern NSString* const kCountlySRSettingCrashFatal;
extern NSString* const kCountlySRSettingCrashNonfatal;
extern NSString* const kCountlySRSettingEvents;
extern NSString* const kCountlySRSettingViews;
extern NSString* const kCountlySRSettingMaskAllText;
extern NSString* const kCountlySRSettingStudy;

/// Decides when the screen is recorded and what becomes a recording: the last seconds kept for a trigger, and the
/// recordings of a Behaviour study the server put this user in.
@interface CountlySessionReplayInternal : NSObject
#if (TARGET_OS_IOS)
/// The session replay state of the SDK, there also before the SDK starts.
+ (instancetype)sharedInstance;

/// Reads the developer's choices when the SDK starts. Recording waits for the consent and the behavior settings.
- (void)startWithConfig:(CountlySessionReplayConfig *)config;
/// Stops recording and forgets the state of this run, for a halt. The chunks waiting to be sent are deleted when
/// @c clearStorage is set, and kept on disk for the next start otherwise.
- (void)resetInstance:(BOOL)clearStorage;

/// Starts or stops recording to match the consent, the behavior settings and the app state. Can be called on any thread.
- (void)ensureCapture;
/// Starts recording when the session replay consent is given; stops it and drops what is kept in memory when the consent is withdrawn.
- (void)consentChanged:(BOOL)given;

/// Checks a recorded event or view against the recording triggers. Can be called on any thread.
- (void)onEventRecorded:(NSString *)key segmentation:(nullable NSDictionary *)segmentation;
/// Checks an error the app recorded against the recording triggers. Can be called on any thread.
- (void)onErrorRecorded:(BOOL)isFatal;

/// Lets recording start again after @c stop.
- (void)start;
/// Sends the open recordings and stops recording until @c start.
- (void)stop;
/// Makes a recording of the last seconds now, as a trigger would. Returns its ID, or nil when none is made.
- (nullable NSString *)sendRecordingWithReason:(nullable NSString *)reason;

/// The settings in use: what the behavior settings carry, over the defaults.
+ (NSDictionary *)resolvedSettings:(nullable NSDictionary *)behaviorSettings maskAllText:(BOOL)maskAllText now:(long long)now;
/// A stable share between 0 and 1 for a device, the same one the other SDKs and the server compute for it.
+ (double)sampleUnitForDeviceID:(NSString *)deviceID;
/// Whether an event matches a trigger: an event key, or a key with segmentation conditions.
+ (BOOL)eventWithKey:(NSString *)key segmentation:(nullable NSDictionary *)segmentation matchesRule:(id)rule;
/// Whether a name matches a study scope pattern, where an asterisk stands for any text.
+ (BOOL)name:(NSString *)name matchesScopePattern:(NSString *)pattern;
/// A random ID: the prefix followed by 24 hexadecimal digits, for streams and recordings.
+ (NSString *)randomIDWithPrefix:(NSString *)prefix;
#endif
@end

NS_ASSUME_NONNULL_END
