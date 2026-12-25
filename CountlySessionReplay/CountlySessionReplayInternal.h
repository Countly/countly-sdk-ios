// CountlySessionReplayInternal.h
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#import <Foundation/Foundation.h>
#import "CountlySessionReplayConfig.h"
#import "CountlySessionReplayHooks.h"

NS_ASSUME_NONNULL_BEGIN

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
extern NSString* const kCountlySRSettingMaskSensitiveText;
extern NSString* const kCountlySRSettingMaskTextPart;
extern NSString* const kCountlySRSettingShowsEnd;
extern NSString* const kCountlySRSettingHiddenScreens;
extern NSString* const kCountlySRSettingStudy;

/// Decides when the screen is recorded and what becomes a recording: the last seconds kept for a trigger, and the
/// recordings of a Behaviour study the server put this user in. The SDK reaches it through the hooks it registers.
#if (TARGET_OS_IOS)
@interface CountlySessionReplayInternal : NSObject <CountlySessionReplayHooks>
/// The session replay state of the app, there also before the SDK starts.
+ (instancetype)sharedInstance;

/// Turns Session Replay on with the developer's choices and registers it with the SDK, before or after the SDK starts.
/// Recording waits for the consent and the behavior settings.
- (void)enableWithConfig:(nullable CountlySessionReplayConfig *)config;

/// Lets recording start again after @c stop.
- (void)start;
/// Sends the open recordings and stops recording until @c start.
- (void)stop;
/// Makes a recording of the last seconds now, as a trigger would. Returns its ID, or nil when none is made. Off the main
/// thread the ID is returned at once and the recording is made on the main thread.
- (nullable NSString *)sendRecordingWithReason:(nullable NSString *)reason;

/// The settings in use: what the behavior settings carry, over the defaults.
+ (NSDictionary *)resolvedSettings:(nullable NSDictionary *)behaviorSettings maskAllText:(BOOL)maskAllText now:(long long)now;
/// A stable share between 0 and 1 for a device, the same one the other SDKs and the server compute for it.
+ (double)sampleUnitForDeviceID:(NSString *)deviceID;
/// Whether an event matches a trigger: an event key, or a key with segmentation conditions.
+ (BOOL)eventWithKey:(NSString *)key segmentation:(nullable NSDictionary *)segmentation matchesRule:(id)rule;
/// Whether a name matches a study scope pattern, where an asterisk stands for any text.
+ (BOOL)name:(NSString *)name matchesScopePattern:(NSString *)pattern;

/// Whether a rule of the server's hidden screens names a screen. The server, the player and each SDK read them the same way.
+ (BOOL)isScreenNamed:(NSString *)name inPattern:(NSString *)pattern;
/// A random ID: the prefix followed by 24 hexadecimal digits, for streams and recordings.
+ (NSString *)randomIDWithPrefix:(NSString *)prefix;
@end
#else
@interface CountlySessionReplayInternal : NSObject
@end
#endif

NS_ASSUME_NONNULL_END
