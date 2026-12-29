#import "CountlySessionReplayInternal.h"
#import "CountlySessionReplayRecorder.h"
#import "CountlySessionReplayUploader.h"
#import "CountlyServerConfig.h"

#if (TARGET_OS_IOS)
#import <UIKit/UIKit.h>

@class CountlyConfig;

@interface CountlySessionReplayInternal (Tests)

// Closes the current chunk now, as the keyframe timer does.
- (void)seal;

// The name of the screen as a recording carries it.
- (NSString *)recordedViewName;

// The screens the server names as ones to hide more of, and what they hide.
+ (NSArray<NSDictionary *> *)hiddenScreensOf:(id)value NS_SWIFT_NAME(hiddenScreens(of:));
+ (CLYSRHides)rules:(NSArray<NSDictionary *> *)rules hideOnScreenNamed:(NSArray<NSString *> *)names;
+ (BOOL)rules:(NSArray<NSDictionary *> *)rules hideAsMuchAs:(NSArray<NSDictionary *> *)others;

// What settings hide of the texts of every screen.
+ (CLYSRHides)hidesEverywhereOf:(NSDictionary *)settings NS_SWIFT_NAME(hidesEverywhere(of:));

// Settings as a recording tells them to the server, and when the server gave them, 0 when it did not.
+ (NSDictionary *)toldSettings:(NSDictionary *)settings at:(long long)at;

@end

@interface CountlySessionReplayUploader (Tests)

// Goes on with the waiting chunks after a delay in seconds. Overridden by a test, as some delays take an hour.
- (void)retryAfter:(NSTimeInterval)delay NS_SWIFT_NAME(retry(after:));

@end

@interface CountlyServerConfig (SessionReplayTests)

// Applies behavior settings as a fetched answer does.
- (void)populateServerConfig:(NSMutableDictionary *)serverConfig withConfig:(CountlyConfig *)config NS_SWIFT_NAME(populate(_:config:));

@end
#endif
